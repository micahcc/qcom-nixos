{
  description = "NixOS modules and packages for Qualcomm Hexagon DSP / FastRPC platforms.";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
  # QAIRT 2.45 converter extensions are linked to Python 3.10.
  inputs.nixpkgs-qairt.url = "github:NixOS/nixpkgs/50ab793786d9de88ee30ec4e4c24fb4236fc2674";

  outputs = { self, nixpkgs, nixpkgs-qairt }:
    let
      systems = [ "aarch64-linux" "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      pkgsFor = system: import nixpkgs {
        inherit system;
        overlays = [ self.overlays.default ];
        config.allowUnfreePredicate = pkg: builtins.elem (nixpkgs.lib.getName pkg) [
          "qnn-sdk"
          "hexagon-sdk"
          "qcom-vendor-libs"
          "qcom-fastrpc"
          "qairt-dsp-binaries"
          "qai-hub-beit-w8a16"
          "qcom-dsp-smoketest"
          "qcom-dsp-imagenet-test"
        ];
      };
    in {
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
      };

      packages = forAllSystems (system:
        let
          pkgs = pkgsFor system;
          q = pkgs.qualcomm;
          common = {
            inherit (q) qrtr pd-mapper tqftpserv;
          };
          # Aarch64-only because they ship aarch64 binaries (DSP firmware,
          # vendor libraries, kernel).
          aarch64Only = {
            inherit (q) qcom-vendor-libs qcom-fastrpc
                        linux-qcom linux-qcom-next dragonwing-firmware qairt-dsp-binaries qnn-sdk
                        dsp-smoketest dsp-imagenet-test qai-hub-beit;
          };
          # x86_64 build host only — Hexagon SDK is a cross-compiler. llama-cpp
          # is built here too because it needs hexagon-sdk during compile;
          # the produced binary still targets aarch64.
          x86Only = {
            inherit (q) hexagon-sdk llama-cpp llama-cpp-hexagon qnn-model-lib-generator;
            qnn-onnx-converter = (import nixpkgs-qairt {
              inherit system;
              config.allowUnfree = true;
            }).callPackage ./pkgs/qnn-onnx-converter.nix { };
          };
        in common
          // nixpkgs.lib.optionalAttrs (system == "aarch64-linux") aarch64Only
          // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") x86Only
      );

      # Reference NixOS configuration for an IQ-9075 EVK. Copy
      # examples/iq-9075-evk/configuration.nix into your own flake and
      # customize, or build directly:
      #
      #   nix build .#nixosConfigurations.iq-9075-evk.config.system.build.diskImage
      #   nix build .#nixosConfigurations.iq-9075-evk.config.system.build.flashScript
      nixosConfigurations.iq-9075-evk = nixpkgs.lib.nixosSystem {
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
        ];
      };
    };
}
