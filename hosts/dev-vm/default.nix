{ inputs, modulesPath, pkgs, ... }:
let
  aiPackages = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  unstable = import inputs.nixpkgs-unstable {
    inherit (pkgs.stdenv.hostPlatform) system;
    config.allowUnfree = true;
  };
in
{
  imports = [ (modulesPath + "/virtualisation/qemu-vm.nix") ];

  networking.hostName = "dev-vm";
  networking.networkmanager.enable = true;
  time.timeZone = "Europe/Zurich";
  i18n.defaultLocale = "en_GB.UTF-8";
  system.stateVersion = "26.05";

  virtualisation = {
    cores = 4;
    memorySize = 8192;
    diskSize = 40 * 1024;
    graphics = true;
    writableStore = true;
    writableStoreUseTmpfs = false;
    forwardPorts = [
      {
        from = "host";
        host.address = "127.0.0.1";
        host.port = 2222;
        guest.port = 22;
      }
    ];
    sharedDirectories.bootstrap = {
      source = ''"$VM_STATE_DIR/bootstrap"'';
      target = "/etc/vm-bootstrap";
      securityModel = "none";
    };
    qemu.forceAccel = true;
    qemu.options = [
      "-display none"
      "-vnc 127.0.0.1:8"
      "-device virtio-vga,xres=1600,yres=1000"
      "-serial stdio"
      "-monitor none"
    ];
  };

  services.xserver = {
    enable = true;
    xkb.layout = "ch";
    desktopManager.xfce = {
      enable = true;
      # This guest uses desktop autologin and SSH keys, with no login password.
      enableScreensaver = false;
    };
    displayManager.lightdm.enable = true;
  };
  services.displayManager = {
    defaultSession = "xfce";
    autoLogin = {
      enable = true;
      user = "luiz";
    };
  };
  console.keyMap = "sg";
  services.libinput.enable = true;
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  users.users.luiz = {
    isNormalUser = true;
    uid = 1000;
    description = "Luiz";
    extraGroups = [ "wheel" "networkmanager" ];
    initialHashedPassword = "!";
  };
  security.sudo.wheelNeedsPassword = false;
  systemd.services.dev-vm-ssh-key = {
    description = "Install the VM's dedicated SSH public key";
    wantedBy = [ "multi-user.target" ];
    before = [ "sshd.service" ];
    after = [ "local-fs.target" ];
    unitConfig.RequiresMountsFor = [ "/etc/vm-bootstrap" "/home/luiz" ];
    serviceConfig.Type = "oneshot";
    script = ''
      ${pkgs.coreutils}/bin/install -d -m 0700 -o luiz -g users /home/luiz/.ssh
      ${pkgs.coreutils}/bin/install -m 0600 -o luiz -g users \
        /etc/vm-bootstrap/authorized_keys /home/luiz/.ssh/authorized_keys
    '';
  };

  nixpkgs.config.allowUnfree = true;
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  programs.git = {
    enable = true;
    config = {
      init.defaultBranch = "main";
      user.name = "LuixBits";
      user.email = "contact@luizperren.dev";
    };
  };
  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
  };
  programs.firefox.enable = true;
  environment.systemPackages = with pkgs; [
    unstable.vscode
    aiPackages.codex
    aiPackages.claude-code
    curl
    wget
    ripgrep
    fd
    jq
    unzip
    gcc
    gnumake
    python3
    nodejs
    xdg-utils
  ];
  fonts.packages = with pkgs; [ dejavu_fonts liberation_ttf ];
}
