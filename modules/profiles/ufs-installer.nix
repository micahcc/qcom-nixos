# A standalone UFS system that can install a separately configured NVMe system.
# Configure diskImage.nvmeInstaller and login for the UFS system.
{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [ ../default.nix ];

  assertions = [
    {
      assertion = config.hardware.qualcomm.iq-9075-evk.diskImage.nvmeInstaller != null;
      message = "The UFS installer profile requires diskImage.nvmeInstaller to preload the NVMe closure.";
    }
  ];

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
