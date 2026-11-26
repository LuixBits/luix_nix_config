# NixOS development VM

A persistent QEMU/KVM guest named `dev-vm`, with Xfce, Firefox, Git,
Neovim, VS Code, Codex CLI, and Claude Code. It has 4 vCPUs, 8 GiB RAM,
and a sparse 40 GiB disk. The desktop logs in as `luiz`; `sudo` needs no
password. SSH accepts only the VM's dedicated key. Screen locking is disabled
because the guest account has no login password.

From this repository:

```sh
nix run .#dev-vm -- view        # Start if needed and open the desktop
nix run .#dev-vm -- start       # Start without a viewer
nix run .#dev-vm -- ssh         # Open a guest shell
nix run .#dev-vm -- status      # Show the user service
nix run .#dev-vm -- stop        # Shut down the guest cleanly
```

The locally installed **NixOS Development VM** application opens the desktop.
Closing its viewer leaves the guest running. The VM runs as the transient user
service `nixos-dev-vm.service` and is not started automatically at host boot.

Runtime files live under `${XDG_DATA_HOME:-$HOME/.local/share}/nixos-dev-vm`:

- `dev-vm.qcow2`: persistent guest files, projects, and application settings.
- `id_ed25519`: dedicated host-to-guest SSH private key; never commit it.
- `bootstrap/authorized_keys`: only the public key is shared with the guest.
- `known_hosts`: isolated SSH host verification records.
- `package`: a Nix GC root retaining the installed VM and launcher.

SSH listens on host `127.0.0.1:2222`, and the desktop uses VNC on
`127.0.0.1:5908`. Networking uses QEMU user-mode NAT. The guest shares the
host's Nix store as its base, with guest changes in a persistent overlay on
the virtual disk; this is not a standalone portable disk image. The host home
directory and AI credentials are not mounted into the guest.

Open a terminal inside the VM and run `codex login` and `claude auth login`
to sign in using Firefox. Git's initial identity matches the host's configured
name and email; Git hosting credentials and SSH keys must be configured inside
the guest as needed. Packages follow this repository's locked Nix inputs.

After changing the guest configuration, stop the VM, build the launcher with
the persistent GC root, then open it again:

```sh
nix run .#dev-vm -- stop
nix build .#dev-vm --out-link "$HOME/.local/share/nixos-dev-vm/package"
"$HOME/.local/share/nixos-dev-vm/package/bin/nixos-dev-vm" view
```

This builds and boots the guest without rebuilding or activating the host.
