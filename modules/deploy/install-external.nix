# The external-storage variant of the flash script runs on the booted board.
{
  config,
  lib,
  pkgs,
  scriptName,
}:
let
  layout = builtins.toJSON {
    external = true;
    root = config.fileSystems."/".device;
    esp = config.fileSystems."/boot".device;
  };
in
pkgs.writeShellScriptBin scriptName ''
  set -euo pipefail
  export PATH=${
    lib.makeBinPath (
      with pkgs;
      [
        coreutils
        findutils
        gnugrep
        util-linux
        config.nix.package
      ]
    )
  }

  usage() {
    echo "Usage: $(basename "$0") flash|flash-os"
    echo "Install the configured NixOS closure from a running system on the board."
    echo "Requires an empty, preformatted ext4 root and a FAT ESP. No QDL or formatting."
  }

  die() { echo "ERROR: $*" >&2; exit 1; }

  case "''${1:-}" in
    flash|flash-os) [[ "$#" == 1 ]] || die "Unexpected arguments." ;;
    --print-layout) printf '%s\n' ${lib.escapeShellArg layout}; exit 0 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 1 ;;
  esac
  [[ "$EUID" == 0 ]] || die "Run as root on the board."

  root_device=${lib.escapeShellArg config.fileSystems."/".device}
  esp_device=${lib.escapeShellArg config.fileSystems."/boot".device}
  system=${config.system.build.toplevel}

  [[ -b "$root_device" && -b "$esp_device" ]] || die "Configured root or ESP block device not found."
  root_device=$(realpath -e -- "$root_device")
  esp_device=$(realpath -e -- "$esp_device")
  [[ "$root_device" != "$esp_device" ]] || die "Root and ESP must be different devices."
  [[ $(blkid -p -s TYPE -o value -- "$root_device") == ext4 ]] || die "Expected ext4 on $root_device."
  [[ $(blkid -p -s TYPE -o value -- "$esp_device") == vfat ]] || die "Expected FAT on $esp_device."

  root_id=$(lsblk -dnro MAJ:MIN -- "$root_device")
  mounted=$(findmnt -nro MAJ:MIN)
  if grep -Fxq -- "$root_id" <<< "$mounted"; then
    die "$root_device is already mounted. Refusing to install over it."
  fi

  mkdir -p /mnt
  target=$(mktemp -d /mnt/qcom-install.XXXXXX)
  root_mounted=0
  esp_mounted=0
  cleanup() {
    if (( esp_mounted )); then umount "$target/boot" || return; fi
    if (( root_mounted )); then umount "$target" || return; fi
    rmdir "$target"
  }
  trap cleanup EXIT

  # Check that root is empty without replaying the ext4 journal on inspection.
  mount -t ext4 -o ro,noload -- "$root_device" "$target"
  root_mounted=1
  contents=$(find "$target" -mindepth 1 -maxdepth 1 ! -name lost+found ! -name boot -print -quit)
  if [[ -n "$contents" ]]; then
    die "$root_device is not empty. This command is for fresh installs only."
  fi
  # A failed install can leave the empty ESP mountpoint behind.
  if [[ -e "$target/boot" || -L "$target/boot" ]]; then
    [[ -d "$target/boot" && ! -L "$target/boot" ]] || die "Unexpected /boot on $root_device."
    contents=$(find "$target/boot" -mindepth 1 -maxdepth 1 -print -quit)
    [[ -z "$contents" ]] || die "/boot on $root_device is not empty."
  fi
  umount "$target"
  root_mounted=0

  echo "Install $system to $root_device and update GRUB on $esp_device."
  echo "Back up the ESP first if it is shared with another system."
  read -rp "Continue? [y/N] " confirm
  [[ "$confirm" =~ ^[Yy]$ ]] || exit 1

  mount -t ext4 -- "$root_device" "$target"
  root_mounted=1
  mkdir -p "$target/boot"
  mount -t vfat -- "$esp_device" "$target/boot"
  esp_mounted=1

  ${pkgs.nixos-install}/bin/nixos-install --root "$target" --system "$system" --no-channel-copy
  echo "External install complete. Reboot when ready."
''
