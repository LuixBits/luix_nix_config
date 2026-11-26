import { View, div } from "gpui-kit";
import { h_flex } from "gpui-base";
import { theme, run, layout, exec, shared, setShared } from "herdr";

export default class SigaToday extends View {
  init(_props, cx) {
    this.check(cx);
    cx.timer.every(10000, cx => { if (!shared("siga.browser.available")) this.check(cx); });
  }
  check(cx) {
    cx.spawn(async cx => {
      const r = await exec("sh", ["-c", "command -v herdr-siga-browser >/dev/null"]);
      setShared("siga.browser.available", r.code === 0);
      cx.notify();
    });
  }
  button(id, label, action, active = false) {
    const t = theme();
    return div().id(id).h(32).px(14).flex().items_center().text_size(14)
      .text_color(active ? t.accent : t.foreground).border_b(active ? 2 : 0).border_color(t.accent)
      .cursor_pointer().hover(s => s.bg(t.hover)).on_click(action).child(label);
  }
  show(child) {
    run("layout.select", { stack: "workspace-view", child });
    const expanded = (layout()?.children?.find(node => node.id === "sidebar")?.size?.px ?? 300) >= 160;
    run(child === "work" && expanded ? "layout.show" : "layout.hide", { id: "agents" });
  }
  render() {
    const t = theme();
    const teams = layout()?.children?.find(node => node.id === "workspace-view")?.active === "teams";
    return h_flex().size_full().px(12).gap(6).items_center().bg(t.chrome).border_b(2).border_color("#0091D4")
      .child(this.button("daily-grid", "Daily apps", () => this.show("today"), !teams))
      .child(this.button("daily-teams", "Teams", () => this.show("teams"), teams))
      .child(div().flex_1())
      .when(shared("siga.browser.available") === false, el => el.child(div().text_size(14).text_color(t.muted).child("Browser support pending rebuild")))
      .when(shared("siga.browser.available") !== false, el => el.child(this.button("daily-start", "Start apps", () => run("siga-browser.start"))))
      .child(this.button("daily-work", "Workspace", () => this.show("work")));
  }
}
