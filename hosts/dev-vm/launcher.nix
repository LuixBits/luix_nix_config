{ pkgs, vm }:
pkgs.writeShellApplication {
  name = "nixos-dev-vm";
  runtimeInputs = with pkgs; [ coreutils openssh systemd virt-viewer util-linux ];
  text = ''
    export VM_STATE_DIR="''${XDG_DATA_HOME:-$HOME/.local/share}/nixos-dev-vm"
    export NIX_DISK_IMAGE="$VM_STATE_DIR/dev-vm.qcow2"
    unit=nixos-dev-vm.service

    ssh_vm() {
      ssh -i "$VM_STATE_DIR/id_ed25519" -p 2222 \
        -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=5 \
        -o StrictHostKeyChecking=accept-new \
        -o UserKnownHostsFile="$VM_STATE_DIR/known_hosts" luiz@127.0.0.1 "$@"
    }

    start_vm() {
      if systemctl --user is-active --quiet "$unit"; then
        return
      fi
      umask 077
      mkdir -p "$VM_STATE_DIR/bootstrap"
      if [[ ! -f "$VM_STATE_DIR/id_ed25519" ]]; then
        ssh-keygen -q -t ed25519 -N "" -C nixos-dev-vm -f "$VM_STATE_DIR/id_ed25519"
      fi
      cp "$VM_STATE_DIR/id_ed25519.pub" "$VM_STATE_DIR/bootstrap/authorized_keys"
      systemd-run --user --collect --unit="$unit" \
        --description="NixOS development VM" \
        --working-directory="$VM_STATE_DIR" \
        --setenv="VM_STATE_DIR=$VM_STATE_DIR" \
        --setenv="NIX_DISK_IMAGE=$NIX_DISK_IMAGE" \
        ${vm}/bin/run-dev-vm-vm
      for _ in $(seq 1 60); do
        if ssh_vm true 2>/dev/null; then
          return
        fi
        if ! systemctl --user is-active --quiet "$unit"; then
          journalctl --user -u "$unit" -n 30 --no-pager
          return 1
        fi
        sleep 2
      done
      echo "VM started; SSH is still booting. Check: nixos-dev-vm status" >&2
      return 1
    }

    case "''${1:-view}" in
      start) start_vm ;;
      view)
        start_vm
        exec remote-viewer --title="NixOS Development VM" vnc://127.0.0.1:5908
        ;;
      ssh)
        shift
        ssh_vm "$@"
        ;;
      stop)
        if ! systemctl --user is-active --quiet "$unit"; then exit 0; fi
        ssh_vm sudo poweroff || true
        for _ in $(seq 1 45); do
          if ! systemctl --user is-active --quiet "$unit"; then exit 0; fi
          sleep 2
        done
        echo "The guest has not shut down; inspect nixos-dev-vm status." >&2
        exit 1
        ;;
      status)
        systemctl --user status "$unit" --no-pager
        ;;
      *) echo "Usage: nixos-dev-vm {view|start|stop|status|ssh [command...]}" >&2; exit 2 ;;
    esac
  '';
}
