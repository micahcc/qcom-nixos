# Builds a raw disk image suitable for flashing to the IQ-9075 EVK via qdl.
# The image has:
#   - GPT partition table (4096-byte sectors to match UFS)
#   - EFI System Partition (512MB, FAT32)
#   - Optional swap partition
#   - Root partition (ext4, last so it can grow on first boot)
#
# Enable with: hardware.qualcomm.iq-9075-evk.diskImage.enable = true;
# Exposes:     config.system.build.diskImage and, with a payload, installNvme
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.hardware.qualcomm.iq-9075-evk.diskImage;
  hostname = config.networking.hostName;
  hasSwap = cfg.swapSizeMB > 0;
  hasNvmeInstaller = cfg.nvmeInstaller != null;

  installNvme = import ./install-nvme-command.nix {
    inherit config lib pkgs;
    inherit (cfg) nvmeInstaller;
  };

  rootfsImage = pkgs.callPackage (
    {
      runCommand,
      dosfstools,
      e2fsprogs,
      util-linux,
      mtools,
      coreutils,
      findutils,
      python3,
      fakeroot,
      closureInfo,
    }:
    let
      # The UFS system references the same installNvme package exported below,
      # which in turn references the independently built NVMe system.
      closure = closureInfo { rootPaths = [ config.system.build.toplevel ]; };
    in
    runCommand "${hostname}-disk-image"
      {
        nativeBuildInputs = [
          dosfstools
          e2fsprogs
          util-linux
          mtools
          coreutils
          findutils
          python3
          fakeroot
        ];
      }
      ''
              # Build root filesystem contents
              mkdir -p rootfs/nix/store
              mkdir -p rootfs/boot
              mkdir -p rootfs/etc
              mkdir -p rootfs/sbin
              mkdir -p rootfs/run
              mkdir -p rootfs/tmp
              mkdir -p rootfs/var
              mkdir -p rootfs/nix/var/nix/profiles
              mkdir -p rootfs/nix/var/nix/gcroots
              mkdir -p rootfs/nix/var/nix/daemon-socket

              # Copy all store paths
              while IFS= read -r path; do
                cp -a "$path" rootfs/nix/store/
              done < ${closure}/store-paths

              # Include registration file for first-boot DB population
              cp ${closure}/registration rootfs/nix/var/nix/registration

              # Set up system profile
              ln -s ${config.system.build.toplevel} rootfs/nix/var/nix/profiles/system

              # Create init symlink
              ln -s ${config.system.build.toplevel}/init rootfs/sbin/init

              # NixOS markers
              touch rootfs/etc/NIXOS
              echo "${hostname}" > rootfs/etc/hostname

              # Size the image for ext4, not the builder's filesystem. Allow one
              # 4 KiB block of rounding per entry, then room for metadata and reserves.
              bytes=$(du -sb --count-links rootfs | cut -f1)
              entries=$(find rootfs -printf . | wc -c)
              data_mib=$(( (bytes + entries * 4096 + 1048575) / 1048576 ))
              root_mb=$(( data_mib + data_mib / 8 + 512 ))
              if (( root_mb < ${toString cfg.rootMinSizeMB} )); then root_mb=${toString cfg.rootMinSizeMB}; fi
              echo "Root filesystem size: ''${root_mb} MiB (closure + ext4 headroom)"
              truncate -s ''${root_mb}M rootfs.img
              # Use fakeroot so mkfs.ext4 -d records root ownership for all files.
              fakeroot -- mkfs.ext4 -b 4096 -L nixos -d rootfs rootfs.img

              # Create EFI partition with GRUB
              truncate -s ${toString cfg.espSizeMB}M efi.img
              mkfs.vfat -F 32 -S ${toString cfg.sectorSize} -n ESP efi.img
              mmd -i efi.img ::EFI
              mmd -i efi.img ::EFI/BOOT
              mmd -i efi.img ::EFI/nixos
              mmd -i efi.img ::EFI/nixos-ufs
              mmd -i efi.img ::grub

              # Use the UFS closure's boot parameters for both the default loader and recovery.
              kernel_params=$(<${config.system.build.toplevel}/kernel-params)
              cat > grub.cfg <<EOF
        insmod part_gpt
        insmod fat
        insmod search
        set timeout=3
        set default=0

        search --file --set=root /EFI/nixos/kernel

        menuentry "NixOS" {
          linux /EFI/nixos/kernel init=${config.system.build.toplevel}/init $kernel_params
          initrd /EFI/nixos/initrd
        }
        EOF

              # Build standalone GRUB EFI binary with embedded config
              ${pkgs.grub2_efi}/bin/grub-mkstandalone \
                --format=arm64-efi \
                --modules="part_gpt fat search" \
                --output=BOOTAA64.EFI \
                "boot/grub/grub.cfg=grub.cfg"

              mcopy -i efi.img BOOTAA64.EFI ::EFI/BOOT/BOOTAA64.EFI
              # The external install replaces the default loader, not this entry.
              mcopy -i efi.img BOOTAA64.EFI ::EFI/nixos-ufs/BOOTAA64.EFI
              mcopy -i efi.img grub.cfg ::grub/grub.cfg

              # Copy kernel and initrd
              mcopy -i efi.img ${config.boot.kernelPackages.kernel}/${config.system.boot.loader.kernelFile} ::EFI/nixos/kernel
              mcopy -i efi.img ${config.system.build.initialRamdisk}/${config.system.boot.loader.initrdFile} ::EFI/nixos/initrd

              # Assemble final GPT disk image with configured sector size
              # The IQ-9075 UFS uses 4096-byte physical sectors; UEFI reads GPT at LBA1 = byte 4096
              efi_sectors=$(( ${toString cfg.espSizeMB} * 1024 * 1024 / ${toString cfg.sectorSize} ))
              root_sectors=$(( root_mb * 1024 * 1024 / ${toString cfg.sectorSize} ))
              swap_start=$(( 256 + efi_sectors ))
              swap_sectors=$(( ${toString cfg.swapSizeMB} * 1024 * 1024 / ${toString cfg.sectorSize} ))
              root_start=$(( swap_start + swap_sectors ))
              total_sectors=$(( root_start + root_sectors + 5 ))
              image=${if hasSwap then "disk.raw" else "$out"}
              truncate -s $(( total_sectors * ${toString cfg.sectorSize} )) "$image"

              partitions=("256:$efi_sectors:C12A7328-F81F-11D2-BA4B-00A0C93EC93B:efi")
              ${lib.optionalString hasSwap ''
                partitions+=("$swap_start:$swap_sectors:0657FD6D-A4AB-43C4-84E5-0933C84B4F4F:ufs-swap")
              ''}
              partitions+=("$root_start:$root_sectors:B921B045-1DF0-41C3-AF44-4C6F280D3FAE:writable")
              python3 ${../../pkgs/gpt4k.py} "$image" ${toString cfg.sectorSize} "''${partitions[@]}"
              dd if=efi.img of="$image" bs=${toString cfg.sectorSize} seek=256 conv=notrunc,sparse
              dd if=rootfs.img of="$image" bs=${toString cfg.sectorSize} seek="$root_start" conv=notrunc,sparse

              ${lib.optionalString hasSwap ''
                # Write the swap header, not 36+ GiB of unused swap data. Firehose
                # skips the remainder using an Android sparse DONT_CARE chunk.
                truncate -s ${toString cfg.swapSizeMB}M swap.img
                chmod 600 swap.img
                mkswap --pagesize 4096 --label ufs-swap swap.img
                dd if=swap.img of="$image" bs=${toString cfg.sectorSize} seek="$swap_start" count=1 conv=notrunc
                python3 ${../../pkgs/sparse-ufs.py} "$image" "$out" ${toString cfg.sectorSize} \
                  "$(( swap_start + 1 ))" "$(( swap_sectors - 1 ))"
              ''}
      ''
  ) { };
