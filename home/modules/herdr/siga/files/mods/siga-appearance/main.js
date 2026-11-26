import { View, div, svg } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { appHome, readTextFile, writeTextFile, theme, settings, run, notify, layout } from "herdr";

// Keep this mod in one JS file: Home Manager symlinks individual files into
// the Nix store, and Herdr rejects relative imports whose real paths escape
// the mod directory. Named exports let the settings tests use this exact code.
export function withAppearance(raw, mode) {
  if (!["light", "dark", "system"].includes(mode)) {
    throw new Error("Choose Light, Dark, or System.");
  }
  const settings = raw === null ? {} : JSON.parse(raw);
  if (settings === null || Array.isArray(settings) || typeof settings !== "object") {
    throw new Error("Herdr settings must be a JSON object.");
  }
  if (mode === "system") delete settings.appearance;
  else settings.appearance = mode;
  return JSON.stringify(settings, null, 2) + "\n";
}

// Compare-and-swap keeps a concurrent Settings-window edit from being lost.
export async function saveAppearance(path, mode, read, write) {
  for (let attempt = 0; attempt < 3; attempt++) {
    const before = await read(path);
    const after = withAppearance(before, mode);
    try {
      await write(path, after, before);
      return;
    } catch (error) {
      if (attempt === 2 || await read(path) === before) throw error;
    }
  }
}

export default class SigaAppearance extends View {
  init(_props, cx) {
    this.saving = false;
    this.mode = null;
    this.refresh(cx);
  }

  refresh(cx) {
    cx.spawn(async (cx) => {
      try {
        const raw = await readTextFile(`${appHome()}/settings.json`);
        this.mode = raw === null ? "system" : JSON.parse(raw).appearance ?? "system";
        cx.notify();
      } catch {
        // A broken settings file must remain untouched; selection reports why.
        this.mode = null;
        cx.notify();
      }
    });
  }

  select(mode, cx) {
    if (this.saving) return;
    this.saving = true;
    cx.notify();
    cx.spawn(async (cx) => {
      try {
        await saveAppearance(`${appHome()}/settings.json`, mode, readTextFile, writeTextFile);
        this.mode = mode;
      } catch (error) {
        notify({ title: "Appearance was not changed", body: String(error), level: "error" });
      } finally {
        this.saving = false;
        cx.notify();
      }
    });
  }

  render() {
    const t = theme();
    const dark = Boolean(settings().dark);
    const collapsed = (layout()?.children?.find(node => node.id === "sidebar")?.size?.px ?? 288) < 160;
    const choices = [["light", "Light", "sun"], ["dark", "Dark", "moon"], ["system", "System", "monitor"]];
    return v_flex().id("siga-appearance").size_full().px(14).py(10).gap(9)
      .when(collapsed, el => el.px(6).py(6).gap(3).items_center())
      .bg(t.chrome).border_t(1).border_color(t.border)
      .on_hover((hovered, cx) => { if (hovered && !this.saving) this.refresh(cx); })
      .when(!collapsed, el => el.child(h_flex().items_center().justify_between().text_size(14).text_color(t.muted)
        .child(div().font_semibold().child("APPEARANCE"))
        .child(div().id("siga-settings").cursor_pointer().tooltip("Open Herdr settings")
          .hover(s => s.text_color(t.accent)).on_click(() => run("app.settings", { section: "look" }))
          .child(svg("mods/siga-appearance/settings.svg").size(15)))))
      .child((collapsed ? v_flex() : h_flex()).w_full().p(3).gap(3).rounded(3).bg(t.background).border(1).border_color(t.border)
        .when(collapsed, el => el.p(0).border(0).bg(t.chrome).items_center())
        .children(choices.map(([mode, label, icon]) => {
          const selected = this.mode === mode && (mode === "system" || dark === (mode === "dark"));
          return h_flex().id(`siga-mode-${mode}`).flex_1().h(30).gap(5).items_center().justify_center()
            .rounded(2).text_size(14).cursor_pointer().font_semibold()
            .when(collapsed, el => el.flex_none().w(30).h(24))
            .bg(selected ? t.selected : t.background).text_color(selected ? t.foreground : t.muted)
            .border_b(2).border_color(selected ? t.accent : t.background)
            .hover(s => s.bg(t.hover).text_color(t.foreground))
            .tooltip(mode === "system" ? "Follow the system's light or dark appearance" : `Use SIGA ${label.toLowerCase()} colours`)
            .on_click((_event, cx) => this.select(mode, cx))
            .child(svg(`mods/siga-appearance/${icon}.svg`).size(13))
            .when(!collapsed, el => el.child(label));
        })));
  }
}
