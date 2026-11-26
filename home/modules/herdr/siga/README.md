# SIGA Herdr desktop

A SIGA workspace for developer tools and daily business apps, with light/dark
appearance, grouped projects and a compact sidebar.

![Layout illustration](files/layouts/siga.svg)

## Daily apps

The **Daily apps** view contains four browser panes: Dynamics time booking,
CX Jira, CX Confluence and the SIGA food app. **Teams** has a separate full-size
view. Each pane has back, reload, stop and expand/restore controls. All pane
labels use 14 px type, square corners and thin dividers.

These are local Chromium sessions streamed into Herdr, with mouse and keyboard
input. They are not HTML iframes or links that open your normal browser.
The integration adapts the MIT-licensed
[Deevs browser viewer](https://github.com/DeevsDeevs/deevs-herdr-kit/tree/fd9561cfd110b06b864085e9de83ff8f95320a6b/agent-browser).
Its revision, license and local modifications are recorded in
`files/mods/siga-browser/SOURCE`. Remote discovery and SSH are not included.

The Nix module supplies `agent-browser` from the existing pinned llm-agents
input, system Chromium, and the `herdr-siga-browser` launcher. No browser engine
is downloaded at runtime. The launcher uses an explicit empty engine config,
separate `siga-*` sessions, and persistent profiles under
`$XDG_STATE_HOME/herdr-siga-browsers` (normally `~/.local/state`). It does not
copy personal browser cookies or credentials. Sign in inside each pane.

After the user's rebuild, click **Start apps** or an individual pane's **Start**.
The browser panes have passed Herdr's initial render checks. End-to-end
streaming and SIGA sign-in remain to be tested after that rebuild; Teams calls,
audio, screen sharing, downloads and clipboard export are not yet verified.
The streaming viewer forwards page input; it is not a replacement browser engine.
Browser profiles retain sign-in state. Sessions remain alive when moving back
to developer work; use the pane's Stop control to end one. The engine's default
idle timeout is one hour. Paste uses the viewer's upstream limit of 2,000 characters.

Service URLs are in `files/siga-dashboard.json`. This contains launch URLs,
not API credentials. Do not put secrets there. The replaced card-dashboard
prototype's local scratchpad/timer state, if any, is left in Herdr's shared state.

## Developer workspaces

| Category | Space | Tabs |
| --- | --- | --- |
| SIGA Projects | Webshop, Roiguard, Checkout | Nvim, Codex, Claude, CLI |
| System | Nix Config | Nvim, Codex, CLI |
| Knowledge | Notes | Nvim, Codex |

Choose a project to return to its terminals. The native tab row selects tools;
the project heading no longer duplicates those buttons. **Set up workspaces**
adds missing spaces/tabs without replacing existing terminals or sending agent
tasks. `herdr-siga-setup --dry-run` previews the setup. Other developers can
customize `programs.herdr.siga.workspaces` and their service URLs.

The collapse button sets a 64 px rail (76 px on macOS), hides the agent list,
and restores the remembered expanded width. The layout minimum permits that
width. Agent lists show in expanded developer work, keeping Daily apps quiet.

## Design and installation

The palette follows Webshop's checkout SCSS and SIGA theme: primary blue,
lime `#A2C62B`, yellow attention and steel surfaces. The header uses the supplied
`SIGA_Logo_freigestellt_Web.png` and the white EPS rendered to transparent PNG
with Ghostscript (`-dEPSCrop -sDEVICE=pngalpha -r288`), at their original proportions.

Iterate on our `siga-*` files in `~/.config/herdr-app`, check the live window,
then copy working changes into `files/`. The next normal rebuild restores these
sources. Settings, browser profiles and existing sessions remain personal.
Herdr rejects external image symlinks and JS imports resolving outside a mod;
the module materializes our PNG/SVG/JS files as regular files after Home Manager
links the remaining configuration. The GUI wrapper selects Fish so Bash startup
cannot discard tool launch commands.

## Checks

```sh
node home/modules/herdr/siga/test_appearance.mjs
python3 home/modules/herdr/siga/test_siga.py
python3 home/modules/herdr/siga/test_browser.py
bash home/modules/herdr/siga/check-mods.sh
```

The tests cover collapse bounds, settings preservation, workspace setup,
materialized files, service URL validation and isolated browser launch arguments.
The mod checker does not test authenticated websites or the browser stream.
