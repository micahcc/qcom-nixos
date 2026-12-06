# Ubuntu's linux-qcom kernel for Qualcomm QCS9100/IQ-9075 platforms
# Source: https://ppa.launchpadcontent.net/ubuntu-qcom-iot/qcom-ppa/ubuntu
#
# Uses Ubuntu's Qualcomm source-package patch series with a NixOS-generated config.
# The 6.8 package uses GCC 13 to match its Ubuntu toolchain; newer variants may
# select a newer compiler through kernelStdenv.
{
  lib,
  fetchurl,
  buildLinux,
  runCommand,
  quilt,
  python3,
  gcc13Stdenv,
  stdenv,
  ppaVersion ? "6.8.0",
  kernelVersion ? "6.8.12",
  debVersion ? "1090.95",
  origHash ? "sha256-JlEhFZcr3wF6SsgmzH0+mwujl9T4XNMw5OT/VMeAYcg=",
  debianHash ? "sha256-YGjA5890BfiB5uDG5q7NWJbBjEcMieQ+iih6YMwRN/o=",
  sourceDirectory ? "linux-6.8",
  kernelBranch ? "6.8",
  applyLegacySourceFixes ? true,
  legacyDriverSource ? null,
  kernelStdenv ? gcc13Stdenv,
  kernelConfigOverrides ? { },
  ignoreConfigErrors ? false,
  ...
}@args:

