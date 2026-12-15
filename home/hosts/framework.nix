{ config, inputs, lib, ... }:
{
  home.username = "luiz";
  home.homeDirectory = "/home/luiz";

  imports = [
    ../common.nix
    inputs.spatial-input.homeManagerModules.default
    ../modules/japanese-input
    ../modules/virt-manager
    ../modules/work
  ];

  programs.codex.context = lib.mkBefore ''
    # Working instructions

    - Stop development work if Full access is active, computer control is exposed,
      or the workstation's approved safeguards cannot be verified. Use the
      approved review mode and a restricted sandbox for development work.
    - Follow project conventions, keep changes focused, and preserve other people's work. You may edit files and run existing build, lint, and test commands.
    - Before adding or upgrading dependencies, installing packages or tools, or downloading code to run, explain why and wait for approval. This includes manifest and lockfile changes.

    ## Git

    - Treat `main`, `master`, `prod`, `production` (case-insensitive), and any branch the project designates for production or protects as protected. Never change, push to, merge into, or delete a protected branch, locally or remotely.
    - Check the current branch before editing or changing Git state. If HEAD is detached, the branch is protected, or you cannot identify the project branch, stop and ask which branch to use. Create or switch branches only when instructed.
    - You may inspect and fetch, and stage and commit task changes on the current project branch.
    - Before pushing, name the remote and destination branch and wait for explicit approval. Push only the current project branch to its same-named remote branch. A force-push needs specific approval. Protected destinations are always off limits.
    - Before reset, clean, or stash, explain the command and its effect and wait for approval. Never merge, cherry-pick, rebase, revert, create merge commits, or merge pull requests.
    - Apply these rules across commands, scripts, and APIs. Never bypass them or change file access rules.
  '';

  programs.graphify.projectRoots = [
    "${config.home.homeDirectory}/siga/webshop"
    "${config.home.homeDirectory}/luix_nix_config"
  ];

  services.spatial-input = {
    enable = true;
    # Ship the profiles and their relative icons with the pinned remote source.
    configFile = "${inputs.spatial-input}/config/examples/profiles.toml";
    configOwnership = "declarative";
    integrations.niri.enable = true;
    integrations.herdr.socket = "${config.xdg.configHome}/herdr/sessions/herdr-luix/herdr.sock";
  };
}
