{ config, inputs, lib, pkgs, ... }:
let
  cfg = config.programs.herdr.siga;
  # Herdr requires images and relative JS imports to resolve inside its app home.
  isAsset = path: lib.any (suffix: lib.hasSuffix suffix path) [ ".png" ".svg" ".js" ];
  agentBrowser = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.agent-browser;
  browser = pkgs.writeShellApplication {
    name = "herdr-siga-browser";
    runtimeInputs = [ pkgs.python3 ];
    text = ''
      export SIGA_BROWSER_AGENT=${agentBrowser}/bin/agent-browser
      export SIGA_BROWSER_CHROMIUM=${pkgs.chromium}/bin/chromium
      exec python3 ${./browser-sessions.py} "$@"
    '';
  };
  linkedFiles = lib.cleanSourceWith {
    src = ./files;
    filter = path: type: type == "directory" || !(isAsset path);
  };
  setup = pkgs.writeShellApplication {
    name = "herdr-siga-setup";
    runtimeInputs = [ pkgs.python3 ];
    text = ''
      exec python3 ${./setup-workspaces.py} "$@"
    '';
  };
in
{
  options.programs.herdr.siga = {
    enable = lib.mkEnableOption "the SIGA Herdr desktop layout and paired themes";
    workspaces = lib.mkOption {
      description = "SIGA desktop spaces and their program tabs. Existing terminals are preserved.";
      type = lib.types.listOf (lib.types.submodule {
        options = {
          name = lib.mkOption { type = lib.types.str; };
          category = lib.mkOption { type = lib.types.enum [ "work" "system" "knowledge" ]; };
          folder = lib.mkOption { type = lib.types.str; };
          tabs = lib.mkOption { type = lib.types.listOf (lib.types.enum [ "nvim" "codex" "claude" "cli" ]); };
        };
      });
      default = [
        { name = "Webshop"; category = "work"; folder = "~/siga/webshop"; tabs = [ "nvim" "codex" "claude" "cli" ]; }
        { name = "Roiguard"; category = "work"; folder = "~/siga/roiguard"; tabs = [ "nvim" "codex" "claude" "cli" ]; }
        { name = "Checkout"; category = "work"; folder = "~/siga/webshop/src/html/vue-apps/checkout"; tabs = [ "nvim" "codex" "claude" "cli" ]; }
        { name = "Nix Config"; category = "system"; folder = "~/luix_nix_config"; tabs = [ "nvim" "codex" "cli" ]; }
        { name = "Notes"; category = "knowledge"; folder = "~/notes"; tabs = [ "nvim" "codex" ]; }
      ];
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ setup browser agentBrowser pkgs.python3 ];
    # Settings, session state and Herdr's own files stay writable.
    xdg.configFile."herdr-app" = {
      source = linkedFiles;
      recursive = true;
      force = true; # Replace our live-edited prototype files on the next rebuild.
    };
    xdg.configFile."herdr-app/siga-workspaces.json" = {
      text = builtins.toJSON cfg.workspaces;
      force = true;
    };
    xdg.configFile."herdr-app/siga-setup.py" = {
      source = ./setup-workspaces.py;
      force = true;
    };
    # Materialize our image and JS files after HM has removed old symlinks.
    home.activation.sigaHerdrAssets = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      run ${pkgs.python3}/bin/python3 ${./materialize-assets.py} \
        ${./files} ${lib.escapeShellArg "${config.xdg.configHome}/herdr-app"}
    '';
  };
}
