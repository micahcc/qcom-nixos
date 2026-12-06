{ config, lib, pkgs }:
let
  cfg = config.hardware.qualcomm.iq-9075-evk.diskImage;
in
pkgs.writeShellScriptBin "install-nvme" ''
  set -euo pipefail
  export PATH=${lib.makeBinPath (with pkgs; [ coreutils e2fsprogs jq systemd util-linux ])}

  die() { echo "ERROR: $*" >&2; exit 1; }
  usage() {
    echo "Usage: sudo install-nvme [--prepare] [<flake>#<nixos-configuration>] [nix flake options]"
    echo "--prepare creates and formats partition 1 on the target's blank NVMe, after confirmation."
    echo "Without --prepare the target root must already be formatted and empty."
  }

  prepare=0
  if [[ ''${1:-} == --prepare ]]; then
    prepare=1
    shift
  fi
  case "''${1:-}" in
    -h|--help) usage; exit 0 ;;
    ""|--*) ref=${lib.escapeShellArg (if cfg.nvmeInstallTarget == null then "" else cfg.nvmeInstallTarget)} ;;
    *) ref="$1"; shift ;;
  esac
  if [[ "$ref" != ?*#?* ]]; then
    usage >&2
    die "Supply a target configuration or set diskImage.nvmeInstallTarget when building UFS."
  fi
  (( EUID == 0 )) || die "Run as root on the board."
  flake="''${ref%#*}"
  host="''${ref##*#}"
  [[ "$host" =~ ^[a-zA-Z0-9_-]+$ ]] || die "Invalid configuration name."
  target="$flake#nixosConfigurations.$host.config"
  nix=(${config.nix.package}/bin/nix --extra-experimental-features 'nix-command flakes')

  layout=$("''${nix[@]}" eval --json "$@" --apply 'c: {
    external = c.hardware.qualcomm.iq-9075-evk.externalStorage.enable;
    root = c.fileSystems."/".device;
    esp = c.fileSystems."/boot".device;
  }' -- "$target")
  [[ $(jq -r .external <<< "$layout") == true ]] || die "Target must enable externalStorage."
  root=$(jq -er .root <<< "$layout")
  esp=$(jq -er .esp <<< "$layout")
  [[ -b "$esp" && $(blkid -p -s TYPE -o value -- "$esp") == vfat ]] || die "Expected a FAT ESP at $esp."

  blank_nvme() {
    [[ "$root" == /dev/disk/by-id/nvme-*-part1 ]] ||
      die "--prepare requires a target rootDevice of /dev/disk/by-id/nvme-…-part1."
    disk="''${root%-part1}"
    [[ -b "$disk" && $(lsblk -dnro TYPE -- "$disk") == disk &&
       $(lsblk -dnro TRAN -- "$disk") == nvme ]] || die "Not a whole NVMe disk: $disk."
    [[ ! -e "$root" && $(lsblk -nro TYPE -- "$disk") == disk &&
       -z $(lsblk -nro MOUNTPOINTS -- "$disk") ]] || die "Refusing to prepare an in-use or partitioned disk."
    local signatures
    signatures=$(wipefs --no-act --noheadings -o TYPE -- "$disk")
    [[ -z "$signatures" ]] || die "Refusing to prepare a disk with existing signatures."
  }
  if (( prepare )); then
    blank_nvme
  else
    [[ -b "$root" ]] || die "Root partition $root is missing. Prepare it first, or use --prepare."
  fi

  # Keep the independently built deploy closure alive while installing it.
  tmp=$(mktemp -d)
  trap 'rm -rf -- "$tmp"' EXIT
  "''${nix[@]}" build --out-link "$tmp/installer" "$@" -- "$target.system.build.flashScript"
  installers=("$tmp/installer/bin/"*)
  [[ ''${#installers[@]} == 1 && -x "''${installers[0]}" ]] || die "Expected one installer."

  if (( prepare )); then
    lsblk -dn -o PATH,SIZE,MODEL,SERIAL -- "$disk"
    echo "Create GPT and an ext4 root on $disk for $ref."
    read -r -p 'Type INSTALL to continue: ' confirm
    [[ "$confirm" == INSTALL ]] || exit 1
    blank_nvme
    printf 'label: gpt\n\ntype=L\n' | sfdisk --wipe never --wipe-partitions never -- "$disk"
    udevadm settle
    [[ -b "$root" ]] || die "Partition created but $root did not appear."
    mkfs.ext4 -L nixos-external -- "$root"
  fi

  "''${installers[0]}" flash
''