in
{
  options.hardware.qualcomm.iq-9075-evk.diskImage = {
    enable = lib.mkEnableOption "IQ-9075 EVK disk image builder (system.build.diskImage)";

    sectorSize = lib.mkOption {
      type = lib.types.int;
      default = 4096;
      description = "Sector size in bytes for the GPT partition table (must match UFS physical sector size).";
    };

    espSizeMB = lib.mkOption {
      type = lib.types.int;
      default = 512;
      description = "Size of the EFI System Partition in megabytes.";
    };

    nvmeInstaller = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = null;
      description = ''
        An external-storage configuration's system.build.flashScript. Its
        closure is preloaded as a separate payload on the UFS image so
        install-nvme can install it without evaluating or building a flake.
      '';
    };

    swapSizeMB = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 0;
      description = ''
        Size in MiB of an optional UFS swap partition named ufs-swap.
        A nonzero size produces an Android sparse image for qdl instead of a raw image.
      '';
    };

    rootMinSizeMB = lib.mkOption {
      type = lib.types.int;
      default = 2048;
      description = "Minimum root partition size in megabytes (actual size may be larger to fit the nix store closure).";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !(config.hardware.qualcomm.iq-9075-evk.externalStorage.enable or false);
        message = "The IQ-9075 EVK disk image targets UFS. Disable diskImage when using externalStorage.";
      }
      {
        assertion = !hasSwap || cfg.sectorSize == 4096;
        message = "The IQ-9075 EVK UFS swap image requires 4096-byte sectors.";
      }
    ];
    environment.systemPackages = lib.optional hasNvmeInstaller installNvme;
    system.build.diskImage = rootfsImage;
    system.build.installNvme = lib.mkIf hasNvmeInstaller installNvme;
  };
}
