# A standalone UFS system that can install a separately configured NVMe system.
# Set diskImage.nvmeInstallTarget for a no-checkout install, and configure login.
{ lib, pkgs, ... }:
{
  imports = [ ../default.nix ];

  nixpkgs.hostPlatform = lib.mkDefault "aarch64-linux";
  hardware.qualcomm.device = lib.mkDefault "iq-9075-evk";
  hardware.qualcomm.iq-9075-evk = {
    firmware.enable = lib.mkDefault true;
    diskImage = {
      enable = lib.mkDefault true;
      espSizeMB = lib.mkDefault 2048;
    };
    flashScript.enable = lib.mkDefault true;
  };

  networking.useNetworkd = lib.mkDefault true;
  networking.useDHCP = lib.mkDefault true;
  boot.loader.grub.configurationLimit = lib.mkDefault 2;
  environment.systemPackages = [ pkgs.git ];
}
