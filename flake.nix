{
  description = "NixOS modules and packages for Qualcomm Hexagon DSP / FastRPC platforms.";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
  inputs.treefmt-nix = {
    url = "github:numtide/treefmt-nix";
    inputs.nixpkgs.follows = "nixpkgs";
    flake = false;
  };

  outputs =
    {
      self,
      nixpkgs,
      treefmt-nix,
    }:
    let
      systems = [
        "aarch64-linux"
        "x86_64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      mkReferenceEvk =
        extraModules:
        nixpkgs.lib.nixosSystem {
          system = "aarch64-linux";
          specialArgs.pkgsX86 = import nixpkgs {
            system = "x86_64-linux";
            config.allowUnfree = true;
            overlays = [ self.overlays.default ];
          };
          modules = [
            self.nixosModules.default
            { nixpkgs.overlays = [ self.overlays.default ]; }
            ./examples/iq-9075-evk/configuration.nix
          ]
          ++ extraModules;
        };
      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          overlays = [ self.overlays.default ];
          config.allowUnfreePredicate =
            pkg:
            builtins.elem (nixpkgs.lib.getName pkg) [
              "qnn-sdk"
              "qairt-sdk"
              "qairt-onnx-converter-runtime"
              "hexagon-sdk"
              "qcom-vendor-libs"
              "qcom-fastrpc"
              "qairt-dsp-binaries"
              "qai-hub-beit-w8a16"
              "qcom-dsp-smoketest"
              "qcom-dsp-imagenet-test"
            ];
        };
    in
    {
      overlays.default = import ./overlay.nix;

      nixosModules = {
        default = ./modules;
        qrtr = ./modules/qrtr.nix;
        pd-mapper = ./modules/pd-mapper.nix;
        fastrpc = ./modules/fastrpc.nix;
        firmware = ./modules/firmware.nix;
        kernel = ./modules/kernel.nix;
        llama-server = ./modules/llama-server.nix;
        sa8775p = ./modules/sa8775p;
        iq-9075-evk = ./modules/devices/iq-9075-evk.nix;
        iq-9075-evk-base = ./modules/devices/iq-9075-evk-base.nix;
        deploy = ./modules/deploy;
        ufsInstaller = {
          imports = [ ./modules/profiles/ufs-installer.nix ];
          nixpkgs.overlays = [ self.overlays.default ];
        };
      };

      packages = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
          q = pkgs.qualcomm;
          common = {
            inherit (q) qrtr pd-mapper tqftpserv;
          };
          # Aarch64-only because they ship aarch64 binaries (DSP firmware,
          # vendor libraries, kernel).
          aarch64Only = {
            inherit (q)
              qcom-vendor-libs
              qcom-fastrpc
              linux-qcom
              linux-qcom-next
              dragonwing-firmware
              qairt-dsp-binaries
              qnn-sdk
              dsp-smoketest
              dsp-imagenet-test
              qai-hub-beit
              ;
          };
          # x86_64 build host only — Hexagon SDK is a cross-compiler. llama-cpp
          # is built here too because it needs hexagon-sdk during compile;
          # the produced binary still targets aarch64.
          x86Only = rec {
            inherit (q)
              hexagon-sdk
              llama-cpp
              llama-cpp-hexagon
              qnn-model-lib-generator
              ;
            qairt-sdk-2_52 = pkgs.callPackage ./pkgs/qairt-sdk-2.52.nix { };
            qnn-onnx-converter = pkgs.callPackage ./pkgs/qairt-onnx-converter-runtime.nix {
              qairtSdk = qairt-sdk-2_52;
            };
          };
        in
        common
        // nixpkgs.lib.optionalAttrs (system == "aarch64-linux") aarch64Only
        // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") x86Only
      );

      formatter = forAllSystems (
        system:
        (treefmt-nix.lib.evalModule nixpkgs.legacyPackages.${system} ./treefmt.nix).config.build.wrapper
      );

      # Reference NixOS configuration for an IQ-9075 EVK. Copy
      # examples/iq-9075-evk/configuration.nix into your own flake and
      # customize, or build directly:
      #
      #   nix build .#nixosConfigurations.iq-9075-evk.config.system.build.diskImage
      #   nix build .#nixosConfigurations.iq-9075-evk.config.system.build.flashScript
      nixosConfigurations.iq-9075-evk = mkReferenceEvk [ ];

      # These two configurations form an offline NVMe installation pair.
      nixosConfigurations.iq-9075-evk-nvme = mkReferenceEvk [
        ({ lib, ... }: {
          networking.hostName = lib.mkForce "iq-9075-evk-nvme";
          # The paired example uses only serial-console login.
          services.openssh.enable = lib.mkForce false;
          hardware.qualcomm.iq-9075-evk = {
            firmware.enable = lib.mkForce false;
            diskImage.enable = lib.mkForce false;
            externalStorage = {
              enable = true;
              # Replace this with the target drive's /dev/disk/by-id/ path.
              rootDevice = lib.mkDefault "/dev/disk/by-id/nvme-REPLACE_WITH_DRIVE_ID-part1";
              espDevice = "/dev/disk/by-partlabel/efi";
            };
          };
        })
      ];

      nixosConfigurations.iq-9075-evk-installer = nixpkgs.lib.nixosSystem {
        system = "aarch64-linux";
        modules = [
          self.nixosModules.ufsInstaller
          {
            networking.hostName = "iq-9075-evk-installer";
            system.stateVersion = "25.11";
            # Example-only serial-console credential; replace before deployment.
            users.users.root.initialPassword = "qcom";
            hardware.qualcomm.iq-9075-evk.diskImage.nvmeInstaller =
              self.nixosConfigurations.iq-9075-evk-nvme.config.system.build.flashScript;
          }
        ];
      };
    };
}