let
  version = kernelVersion;
  ppaBase = "https://ppa.launchpadcontent.net/ubuntu-qcom-iot/qcom-ppa/ubuntu/pool/main/l/linux-qcom";

  # Upstream kernel source
  origTarball = fetchurl {
    url = "${ppaBase}/linux-qcom_${ppaVersion}.orig.tar.gz";
    hash = origHash;
  };

  # Debian source diff carries the Ubuntu/Qualcomm downstream source changes
  # and packaging metadata; apply any quilt series it includes after that.
  debianDiff = fetchurl {
    url = "${ppaBase}/linux-qcom_${ppaVersion}-${debVersion}.diff.gz";
    hash = debianHash;
  };

  # Source fixups needed by the original 6.8 Nix build. Keep these separate
  # from Ubuntu's patch series so a newer source can be assessed independently.
  legacySourceFixes = lib.optionalString applyLegacySourceFixes ''
        # Remove broken Ubuntu/qcom subdirs (camera/graphics reference ION headers not in this tree)
        # Keep qps615 (tc956x PCIe Ethernet) which the EVK needs for wired networking
        rm -rf ubuntu/qcom/camera ubuntu/qcom/camera-qcm6490 ubuntu/qcom/camera-qcs8300 ubuntu/qcom/camera-qcs9100
        rm -rf ubuntu/qcom/graphics ubuntu/qcom/video
        # Rewrite Makefile to only build qps615
        cat > ubuntu/qcom/Makefile << 'QCOM_MK'
    subdir-ccflags-y += -Wno-packed-bitfield-compat
    subdir-ccflags-y += -Wno-enum-int-mismatch
    obj-y += qps615/
    QCOM_MK

        # Fix missing dt-bindings header: file exists at include/linux/ but DTS expects dt-bindings/arm/
        mkdir -p include/dt-bindings/arm
        cp include/linux/qcom_dma_heap_dt_constants.h include/dt-bindings/arm/

        # Fix stale identifiers in the unrelated Tegra194 PCIe endpoint reset path.
        # Ubuntu's refreshed source has the *_QUIET / *_US names only.
        sed -i 's/LTSSM_STATE_PRE_DETECT,/LTSSM_STATE_PRE_DETECT_QUIET >> APPL_DEBUG_LTSSM_STATE_SHIFT,/' drivers/pci/controller/dwc/pcie-tegra194.c
        sed -i 's/LTSSM_TIMEOUT)/LTSSM_TIMEOUT_US)/' drivers/pci/controller/dwc/pcie-tegra194.c

        # Remove upstream msm/ DRM driver - its XML register files are missing defines
        # that Ubuntu's patched a6xx_catalog.c references. msm_default/ is Ubuntu's working version.
        sed -i '\|obj-\$(CONFIG_DRM_MSM).*+= msm/$|d' drivers/gpu/drm/Makefile

        # Remove custom FORCE-based DTB rules that break dtbs_install.
        sed -i '/FORCE/d' arch/arm64/boot/dts/qcom/Makefile
        sed -i '/if_changed,copy/d' arch/arm64/boot/dts/qcom/Makefile
        sed -i '/if_changed,cat/d' arch/arm64/boot/dts/qcom/Makefile
        sed -i '/quiet_cmd_cat\|cmd_cat = cat/d' arch/arm64/boot/dts/qcom/Makefile
        sed -i '/rb3gen2-ia-mezz-ovl\.dtb/d' arch/arm64/boot/dts/qcom/Makefile
        sed -i '/combined-dtb\.dtb/d' arch/arm64/boot/dts/qcom/Makefile
  '';

  # The 6.8 source carries two board-specific drivers missing from 7.0:
  # QPS615 switch initialization and Toshiba's TC956x PCIe Ethernet driver.
  # Keep these ports explicit so they can be reviewed and built independently.
  legacyDriverIntegration = lib.optionalString (legacyDriverSource != null) ''
        mkdir -p ubuntu/qcom drivers/pci/controller/misc
        cp -a ${legacyDriverSource}/ubuntu/qcom/qps615 ubuntu/qcom/
        cp -a ${legacyDriverSource}/drivers/pci/controller/misc/qps615.c drivers/pci/controller/misc/
        chmod -R u+w ubuntu/qcom/qps615 drivers/pci/controller/misc/qps615.c

        # Linux 7.0 Kbuild no longer consumes EXTRA_CFLAGS. Preserve the
        # vendor driver's compile-time defines (including TC956X and PF mode).
        sed -i -e 's/^EXTRA_CFLAGS[[:space:]]*+=/ccflags-y +=/' \
          -e 's/^ccflags-y := -Wmissing-prototypes$/ccflags-y += -Wmissing-prototypes/' \
          ubuntu/qcom/qps615/Makefile

        # Linux 7.0 phylink derives link modes from MAC capabilities and the
        # selected interface rather than a driver-provided link-mode mask.
        cat > tc956x-mac-caps.c << 'TC956X_MAC_CAPS'
    static unsigned long tc956xmac_mac_get_caps(struct phylink_config *config,
                                              phy_interface_t interface)
    {
    	struct tc956xmac_priv *priv = netdev_priv(to_net_dev(config->dev));
    	int max_speed = priv->plat->max_speed;
    	unsigned long caps = MAC_SYM_PAUSE | MAC_ASYM_PAUSE;

    	if (priv->plat->port_interface != ENABLE_USXGMII_INTERFACE) {
    		caps |= MAC_10 | MAC_100;
    		if (max_speed <= 0 || max_speed >= SPEED_1000) {
    			caps |= MAC_1000FD;
    			if (priv->plat->tx_queues_to_use <= 1)
    				caps |= MAC_1000HD;
    		}
    	}

    	if (priv->plat->has_xgmac) {
    		if (!max_speed || max_speed >= SPEED_2500)
    			caps |= MAC_2500FD;
    		if ((!max_speed || max_speed >= SPEED_5000) &&
    		    priv->plat->port_interface != ENABLE_USXGMII_2_5G_INTERFACE)
    			caps |= MAC_5000FD;
    		if ((!max_speed || max_speed >= SPEED_10000) &&
    		    priv->plat->port_interface != ENABLE_USXGMII_5G_INTERFACE &&
    		    priv->plat->port_interface != ENABLE_USXGMII_2_5G_INTERFACE)
    			caps |= MAC_10000FD;
    	}

    	return caps;
    }
    TC956X_MAC_CAPS
        sed -i -e '/^static void tc956xmac_validate(/r tc956x-mac-caps.c' \
          -e '/^static void tc956xmac_validate(/,/^}/d' \
          -e 's/\.validate = tc956xmac_validate,/.mac_get_caps = tc956xmac_mac_get_caps,/' \
          ubuntu/qcom/qps615/tc956xmac_main.c
        rm tc956x-mac-caps.c
        # As in upstream stmmac, speed 0 means no speed override for loopback.
        sed -i -E 's/phy_loopback\(([^,]+), (true|false)\)/phy_loopback(\1, \2, 0)/g' \
          ubuntu/qcom/qps615/tc956xmac_{main,selftests}.c

        # Use the kernel EEE API (including the 2.5/5G advertisement register)
        # instead of passing legacy userspace structs or programming it twice.
        sed -i \
          -e 's/struct ethtool_eee edata;/struct ethtool_keee edata = {};/g' \
          -e '/edata.advertised = 0;/d' \
          -e '/netdev_info(priv->dev, "Ethtool EEE Setting\\n");/,+6{ /#ifdef TC956X_5_G_2_5_G_EEE_SUPPORT/,/#endif/d; }' \
          -e '/ret_val |= phy_ethtool_set_eee_2p5/d' \
          -e 's/!!phy_lookup_setting(speed, duplex, features, true)/phy_check_valid(speed, duplex, features)/' \
          -e 's/hrtimer_init(\&tx_q->txtimer, CLOCK_MONOTONIC, HRTIMER_MODE_REL);/hrtimer_setup(\&tx_q->txtimer, tc956xmac_tx_timer, CLOCK_MONOTONIC, HRTIMER_MODE_REL);/' \
          -e '/tx_q->txtimer.function = tc956xmac_tx_timer;/d' \
          -e '/^#include <linux\/slab.h>/a #include <linux/vmalloc.h>' \
          ubuntu/qcom/qps615/tc956xmac_main.c

        # Keep the legacy get-EEE struct for the vendor PF/VF mailbox protocol.
        # Only the ethtool callbacks exposed to the kernel use the new structs.
        cat > tc956x-get-keee.c << 'TC956X_GET_KEEE'
    static int tc956xmac_get_keee(struct net_device *dev, struct ethtool_keee *edata)
    {
    #ifdef TC956X_SRIOV_VF
    	struct ethtool_eee legacy = {};
    	int ret = tc956xmac_ethtool_op_get_eee(dev, &legacy);

    	if (ret)
    		return ret;
    	ethtool_convert_legacy_u32_to_link_mode(edata->supported, legacy.supported);
    	ethtool_convert_legacy_u32_to_link_mode(edata->advertised, legacy.advertised);
    	ethtool_convert_legacy_u32_to_link_mode(edata->lp_advertised, legacy.lp_advertised);
    	edata->eee_active = legacy.eee_active;
    	edata->eee_enabled = legacy.eee_enabled;
    	edata->tx_lpi_enabled = legacy.tx_lpi_enabled;
    	edata->tx_lpi_timer = legacy.tx_lpi_timer;
    	return 0;
    #else
    	struct tc956xmac_priv *priv = netdev_priv(dev);

    	if (!priv->dma_cap.eee)
    		return -EOPNOTSUPP;
    	return phylink_ethtool_get_eee(priv->phylink, edata);
    #endif
    }
    TC956X_GET_KEEE
        sed -i \
          -e '/^static int tc956xmac_ethtool_op_set_eee/e cat tc956x-get-keee.c' \
          -e '/^static int tc956xmac_ethtool_op_set_eee/,+1s/struct ethtool_eee/struct ethtool_keee/' \
          -e 's/\.get_eee = tc956xmac_ethtool_op_get_eee,/.get_eee = tc956xmac_get_keee,/' \
          -e 's/struct ethtool_ts_info \*info/struct kernel_ethtool_ts_info *info/' \
          -e '/^static int tc956xmac_ethtool_op_set_eee/,/^}/{ /#ifndef DEBUG_EEE/,/^#endif/c\
    \tret = phylink_ethtool_set_eee(priv->phylink, edata);
    }' \
          -e 's/adv_2p5 \&= ~phydev->eee_broken_modes;/adv_2p5 \&= ~linkmode_to_mii_eee_cap2_t(phydev->eee_disabled_modes);/' \
          -e 's/adv \&= ~phydev->eee_broken_modes;/adv \&= ~linkmode_to_mii_eee_cap1_t(phydev->eee_disabled_modes);/' \
          ubuntu/qcom/qps615/tc956xmac_ethtool.c
        rm tc956x-get-keee.c

        cat > ubuntu/qcom/Makefile << 'QCOM_MK'
    subdir-ccflags-y += -Wno-packed-bitfield-compat
    subdir-ccflags-y += -Wno-enum-int-mismatch
    obj-y += qps615/
    QCOM_MK
        if ! grep -Fq 'obj-$(CONFIG_ARCH_QCOM) += qcom/' ubuntu/Makefile; then
          printf '\nobj-$(CONFIG_ARCH_QCOM) += qcom/\n' >> ubuntu/Makefile
        fi

        cat > drivers/pci/controller/misc/Kconfig << 'QPS_KCONFIG'
    # SPDX-License-Identifier: GPL-2.0
    config QCOM_QPS615_PCIE_SWITCH
      bool "QCOM QPS615 PCIe Switch Driver"
      depends on PCI
      help
        Enable and initialize the QPS615 PCIe switch through I2C.
    QPS_KCONFIG
        cat > drivers/pci/controller/misc/Makefile << 'QPS_MAKEFILE'
    # SPDX-License-Identifier: GPL-2.0
    obj-$(CONFIG_QCOM_QPS615_PCIE_SWITCH) += qps615.o
    QPS_MAKEFILE
        if ! grep -Fq 'drivers/pci/controller/misc/Kconfig' drivers/pci/controller/Kconfig; then
          sed -i '/^endmenu/i source "drivers/pci/controller/misc/Kconfig"' drivers/pci/controller/Kconfig
        fi
        if ! grep -Fq 'obj-y += misc/' drivers/pci/controller/Makefile; then
          printf '\nobj-y += misc/\n' >> drivers/pci/controller/Makefile
        fi
  '';

  # Patched kernel source: Ubuntu's source diff and quilt series, then explicit
  # board-specific source ports and optional legacy Nix-only source fixes.
  patchedSrc =
    runCommand "linux-qcom-${version}-patched"
      {
        nativeBuildInputs = [ quilt ];
      }
      ''
        # Extract orig tarball
        tar xzf ${origTarball}
        cd ${sourceDirectory}

        # Apply debian diff to get debian/ directory
        gzip -dc ${debianDiff} | patch -p1

        # Apply all kernel patches from debian/patches/ using quilt
        export QUILT_PATCHES=debian/patches
        if [ -f debian/patches/series ]; then
          quilt push -a --fuzz=0
        fi

        # Clean up quilt state
        rm -rf .pc

        ${legacySourceFixes}
        ${legacyDriverIntegration}

        cd ..
        mv ${sourceDirectory} $out
      '';

  linuxArgs = {
    inherit version;
    modDirVersion = version;
    extraMeta.branch = kernelBranch;
    kernelPatches = lib.optionals (kernelBranch == "7.0") [
      {
        name = "fastrpc-unsigned-pd-mmap";
        patch = ./fastrpc-unsigned-pd-mmap.patch;
      }
      {
        name = "fastrpc-validate-copyback";
        patch = ./fastrpc-validate-copyback.patch;
      }
    ];

    src = patchedSrc;

    # Let NixOS handle config generation normally (autoModules = true by default).
    # We only need structuredExtraConfig for Qualcomm-specific options and to disable
    # modules that reference APIs removed by Ubuntu's patches.
    ignoreConfigErrors = ignoreConfigErrors;

    structuredExtraConfig =
      (with lib.kernel; {
        # Match Ubuntu's scheduler/preemption settings. Full preemption + HZ=1000
        # is critical for CDSP fastrpc: qcom_sysmon sends notifications to DSPs
        # with a 5s timeout, and the kernel thread processing DSP responses must
        # be scheduled fast enough to avoid timeout. With HZ=250 + voluntary
        # preemption, the thread misses the window → sysmon timeout → fastrpc broken.
        HZ_1000 = lib.mkForce yes;
        HZ_250 = lib.mkForce (option no);
        HZ = lib.mkForce (freeform "1000");
        PREEMPT = lib.mkForce yes;
        PREEMPT_VOLUNTARY = lib.mkForce no;
        PREEMPT_DYNAMIC = lib.mkForce yes;
        SCHED_CLUSTER = yes;

        # Match Ubuntu: KASAN HW tags changes DMA allocation behavior,
        # MODVERSIONS adds CRC symbol versioning
        KASAN = lib.mkForce yes;
        KASAN_HW_TAGS = yes;
        MODVERSIONS = yes;

        # BTF's resolve_btfids host utility currently fails to compile against
        # the target UAPI headers on aarch64 (glibc asm headers lack __u128).
        # BTF is optional for this device kernel; disable it to avoid building
        # that utility and its unnecessary debug metadata.
        DEBUG_INFO_BTF = lib.mkForce no;

        # ACPI_HOTPLUG_CPU is a hidden bool (no prompt) auto-selected by deps.
        # NixOS base config tries to set it explicitly which fails. Override as optional.
        ACPI_HOTPLUG_CPU = lib.mkForce (option yes);

        # Disable modules broken by Ubuntu's patches (reference removed APIs/structs)
        # or that reference headers not present in this kernel tree
        PCI_EPF_TEST = no;
        # Ubuntu's refreshed 6.8 patch set leaves XFS online-scrub calling a
        # helper that is absent from this tree. The feature is experimental and
        # not needed on this host; keep ordinary XFS filesystem support enabled.
        XFS_ONLINE_SCRUB = lib.mkForce (option no);
        SCSI_UFS_EXYNOS = no;
        WLAN_VENDOR_BCMDHD = no;
        CORESIGHT = no;
        PTP_QCOM_CLOCK_TSC = no;
        QCOM_WDT_CORE = yes;
        QTI_TZ_LOG = module;
        SENSORS_EMC2305 = yes;
        # Match Ubuntu settings for other SoC clock/pinctrl/interconnect drivers
        CLK_X1E80100_CAMCC = no;
        CLK_X1E80100_DISPCC = no;
        CLK_X1E80100_GCC = yes;
        CLK_X1E80100_GPUCC = no;
        PINCTRL_X1E80100 = yes;
        PINCTRL_SM8550 = yes;
        PINCTRL_SM8650 = yes;
        PINCTRL_SM7150 = module;
        SM_CAMCC_7150 = no;
        SM_DISPCC_7150 = no;
        SM_VIDEOCC_7150 = no;
        SND_SOC_X1E80100 = module;
        INTERCONNECT_QCOM_X1E80100 = yes;
        INTERCONNECT_QCOM_SM8550 = yes;
        INTERCONNECT_QCOM_SM8650 = yes;
        SM_CAMCC_8550 = module;
        SM_DISPCC_8550 = module;
        SM_DISPCC_8650 = yes;
        SM_GPUCC_8550 = module;
        SM_GPUCC_8650 = yes;

        # Ubuntu's qcom-rpmh-regulator calls devm_regulator_debug_register unconditionally
        REGULATOR_DEBUG_CONTROL = yes;

        # QCA8081 2.5G Ethernet PHY (on IQ-9075 EVK RJ45 port)
        QCA808X_PHY = yes;

        # QPS615 PCIe Ethernet switch (out-of-tree driver in ubuntu/qcom/qps615/)
        QCOM_QPS615_PCIE_SWITCH = yes;

        # TrustZone memory and secure communication
        QCOM_TZMEM_MODE_SHMBRIDGE = yes;
        QCOM_QSEECOM = yes;
        QCOM_QSEECOM_UEFISECAPP = yes;

        # Qualcomm Secure Invoke (SMCInvoke) - required for CDSP fastrpc on secured platforms
        QCOM_SCM_ADDON = yes;
        QCOM_SI_CORE = module;
        QCOM_SI_CORE_WQ = yes;
        QCOM_SI_CORE_MEM_OBJECT = module;
        QCOM_SI_CORE_XTS = module;

        # Secure buffer and memory sharing with TrustZone
        QCOM_SECURE_BUFFER = yes;
        QCOM_MEM_BUF = yes;
        QCOM_MEM_BUF_DEV = yes;

        # DMA-BUF heaps - needed for fastrpc buffer allocation
        DMABUF_HEAPS_SYSTEM = yes;
        QCOM_DMABUF_HEAPS = yes;
        QCOM_DMABUF_HEAPS_SYSTEM = yes;
        QCOM_DMABUF_HEAPS_CMA = yes;
        QCOM_DMABUF_HEAPS_SYSTEM_SECURE = yes;

        # Subsystem communication and remoteproc infrastructure
        QCOM_SSC_BLOCK_BUS = yes;
        QCOM_QMI_HELPERS = yes;
        QCOM_PDR_HELPERS = yes;
        QCOM_APR = yes;
        QCOM_SYSMON = module;
        QCOM_PIL_INFO = module;
        QCOM_RPROC_COMMON = module;
        REMOTEPROC_CDEV = yes;
        QCOM_FORCE_WDOG_BITE_ON_PANIC = yes;
        QCOM_WATCHDOG_IPI_PING = yes;
        QCOM_MEMORY_DUMP_V2 = yes;
        QCOM_SOC_DEBUG = yes;
        QCOM_DCC = yes;

        # Match Ubuntu y/m settings for platform drivers
        ARM_QCOM_CPUFREQ_NVMEM = module;
        ARM_SMMU_QCOM_DEBUG = yes;
        ARM_SMMU_QCOM_TBU = yes;
        ARM_SMMU_V3_SVA = yes;
        BACKLIGHT_QCOM_WLED = yes;
        CLK_QCOM_DEBUG = yes;
        DMABUF_HEAPS_CMA = yes;
        GUNYAH = yes;
        GUNYAH_QCOM_PLATFORM = yes;
        GUNYAH_VCPU = yes;
        GUNYAH_IRQFD = yes;
        GUNYAH_IOEVENTFD = yes;
        GUNYAH_DRIVERS = yes;
        I2C_QCOM_GENI = yes;
        INTERCONNECT_QCOM_QCS8300 = yes;
        MFD_I2C_PMIC = yes;
        QCOM_NET_PHYLIB = yes;
        QCOM_SOCINFO = yes;
        QCOM_SPM = yes;
        QCOM_TSENS = module;
        PHY_QCOM_QMP = yes;
        PHY_QCOM_QMP_PCIE = yes;
        PHY_QCOM_QMP_PCIE_8996 = yes;
        PHY_QCOM_QMP_UFS = yes;
        PHY_QCOM_QMP_USB = yes;
        PHY_QCOM_USB_SNPS_FEMTO_V2 = yes;
        REGULATOR_QCOM_PM8008 = yes;
        REGULATOR_QCOM_REFGEN = yes;
        SCSI_UFS_QCOM = yes;
        USB_DWC3_QCOM = module;
        RPMSG_NS = module;
        RPMSG_VIRTIO = module;

        # Match Ubuntu's settings to avoid the CDSP fastrpc ENOMEM race during
        # boot. Without these, the kernel's fastrpc probe loses a glink-intent
        # allocation race; restarting the DSP afterwards leaves the firmware in
        # a state where sysmon/ssctl never register, breaking fastrpc entirely.
        #
        # FW_DEVLINK_SYNC_STATE_TIMEOUT: safety valve that forces sync_state()
        #   on suppliers that never get probed (e.g. LPASS pinctrl on this EVK
        #   stays in deferred-probe). Without it, ICC providers that CDSP
        #   depends on are blocked and the fastrpc probe runs in a degraded
        #   environment, hitting ENOMEM allocating glink intent buffers.
        FW_DEVLINK_SYNC_STATE_TIMEOUT = lib.mkForce yes;
        # REGULATOR_PROXY_CONSUMER: holds bootloader-on regulators ON until a
        # real consumer registers a vote. Without it (loaded as module after
        # qcom_q6v5_pas probes), DSP power rails can briefly glitch off,
        # corrupting firmware state.
        REGULATOR_PROXY_CONSUMER = lib.mkForce yes;
        # DEVFREQ governors built-in so interconnect bandwidth scaling is
        # available before CDSP firmware sends its first bandwidth request.
        DEVFREQ_GOV_PASSIVE = lib.mkForce yes;
        DEVFREQ_GOV_PERFORMANCE = lib.mkForce yes;
        DEVFREQ_GOV_POWERSAVE = lib.mkForce yes;
        # Match Ubuntu's CMA layout (7 areas of ~4.6MB instead of 19 of ~1.7MB)
        # so fastrpc's larger contiguous allocations don't fail with ENOMEM.
        CMA_AREAS = lib.mkForce (freeform "7");
      })
      // kernelConfigOverrides;

    # Use GCC 13 to match Ubuntu's build toolchain
    stdenv = kernelStdenv;

    # GCC 13.4 (NixOS) is stricter than 13.3 (Ubuntu) - these were warnings in 13.3
    extraMakeFlags = [
      "KCFLAGS=-Wno-error=implicit-function-declaration -Wno-error=incompatible-pointer-types -Wno-error=int-conversion"
    ];

    extraMeta.platforms = [ "aarch64-linux" ];
  };

in
buildLinux (linuxArgs // (args.argsOverride or { }))
