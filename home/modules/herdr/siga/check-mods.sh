#!/usr/bin/env bash
set -euo pipefail

asset_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/files" && pwd -P)"
check_home="$(mktemp -d "${TMPDIR:-/tmp}/siga-herdr-check.XXXXXXXX")"
trap 'rm -rf -- "$check_home"' EXIT

# Match Home Manager's recursive installation: real directories, symlinked
# files. A copied tree hides Herdr's rejection of imports outside a mod root.
cp --recursive --symbolic-link -- "$asset_root/." "$check_home/"
python3 "$asset_root/../materialize-assets.py" "$asset_root" "$check_home"
for mod in siga-brand siga-appearance siga-workbench siga-today siga-browser; do
  HERDR_APP_HOME="$check_home" herdr-app check "$check_home/mods/$mod"
done

# The ordinary checker has no spaces. Exercise populated rows and each role
# in both appearances too, using only fixtures in this disposable app home.
python3 - "$asset_root" "$check_home" <<'PY'
import json
from pathlib import Path
import sys
source, target = map(Path, sys.argv[1:])
code = (source / 'mods/siga-workbench/main.js').read_text()
for name in ['spaces', 'agents', 'props', 'settings', 'layout']:
    code = code.replace(f' {name},', f' {name} as live_{name},', 1)
fixtures = [
    {'id': 'test-shop', 'name': 'Webshop', 'folder': '/home/test/siga/webshop', 'machine': None, 'active': True,
     'branch': 'feature/checkout', 'status': 'working', 'tabs': [{'id': 'test-tab', 'name': 'Nvim', 'active': True}]},
    {'id': 'test-nix', 'name': 'Nix Config', 'folder': '/home/test/luix_nix_config', 'machine': None, 'status': 'blocked', 'tabs': []},
    {'id': 'test-notes', 'name': 'Notes', 'folder': '/home/test/notes', 'machine': None, 'status': 'done', 'tabs': []},
    {'id': 'test-other', 'name': 'Scratch', 'folder': '/tmp', 'machine': None, 'tabs': []},
    {'id': 'server/test', 'name': 'Remote', 'folder': '/srv/app', 'machine': 'server', 'tabs': []},
]
for dark in [False, True]:
    for role in ['spaces', 'project', 'status', 'rail']:
        folder = target / 'mods' / f'check-{role}-{"dark" if dark else "light"}'
        folder.mkdir()
        prefix = f'''const spaces = () => {json.dumps(fixtures)};
const agents = () => [{{status: "working", address: "test-t1"}}, {{status: "blocked", address: "test-t2"}}];
const props = () => ({{role: {json.dumps(role)}}});
const settings = () => ({{...live_settings(), dark: {json.dumps(dark)}}});
const layout = () => ({{children: [{{id: "sidebar", size: {{px: {44 if role == 'rail' else 300}}}}}]}});
'''
        (folder / 'main.js').write_text(code + '\n' + prefix)
PY
for mod in "$check_home"/mods/check-*; do
  HERDR_APP_HOME="$check_home" herdr-app check "$mod"
done
