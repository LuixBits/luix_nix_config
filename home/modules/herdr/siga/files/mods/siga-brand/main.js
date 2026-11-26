import { View, div, image, svg } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { theme, settings, run, window, layout, shared, setShared, nextCommand } from "herdr";

const sidebarWidth = () => layout()?.children?.find(node => node.id === "sidebar")?.size?.px ?? 288;

export function sidebarTarget(width, savedWidth, platform) {
  return width < 160 ? Math.max(260, Math.min(440, Number(savedWidth) || 300)) : platform === "macos" ? 76 : 64;
}

function toggleSidebar() {
  const collapsed = sidebarWidth() < 160;
  if (!collapsed) setShared("sidebar.width", sidebarWidth());
  setShared("sidebar.collapsed", !collapsed);
  run("layout.resize", {
    id: "sidebar",
    px: sidebarTarget(sidebarWidth(), shared("sidebar.width"), window()?.platform),
  });
  run("layout.resize", { id: "brand", px: collapsed ? 118 : 88 });
  const working = layout()?.children?.find(node => node.id === "workspace-view")?.active === "work";
  run(collapsed && working ? "layout.show" : "layout.hide", { id: "agents" });
}

export default class SigaBrand extends View {
  init(_props, cx) {
    cx.spawn(async cx => {
      for (;;) {
        const command = await nextCommand();
        if (command === "toggle") toggleSidebar();
        cx.notify();
      }
    });
  }
  button(id, icon, label, action) {
    return div().id(id).size(26).flex_none().flex().items_center().justify_center().rounded(2)
      .text_color("#FFFFFF").cursor_pointer().tooltip(label)
      .hover(s => s.bg("#0070A4"))
      .on_mouse_down("left", (_event, cx) => cx.stop_propagation())
      .on_click(action).child(svg(`mods/siga-brand/${icon}.svg`).size(16));
  }

  render() {
    const t = theme();
    const dark = Boolean(settings().dark);
    const collapsed = sidebarWidth() < 160;
    if (collapsed) {
      return v_flex().size_full().bg("#0091D4").border_b(3).border_color("#A2C62B")
        .child(v_flex().flex_1().items_center().py(12).gap(10)
          .when(window()?.platform === "macos" && !window()?.fullscreen, el => el.pt(35))
          .child(image("mods/siga-brand/siga-logo-white.png").w(36).h(10.8))
          .child(this.button("siga-expand", "sidebar", "Expand sidebar", toggleSidebar)));
    }
    return v_flex().id(dark ? "siga-brand-dark" : "siga-brand-light").size_full().bg(t.chrome).border_b(1).border_color(t.border)
      .child(h_flex().h(78).w_full().flex_none().px(18).items_center().justify_between().bg("#0091D4")
        .when(window()?.platform === "macos" && !window()?.fullscreen, el => el.pt(22))
          .child(div().id(dark ? "logo-dark" : "logo-light").w(155).h(53).flex_none().flex().items_center().justify_center().rounded(2).bg(dark ? "#0091D4" : "#FFFFFF").child(image(`mods/siga-brand/${dark ? "siga-logo-white.png" : "siga-logo.png"}`).w(145).h(43.4)))
          .child(h_flex().gap(2)
            .child(this.button("siga-project-picker", "search", "Find a project or command", () => run("mod.open", { name: "picker" })))
            .child(this.button("siga-collapse", "sidebar", "Collapse sidebar", toggleSidebar))))
      .child(h_flex().h(4).flex_none()
        .child(div().flex_1().h_full().bg("#A2C62B"))
        .child(div().w(56).h_full().bg("#FACC15")))
      .child(h_flex().flex_1().px(18).gap(8).items_center()
        .child(div().size(6).rounded(1).bg(dark ? "#A2C62B" : "#44603B"))
        .child(div().text_size(14).font_semibold().text_color(t.muted).child("DEVELOPER WORKSPACE")));
  }
}
