{
  config,
  lib,
  pkgs,
  nvmeInstaller,
}:
pkgs.writeShellScriptBin "install-nvme" ''
  set -euo pipefail
  export PATH=${
    lib.makeBinPath (
      with pkgs;
      [
        coreutils
        e2fsprogs
        jq
        systemd
        util-linux
      ]
    )
  }

  die() { echo "ERROR: $*" >&2; exit 1; }
  (( $# == 0 )) || die "Usage: sudo install-nvme"
  (( EUID == 0 )) || die "Run as root on the board."

  # This store reference makes the exact NVMe payload part of the package closure.
  payload=${nvmeInstaller}
  ${config.nix.package}/bin/nix --extra-experimental-features nix-command \
    path-info --recursive -- "$payload" >/dev/null || die "Preloaded NVMe closure is not registered."
  programs=("$payload"/bin/*)
  [[ ''${#programs[@]} == 1 && -x "''${programs[0]}" ]] || die "Expected one installer in $payload."
  installer="''${programs[0]}"
  layout=$("$installer" --print-layout)
  [[ $(jq -r .external <<< "$layout") == true ]] || die "Target must enable externalStorage."
  root=$(jq -er .root <<< "$layout")
  esp=$(jq -er .esp <<< "$layout")
  [[ -b "$esp" && $(blkid -p -s TYPE -o value -- "$esp") == vfat ]] || die "Expected a FAT ESP at $esp."

  blank_nvme() {
    [[ -b "$disk" && $(lsblk -dnro TYPE -- "$disk") == disk &&
       $(lsblk -dnro TRAN -- "$disk") == nvme ]] || die "Not a whole NVMe disk: $disk."
    [[ ! -e "$root" && $(lsblk -nro TYPE -- "$disk") == disk &&
       -z $(lsblk -nro MOUNTPOINTS -- "$disk") ]] || die "Refusing to prepare an in-use or partitioned disk."
    local signatures
    signatures=$(wipefs --no-act --noheadings --output TYPE -- "$disk")
    [[ -z "$signatures" ]] || die "Refusing to prepare a disk with existing signatures."
  }

  if [[ ! -b "$root" ]]; then
    [[ "$root" == /dev/disk/by-id/nvme-*-part1 ]] ||
      die "To partition a blank NVMe, configure rootDevice as /dev/disk/by-id/nvme-…-part1."
    disk="''${root%-part1}"
    blank_nvme
    lsblk -dn -o PATH,SIZE,MODEL,SERIAL -- "$disk"
    echo "Create GPT and an ext4 root on $disk for the preloaded NVMe installer."
    read -r -p 'Type INSTALL to continue: ' confirm
    [[ "$confirm" == INSTALL ]] || exit 1
    blank_nvme
    printf 'label: gpt\n\ntype=L\n' | sfdisk --wipe never --wipe-partitions never -- "$disk"
    udevadm settle
    [[ -b "$root" ]] || die "Partition created but $root did not appear."
    mkfs.ext4 -L nixos-external -- "$root"
  fi

  "$installer" flash
''
