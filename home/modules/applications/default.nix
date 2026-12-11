{ lib, pkgs, ... }:
let
  firefoxDesktop = "firefox.desktop";
  herdrAdminFirefox = pkgs.writeShellApplication {
    name = "herdr-firefox-admin";
    runtimeInputs = [ pkgs.firefox pkgs.coreutils ];
    text = ''
      data_home="''${XDG_DATA_HOME:-$HOME/.local/share}"
      profile_dir="$data_home/luix-browser-profiles/firefox-admin"
      install -d -m 0700 "$profile_dir"

      if [ "$#" -eq 0 ]; then
        set -- about:blank
      fi

      exec firefox \
        --no-remote \
        --profile "$profile_dir" \
        --new-window "$1"
    '';
  };
  herdrNormalChromium = pkgs.writeShellApplication {
    name = "herdr-chromium-normal";
    runtimeInputs = [ pkgs.chromium pkgs.coreutils ];
    text = ''
      data_home="''${XDG_DATA_HOME:-$HOME/.local/share}"
      profile_dir="$data_home/luix-browser-profiles/chromium-normal"
      install -d -m 0700 "$profile_dir"

      if [ "$#" -eq 0 ]; then
        set -- \
          "https://discord.com/app" \
          "https://www.youtube.com/"
      fi

      exec chromium \
        --user-data-dir="$profile_dir" \
        --new-window \
        "$@"
    '';
  };
  firefoxWebHandlers = lib.genAttrs [
    "application/rss+xml"
    "application/xhtml+xml"
    "application/xml"
    "application/vnd.mozilla.xul+xml"
    "text/html"
    "text/xml"
    "x-scheme-handler/http"
    "x-scheme-handler/https"
  ] (_: [ firefoxDesktop ]);
in
{
  home.sessionVariables.BROWSER = "firefox";

  home.packages = with pkgs; [
    # Core utilities
    clinfo
    cliphist
    freshfetch
    ripgrep
    stow
    unzip
    wget
    wl-clipboard

    # Desktop apps
    bitwarden-desktop
    bottles
    chromium
    discord
    fido2-manage
    firefox
    herdrAdminFirefox
    herdrNormalChromium
    gnome-disk-utility
    gimp-with-plugins
    impression
    libreoffice
    nautilus
    obsidian
    qpwgraph
    qownnotes
    vlc
    kdePackages.okular

    # Media tools
    audacity
    ffmpeg
    orca-slicer
    yt-dlp

    # Music tools
    chromaprint
    picard
    termsonic
  ];

  programs.obs-studio = {
    enable = true;
    plugins = [
      pkgs.obs-studio-plugins.obs-pipewire-audio-capture
    ];
  };

  xdg.mimeApps = {
    enable = true;
    associations.added = firefoxWebHandlers;
    defaultApplications = {
      "inode/directory" = [ "org.gnome.Nautilus.desktop" ];
    } // firefoxWebHandlers;
  };
}
