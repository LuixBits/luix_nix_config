{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    ./hardware-configuration.nix
    ../common/base.nix
    ../features/audio.nix
    ../features/flatpak.nix
    ../features/security.nix
    ../features/virt-manager.nix
    ../features/work.nix
    inputs.nixos-hardware.nixosModules.framework-amd-ai-300-series
    inputs.spatial-input.nixosModules.default
  ];

  hardware.spatial-input = {
    enable = true;
    wheel.enable = true;
  };

  # Some Wi-Fi networks advertise IPv6 without working Internet access.
  # Prefer IPv4 for dual-stack hosts, keeping IPv6 loopback first. Setting
  # any precedence entry replaces glibc's entire default table.
  networking.getaddrinfo.precedence = {
    "::1/128" = 50;
    "::ffff:0:0/96" = 45;
    "::/0" = 40;
    "2002::/16" = 30;
    "::/96" = 20;
  };

  users.users.luiz = {
    description = "Luiz";
    uid = 1000;
    home = "/home/luiz";
    extraGroups = [ "video" ];
  };

  # The model-specific module supplies Framework EC, fingerprint, audio,
  # power, and the normal AMD graphics integration. Do not import the shared
  # ROCm desktop feature or any Intel/NVIDIA settings here.
  hardware.cpu.amd.updateMicrocode = true;
  services.xserver.videoDrivers = [ "amdgpu" ];

  environment.systemPackages = with pkgs; [
    brightnessctl
    pciutils
  ];

  assertions = [
    {
      assertion = !config.hardware.cpu.intel.updateMicrocode;
      message = "The AMD Framework host must not enable Intel CPU microcode.";
    }
    {
      assertion = lib.all (
        driver: driver != "intel" && driver != "nvidia"
      ) config.services.xserver.videoDrivers;
      message = "The AMD Framework host must not enable Intel or NVIDIA video drivers.";
    }
  ];

  system.stateVersion = "26.05";
}
