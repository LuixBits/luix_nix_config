import { View, div, svg } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { theme, settings, spaces, agents, props, layout, run, home, appHome, readTextFile, exec, notify, shared, setShared } from "herdr";

export const DEFAULT_WORKSPACES = [
  { name: "Webshop", category: "work", folder: "~/siga/webshop", tabs: ["nvim", "codex", "claude", "cli"] },
  { name: "Roiguard", category: "work", folder: "~/siga/roiguard", tabs: ["nvim", "codex", "claude", "cli"] },
  { name: "Checkout", category: "work", folder: "~/siga/webshop/src/html/vue-apps/checkout", tabs: ["nvim", "codex", "claude", "cli"] },
  { name: "Nix Config", category: "system", folder: "~/luix_nix_config", tabs: ["nvim", "codex", "cli"] },
  { name: "Notes", category: "knowledge", folder: "~/notes", tabs: ["nvim", "codex"] },
];

const CATEGORIES = [
  { id: "work", name: "SIGA PROJECTS", icon: "folder", dark: "#A2C62B", light: "#44603B" },
  { id: "system", name: "SYSTEM", icon: "tools", dark: "#61BBE4", light: "#006694" },
  { id: "knowledge", name: "KNOWLEDGE", icon: "book", dark: "#FACC15", light: "#854D0E" },
  { id: "remote", name: "REMOTE", icon: "server", dark: "#61BBE4", light: "#006694" },
  { id: "other", name: "OTHER SPACES", icon: "folder", dark: "#B7C9D3", light: "#4C6172" },
];
const expand = (folder, userHome) => folder.startsWith("~/") ? `${userHome}/${folder.slice(2)}` : folder;
const icon = name => svg(`mods/siga-workbench/${name}.svg`).size(14);

export function workspaceSpec(space, specs, userHome) {
  if (!space || space.machine) return null;
  const named = specs.find(spec => spec.name.toLowerCase() === space.name.toLowerCase());
  if (named) return named;
  return [...specs].sort((a, b) => b.folder.length - a.folder.length).find(spec => {
    const folder = expand(spec.folder, userHome);
    return space.folder === folder || space.folder?.startsWith(`${folder}/`);
  }) ?? null;
}

export function categorize(list, specs, userHome) {
  const grouped = Object.fromEntries(CATEGORIES.map(category => [category.id, []]));
  for (const space of list) {
    const category = space.machine ? "remote" : workspaceSpec(space, specs, userHome)?.category ?? "other";
    (grouped[category] ?? grouped.other).push(space);
  }
  return grouped;
}

export default class SigaWorkbench extends View {
  init(_props, cx) {
    this.specs = DEFAULT_WORKSPACES;
    this.preparing = false;
    cx.spawn(async cx => {
      try {
        const raw = await readTextFile(`${appHome()}/siga-workspaces.json`);
        if (raw !== null) {
          const specs = JSON.parse(raw);
          if (!Array.isArray(specs) || specs.some(s => typeof s.name !== "string" || typeof s.folder !== "string" || !Array.isArray(s.tabs))) {
            throw new Error("Invalid SIGA workspace configuration");
          }
          this.specs = specs;
          cx.notify();
        }
      } catch (error) {
        notify({ title: "SIGA workspace configuration", body: String(error), level: "error" });
      }
    });
  }

  prepare(cx) {
    if (this.preparing) return;
    this.preparing = true;
    cx.notify();
    cx.spawn(async cx => {
      try {
        const result = await exec("python3", [`${appHome()}/siga-setup.py`], { timeout: 120000 });
        if (result.code !== 0) throw new Error(result.stderr || result.stdout);
        notify({ title: "SIGA workspaces are ready", body: "Missing program tabs added; existing terminals kept.", level: "success" });
      } catch (error) {
        notify({ title: "Workspace setup failed", body: String(error), level: "error" });
      } finally {
        this.preparing = false;
        cx.notify();
      }
    });
  }

