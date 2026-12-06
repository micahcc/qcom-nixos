# Qualcomm package overlay.
#
# Adds Qualcomm-specific packages under `pkgs.qualcomm.*`. Generic packages
# (qrtr, pd-mapper, qcom-vendor-libs, qcom-fastrpc, tqftpserv) work on any
# Qualcomm SoC. Platform-specific packages (linux-qcom, dragonwing-firmware,
# qairt-dsp-binaries, qnn-sdk) are currently SA8775P-tuned.
final: prev:
let
  callPackage = prev.callPackage;
in
{
  qualcomm =
    (prev.qualcomm or { })
    // {
      # Generic Qualcomm userspace
      qrtr = callPackage ./pkgs/qrtr.nix { };
      pd-mapper = callPackage ./pkgs/pd-mapper.nix { qrtr = final.qualcomm.qrtr; };
      tqftpserv = callPackage ./pkgs/tqftpserv.nix { qrtr = final.qualcomm.qrtr; };
      qcom-vendor-libs = callPackage ./pkgs/qcom-vendor-libs.nix { };
      qcom-fastrpc = callPackage ./pkgs/qcom-fastrpc.nix {
        qcom-vendor-libs = final.qualcomm.qcom-vendor-libs;
      };

      # SA8775P / IQ-9075 EVK platform
      linux-qcom = callPackage ./pkgs/linux-qcom.nix { };
      # Opt-in Ubuntu Resolute QCOM kernel candidate; keep the 6.8 kernel default
      # until the 7.0 package boots and passes platform/FastRPC validation.
      linux-qcom-next = callPackage ./pkgs/linux-qcom.nix {
        ppaVersion = "7.0.0";
        kernelVersion = "7.0.14";
        debVersion = "1014.17";
        origHash = "sha256-xjQ3lcjH5P7/VfWzCTZcjg6vSc1qvLQS4yMVMT8UlTY=";
        debianHash = "sha256-W2M95Dpabcgjs545DKYHO6BHZVcRQfY4JGpGDShBYTI=";
        sourceDirectory = "linux-7.0";
        kernelBranch = "7.0";
        applyLegacySourceFixes = false;
        legacyDriverSource = final.qualcomm.linux-qcom.src;
        kernelStdenv = prev.stdenv;
        # 7.0 renamed/removed several Ubuntu 6.8 Kconfig symbols; inspect the
        # resulting config and keep missing-symbol diagnostics non-fatal here.
        ignoreConfigErrors = true;
        # Linux 7.0 makes PM8008 regulators and Qualcomm UFS depend on modules.
        kernelConfigOverrides = {
          PREEMPT_LAZY = prev.lib.mkForce prev.lib.kernel.no;
          NETWORK_SECMARK = prev.lib.mkForce prev.lib.kernel.yes;
          DAMON = prev.lib.mkForce prev.lib.kernel.no;
          # FastRPC userspace allocates the CDSP process image via /dev/dma_heap/system.
          DMABUF_HEAPS = prev.lib.mkForce prev.lib.kernel.yes;
          DMABUF_HEAPS_SYSTEM = prev.lib.mkForce prev.lib.kernel.yes;
          REGULATOR_QCOM_PM8008 = prev.lib.mkForce prev.lib.kernel.module;
          SCSI_UFS_QCOM = prev.lib.mkForce prev.lib.kernel.module;
        };
      };
      dragonwing-firmware = callPackage ./pkgs/dragonwing-firmware.nix { };
      qairt-dsp-binaries = callPackage ./pkgs/qairt-dsp-binaries.nix { };
      qnn-sdk = callPackage ./pkgs/qnn-sdk.nix {
        qcomVendorLibs = final.qualcomm.qcom-vendor-libs;
      };
      qnn-model-lib-generator = callPackage ./pkgs/qnn-model-lib-generator.nix { };

      # AI Hub model (publicly fetched from huggingface/qaihub-public-assets)
      qai-hub-beit = callPackage ./pkgs/qai-hub-beit.nix { };

      # End-to-end DSP test apps
      dsp-smoketest = callPackage ./pkgs/dsp-smoketest.nix {
        inherit (final.qualcomm)
          qnn-sdk
          qcom-vendor-libs
          qairt-dsp-binaries
          dragonwing-firmware
          ;
      };
      dsp-imagenet-test = callPackage ./pkgs/dsp-imagenet-test.nix {
        inherit (final.qualcomm)
          qnn-sdk
          qcom-vendor-libs
          qairt-dsp-binaries
          dragonwing-firmware
          qai-hub-beit
          ;
      };
      # Target-native aarch64 package: OpenCL runtime without the x86-only SDK.
      llama-cpp = callPackage ./pkgs/llama-cpp-aarch64.nix { };
    }
    // prev.lib.optionalAttrs prev.stdenv.buildPlatform.isx86_64 {
      # x86_64-hosted SDK and cross-compiled aarch64 binary with Hexagon HTP.
      hexagon-sdk = callPackage ./pkgs/hexagon-sdk.nix { };
      llama-cpp-hexagon = prev.pkgsCross.aarch64-multiplatform.callPackage ./pkgs/llama-cpp.nix {
        hexagon-sdk = callPackage ./pkgs/hexagon-sdk.nix { };
      };
    };
}
