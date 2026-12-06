{ config, inputs, lib, pkgs, ... }:
let
  cfg = config.luix.godot;
  unstablePkgs = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system};
in
{
  options.luix.godot = {
    enable = lib.mkEnableOption "the Godot 4 game development environment";

    package = lib.mkOption {
      type = lib.types.package;
      default = unstablePkgs.godot_4;
      defaultText = lib.literalExpression "inputs.nixpkgs-unstable.legacyPackages.x86_64-linux.godot_4";
      description = "Godot editor package to install.";
    };

    dotnet = {
      enable = lib.mkEnableOption ''
        the Godot .NET editor (`godot-mono`) beside the standard `godot`, with a .NET SDK,
        for C# editor addons such as Godot-MCP. Standard-build checks and web exports keep using `godot`'';

      package = lib.mkOption {
        type = lib.types.package;
        default = unstablePkgs.godot_4-mono;
        defaultText = lib.literalExpression "inputs.nixpkgs-unstable.legacyPackages.x86_64-linux.godot_4-mono";
        description = "Godot .NET editor package. Keep its version equal to the standard editor's.";
      };

      sdk = lib.mkOption {
        type = lib.types.package;
        default = unstablePkgs.dotnet-sdk_8;
        defaultText = lib.literalExpression "inputs.nixpkgs-unstable.legacyPackages.x86_64-linux.dotnet-sdk_8";
        description = "`dotnet` CLI for restores and builds outside the editor. godot-cli builds before opening.";
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      home.packages = [
        cfg.package
        # Lowbank's check_editor_tour presses physical F5 in a private editor window.
        pkgs.xdotool
      ];
    }
    (lib.mkIf cfg.dotnet.enable {
      home.packages = [ cfg.dotnet.package cfg.dotnet.sdk ];
      home.sessionVariables = {
        # This network advertises IPv6, but api.nuget.org never answers over it.
        # .NET then hangs on NuGet restore instead of falling back to IPv4.
        DOTNET_SYSTEM_NET_DISABLEIPV6 = "1";
        DOTNET_CLI_TELEMETRY_OPTOUT = "1";
        # godot-cli would otherwise find the standard `godot` first on PATH,
        # and that build cannot load C# addons.
        GODOT_BIN = lib.getExe' cfg.dotnet.package "godot-mono";
      };
    })
  ]);
}