  spaceRow(space, color, collapsed) {
    const t = theme();
    const attention = space.status === "blocked" || space.status === "done";
    return h_flex().id(`siga-space-${space.id}`).min_h(collapsed ? 34 : 49).px(collapsed ? 4 : 10).gap(9)
      .items_center().rounded(3).cursor_pointer().border_l(space.active ? 3 : 0).border_color(color)
      .bg(space.active ? t.selected : t.chrome).hover(el => el.bg(t.hover))
      .tooltip(`${space.name}${space.machine ? ` · ${space.machine}` : ""}\n${space.folder}`)
      .on_click(() => { run("layout.select", { stack: "workspace-view", child: "work" }); run("space.select", { id: space.id }); if (!collapsed) run("layout.show", { id: "agents" }); })
      .on_mouse_down("right", (_event, cx) => { cx.stop_propagation(); run("space.rename", { id: space.id }); })
      .child(div().size(24).flex_none().flex().items_center().justify_center().rounded(3)
        .bg(color).text_color(settings().dark ? "#0E1316" : "#FFFFFF").text_size(14).font_semibold().child(space.name.slice(0, 1).toUpperCase()))
      .when(!collapsed, el => el.child(v_flex().flex_1().min_w(0).gap(2)
        .child(div().text_color(t.foreground).text_size(14).font_semibold().truncate().child(space.name))
        .child(div().text_color(t.muted).text_size(14).truncate()
          .child(space.branch || (space.machine ? space.machine : `${space.tabs.length} ${space.tabs.length === 1 ? "tab" : "tabs"}`)))))
      .when(!collapsed && attention, el => el.child(div().size(7).rounded_full().bg(t[space.status])));
  }

  renderSpaces() {
    const t = theme();
    const dark = Boolean(settings().dark);
    const collapsed = (layout()?.children?.find(node => node.id === "sidebar")?.size?.px ?? 300) < 160;
    const grouped = categorize(spaces(), this.specs, home());
    const saved = shared("siga.categories.folded");
    const folded = new Set(Array.isArray(saved) ? saved : []);
    const today = layout()?.children?.find(node => node.id === "workspace-view")?.active === "today";
    return v_flex().size_full().min_h(0).bg(t.chrome)
      .child(div().px(collapsed ? 8 : 14).pt(10).pb(6).child(h_flex().id("siga-today-nav").h(38).px(collapsed ? 8 : 12).gap(10)
        .items_center().rounded(6).bg(today ? t.selected : t.surface).text_color(today ? t.accent : t.foreground)
        .cursor_pointer().hover(s => s.bg(t.hover)).tooltip("Daily apps")
        .on_click(() => { run("layout.select", { stack: "workspace-view", child: "today" }); run("layout.hide", { id: "agents" }); })
        .child(svg("mods/siga-today/home.svg").size(18))
        .when(!collapsed, el => el.child(div().font_semibold().text_size(14).child("Daily apps")))))
      .when(!collapsed, el => el.child(h_flex().h(38).flex_none().px(16).items_center().justify_between()
        .child(div().font_semibold().text_size(14).text_color(t.muted).child("WORKSPACES"))
        .child(div().id("siga-new-space").size(26).flex().items_center().justify_center().text_color(t.muted)
          .cursor_pointer().tooltip("New space").hover(s => s.text_color(t.accent)).on_click(() => run("space.new"))
          .child(icon("plus")))))
      .child(v_flex().id("siga-category-list").flex_1().min_h(0).px(collapsed ? 3 : 10).pb(8).gap(5).overflow_y_scrollbar()
        .children(CATEGORIES.filter(c => grouped[c.id].length || ["work", "system", "knowledge"].includes(c.id)).map(category => {
          const color = dark ? category.dark : category.light;
          const members = grouped[category.id];
          const closed = folded.has(category.id) && !collapsed;
          const attention = members.filter(s => s.status === "blocked").length;
          return v_flex().gap(3)
            .when(!collapsed, el => el.child(h_flex().id(`siga-category-${category.id}`).h(32).px(5).gap(7).items_center()
              .text_size(14).font_semibold().text_color(color).cursor_pointer()
              .tooltip(`${closed ? "Expand" : "Collapse"} ${category.name.toLowerCase()}`)
              .on_click(() => { if (folded.has(category.id)) folded.delete(category.id); else folded.add(category.id); setShared("siga.categories.folded", [...folded]); })
              .child(icon(category.icon)).child(category.name).child(div().flex_1())
              .when(attention > 0, row => row.child(div().text_color(t.blocked).child(`${attention}!`)))
              .child(div().text_color(t.dim).child(String(members.length)))
              .child(icon(closed ? "chevron-right" : "chevron-down"))))
            .when(!closed, el => el.children(members.map(space => this.spaceRow(space, color, collapsed))))
            .when(!closed && !collapsed && members.length === 0, el => el.child(div().px(12).py(5).text_size(14).text_color(t.dim).child("No spaces yet")));
        })))
      .when(!collapsed, el => el.child(div().px(14).py(9).border_t(1).border_color(t.border)
        .child(h_flex().id("siga-setup").h(32).gap(8).px(10).items_center().justify_center().rounded(2)
          .bg(dark ? "#A2C62B" : "#0070A4").text_color(dark ? "#0E1316" : "#FFFFFF").text_size(14).font_semibold()
          .cursor_pointer().tooltip("Create missing Nvim, Codex, Claude and CLI tabs in the configured project folders")
          .on_click((_event, cx) => this.prepare(cx)).child(icon("plus"))
          .child(this.preparing ? "Preparing workspaces…" : "Set up workspaces"))));
  }

