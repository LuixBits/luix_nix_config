{ options, pkgs, ... }:
{
  # Run downloaded generic-Linux binaries in place. The Godot-MCP editor addon
  # fetches gamedev-mcp-server, a self-contained .NET single-file app. Patchelf
  # breaks such bundles, and running it through ld.so directly fails because the
  # bundle reads itself from /proc/self/exe.
  programs.nix-ld = {
    enable = true;
    libraries = options.programs.nix-ld.libraries.default ++ [ pkgs.icu ];
  };
}
