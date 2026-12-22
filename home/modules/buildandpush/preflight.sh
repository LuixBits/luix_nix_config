# Shared local hostname and root/boot checks. Callers supply info, error, FLAKE_REF and NIX_ARGS.
read_live_hostname() {
  local command_name proc_name etc_name
  command_name="$(hostname | tr -d '[:space:]')"
  proc_name="$(tr -d '[:space:]' < /proc/sys/kernel/hostname)"

  if [[ -z "$command_name" || -z "$proc_name" || "$command_name" != "$proc_name" ]]; then
    error "Preflight failed: hostname sources disagree (hostname='$command_name', /proc='$proc_name')."
    return 1
  fi

  if [[ -r /etc/hostname ]]; then
    etc_name="$(tr -d '[:space:]' < /etc/hostname)"
    if [[ -z "$etc_name" || "$command_name" != "$etc_name" ]]; then
      error "Preflight failed: /etc/hostname disagrees (live='$command_name', /etc='$etc_name')."
      return 1
    fi
  fi

  printf '%s' "$command_name"
}

preflight_host_identity() {
  local target="$1"
  local live_host configured_host host_attr

  live_host="$(read_live_hostname)" || return 1
  if [[ "$target" != "$live_host" ]]; then
    error "Preflight failed: target '$target' is not this machine's live hostname '$live_host'."
    return 1
  fi

  host_attr="${FLAKE_REF}#nixosConfigurations.${target}.config.networking.hostName"
  if ! configured_host="$(nix eval "${NIX_ARGS[@]}" --raw "$host_attr")"; then
    error "Preflight failed: could not evaluate nixosConfigurations.$target (see Nix error above)."
    return 1
  fi
  if [[ "$configured_host" != "$live_host" ]]; then
    error "Preflight failed: target '$target' configures hostname '$configured_host', not '$live_host'."
    return 1
  fi

  info "Preflight OK: live and configured hostname both match ($live_host)."
}

check_fs_match() {
  local mountpoint="$1"
  local expected_dev="$2"
  local label="$3"

  if ! findmnt -n "$mountpoint" >/dev/null 2>&1; then
    error "Preflight failed: $mountpoint is not mounted."
    return 1
  fi

  local actual_src actual_uuid expected_uuid expected_real actual_real
  actual_src="$(findmnt -n -o SOURCE "$mountpoint")"
  actual_uuid="$(findmnt -n -o UUID "$mountpoint" 2>/dev/null || true)"

  expected_uuid=""
  if [[ "$expected_dev" == /dev/disk/by-uuid/* ]]; then
    expected_uuid="${expected_dev##*/}"
  fi

  if [[ -n "$expected_uuid" && -n "$actual_uuid" ]]; then
    if [[ "$expected_uuid" != "$actual_uuid" ]]; then
      error "Preflight failed: $label UUID mismatch for $mountpoint (expected $expected_uuid, got $actual_uuid)."
      return 1
    fi
    info "Preflight OK: $label UUID for $mountpoint matches ($actual_uuid)."
    return 0
  fi

  expected_real="$(readlink -f "$expected_dev" 2>/dev/null || true)"
  actual_real="$(readlink -f "$actual_src" 2>/dev/null || true)"
  if [[ "$expected_dev" == "$actual_src" ]] || [[ -n "$expected_real" && -n "$actual_real" && "$expected_real" == "$actual_real" ]]; then
    info "Preflight OK: $label device for $mountpoint matches ($actual_src)."
    return 0
  fi

  error "Preflight failed: $label device mismatch for $mountpoint (expected $expected_dev, got $actual_src)."
  return 1
}

preflight_fs_guard() {
  local host="$1"
  info "Preflight: validating / and /boot for host '$host'..."

  local root_attr boot_attr root_dev boot_dev
  root_attr="${FLAKE_REF}#nixosConfigurations.${host}.config.fileSystems.\"/\".device"
  boot_attr="${FLAKE_REF}#nixosConfigurations.${host}.config.fileSystems.\"/boot\".device"

  if ! root_dev="$(nix eval "${NIX_ARGS[@]}" --raw "$root_attr" 2>/dev/null)"; then
    error "Preflight failed: missing fileSystems.\"/\".device for host '$host'."
    return 1
  fi

  if ! boot_dev="$(nix eval "${NIX_ARGS[@]}" --raw "$boot_attr" 2>/dev/null)"; then
    error "Preflight failed: missing fileSystems.\"/boot\".device for host '$host'."
    return 1
  fi

  check_fs_match "/" "$root_dev" "root"
  check_fs_match "/boot" "$boot_dev" "boot"
}