  renderProject() {
    const t = theme();
    const space = spaces().find(s => s.active);
    return h_flex().size_full().px(18).gap(12).items_center().bg(t.chrome).border_b(1).border_color(t.border)
      .child(div().w(4).h(30).rounded(1).bg(t.accent))
      .child(v_flex().flex_1().min_w(0).gap(3)
        .child(div().text_size(16).font_semibold().text_color(t.foreground).truncate().child(space?.name || "Your SIGA workspace"))
        .child(div().text_size(14).text_color(t.muted).truncate().child(space?.branch ? `Branch · ${space.branch}` : space?.folder || "Projects, agents and terminals")))
      .child(h_flex().id("siga-project-today").h(32).px(12).gap(7).items_center().rounded(5)
        .bg(t.surface).text_color(t.muted).text_size(14).cursor_pointer().hover(s => s.bg(t.hover).text_color(t.foreground))
        .on_click(() => { run("layout.select", { stack: "workspace-view", child: "today" }); run("layout.hide", { id: "agents" }); })
        .child(svg("mods/siga-today/home.svg").size(14)).child("Daily apps"));
  }

  renderStatus() {
    const t = theme();
    const list = agents();
    const space = spaces().find(s => s.active);
    return h_flex().size_full().px(16).gap(18).items_center().bg(t.chrome).border_t(2).border_color(t.accent).text_size(14)
      .child(div().font_semibold().text_color(t.foreground).child("SIGA"))
      .child(div().text_color(t.muted).child(space?.machine || "Local workspace"))
      .children([["working", "working"], ["blocked", "need you"], ["done", "done"]].map(([status, label]) => {
        const count = list.filter(agent => agent.status === status).length;
        return h_flex().id(`siga-status-${status}`).gap(6).items_center().text_color(t[status]).cursor_pointer()
          .tooltip(`Focus the next ${label} agent`)
          .on_click(() => { const agent = list.find(a => a.status === status); if (agent) run("agent.focus", { terminal: agent.address }); })
          .child(div().size(6).rounded_full().bg(t[status])).child(`${count} ${label}`);
      }))
      .child(div().flex_1())
      .child(div().id("siga-command-palette").text_color(t.muted).cursor_pointer().on_click(() => run("app.palette")).child("Commands"));
  }

  render() {
    if (props()?.role === "project") return this.renderProject();
    if (props()?.role === "status") return this.renderStatus();
    return this.renderSpaces();
  }
}
