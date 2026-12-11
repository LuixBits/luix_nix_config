{ inputs, lib, pkgs, ... }:
let
  codex = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.codex;
  # Herdr bootstraps some panes by absolute path and restores others via PATH.
  # Both routes use this package. Later CLI overrides still take precedence.
  herdrAwareCodex = pkgs.symlinkJoin {
    name = "${codex.name}-herdr";
    paths = [ codex ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/codex" --run 'if [ "''${HERDR_ENV:-}" = 1 ]; then
        set -- -c model=gpt-6.2-astra "$@"
      fi'
    '';
    inherit (codex) meta;
  };

  # Temporary side-by-side build until llm-agents packages Codex 0.177.1 or newer.
  codexAstra = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "codex-astra";
    version = "0.177.1";

    src = pkgs.fetchurl {
      url = "https://github.com/openai/codex/releases/download/rust-v${version}/codex-package-x86_64-unknown-linux-musl.tar.gz";
      hash = "sha256-rd3aVOSGpB44twB3HUuw2hodUcx3orV9vQ6/sI8Gq/M=";
    };

    sourceRoot = ".";
    nativeBuildInputs = [ pkgs.makeWrapper ];
    dontBuild = true;
    dontFixup = true;
    installPhase = ''
      runHook preInstall
      mkdir -p "$out/libexec/codex-astra" "$out/bin"
      cp -R bin codex-package.json codex-path codex-resources "$out/libexec/codex-astra/"
      makeWrapper "$out/libexec/codex-astra/bin/codex" "$out/bin/codex-astra"
      runHook postInstall
    '';

    meta.mainProgram = "codex-astra";
  };

  # The stable ChatGPT package is macOS-only. The pinned unstable package includes Linux.
  desktopPkgs = import inputs.nixpkgs-unstable {
    inherit (pkgs.stdenv.hostPlatform) system;
    config.allowUnfree = true;
  };

  # The pinned Blender/ROCm packages otherwise collide through LLVM 19/22.
  # Keep the verified workaround local to Blender, never in the session env.
  # https://github.com/NixOS/nixpkgs/issues/530702
  blenderForVideo = pkgs.symlinkJoin {
    name = "blender-hip-video";
    paths = [ pkgs.pkgsRocm.blender ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/blender" \
        --prefix LD_PRELOAD : "${pkgs.rocmPackages.rocm-comgr}/lib/libamd_comgr.so.3"
    '';
    meta = pkgs.pkgsRocm.blender.meta;
  };
in
{
  home.username = "luix";
  home.homeDirectory = "/home/luix";

  imports = [
    ../common.nix
    inputs.spatial-input.homeManagerModules.default
    ../modules/spatial-input-development
    ../modules/simracing
    ../modules/prismlauncher
  ];

  programs.codex.package = lib.mkForce herdrAwareCodex;
  luix.spatialInputDevelopment.enable = true;

  # SpaceMouse daemon at login, Niri and Herdr sessions registered by themselves.
  # The bindings live in the project checkout and reload with `spatialctl config reload`.
  services.spatial-input = {
    enable = true;
    configFile = "/home/luix/projects/spatial-input/config/examples/profiles.toml";
    configOwnership = "file";
    integrations.niri.enable = true;
    integrations.herdr.socket = "/home/luix/.config/herdr/sessions/herdr-luix/herdr.sock";
  };
  luix.simracing.enable = true;
  # Godot-MCP editor addon for Lowbank. Its downloaded server needs nix-ld (hosts/features/nix-ld.nix).
  luix.godot.dotnet.enable = true;

  # Native Wayland corrupts Firefox's chrome texture cache on this GPU,
  # hiding tab titles, URL text, and bookmark labels. XWayland renders it correctly.
  home.sessionVariables.MOZ_ENABLE_WAYLAND = "0";

  home.packages = with pkgs; [
    codexAstra
    desktopPkgs.antigravity-ide
    desktopPkgs.chatgpt
    protonup-qt
    # Star Citizen production: HIP rendering and the licensed Fusion/Fairlight suite.
    blenderForVideo
    davinci-resolve-studio
  ];
}
