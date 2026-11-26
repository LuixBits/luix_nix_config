// Browser input and streaming adapted from DeevsDeevs/deevs-herdr-kit, MIT.
// See SOURCE and LICENSE. These panes only attach to our local SIGA sessions.
import { View, div, svg } from "gpui-kit";
import { v_flex, h_flex, InputState } from "gpui-base";
import { exec, run, theme, props, appHome, readTextFile, shared, setShared, nextCommand } from "herdr";
import { DISCOVER, parseDiscovery, sessionKey, slug, host, ago, normalizeUrl, toPage, cdpModifiers, keyMessages, textMessages } from "./lib.js";
import { Feed } from "./stream.js";
import { sweep } from "./frames.js";
const SETTINGS = { scanEveryMs: 4000, viewerFps: 8 };
const KEEP_MS = 120000;
const NO_PAINT_MS = 6000;
const newId = () => Math.random().toString(36).slice(2, 8);
const reason = e => String(e?.message ?? e ?? "failed").replace(/^Error: /, "");
const livePictures = async () => true;
const SERVICES = { timebooking: "Time booking", jira: "Jira", confluence: "Confluence", food: "Food", teams: "Teams" };
async function discover() {
  const r = await exec("sh", ["-c", DISCOVER]);
  if (r.code !== 0) throw new Error("Could not check local browsers.");
  return parseDiscovery(r.stdout);
}
function connector(_machine, port) {
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error("Invalid local stream port");
  return { open: async () => ({ http: `http://127.0.0.1:${port}`, port }), close() {} };
}
function statusOf(t, feed, session) {
  if (!session.port) return { color: t.muted, text: "Browser stream is unavailable." };
  if (!feed) return { color: t.muted, text: "Connecting…" };
  if (feed.phase === "live") return { color: t.accent, text: "Waiting for the page…" };
  return { color: t.muted, text: feed.error ?? "Connecting…" };
}
export function expandPane(key) {
  const expanded = shared("siga.browser.expanded") === key ? null : key;
  setShared("siga.browser.expanded", expanded);
  const rows = [["timebooking", "jira"], ["confluence", "food"]];
  rows.forEach((keys, index) => {
    run(expanded && !keys.includes(expanded) ? "layout.hide" : "layout.show", { id: `web-row-${index + 1}` });
    keys.forEach(name => run(expanded && expanded !== name ? "layout.hide" : "layout.show", { id: `web-${name}` }));
  });
}
class Viewer {
  init(cx, p) {
    this.machine = null;
    this.key = p.key;
    this.title = p.title;
    this.starting = false;
    this.screenSize = null;
    this.viewport = null;
    this.session = p.session;
    this.dir = p.dir ?? null;
    this.copy = newId();
    this.live = null;
    this.lastRender = Date.now();
    this.feed = null;
    this.found = null;
    this.os = null;
    this.ended = false;
    this.control = true;
    this.note = null;
    this.confirmEnd = false;
    this.showLog = false;
    this.pressed = null;
    this.lastPoint = null;
    this.lastMove = 0;
    this.h = cx.focus_handle();
    this.url = InputState.new({ placeholder: "Go to…" });
    this.shownUrl = "";
    this.url.on("submit", (_e, cx) => {
      // What was typed is now the address being followed: the real one replaces it when it arrives.
      this.shownUrl = this.url.value();
      this.navigate(this.url.value(), cx);
    });
    this.scan(cx);
    cx.timer.every(SETTINGS.scanEveryMs, (cx) => this.scan(cx));
  }

  // Like the overview, it streams only while drawn: a session tab in the
  // background costs nothing.
  scan(cx) {
    if (this.scanning) return;
    this.scanning = true;
    const started = Date.now();
    cx.spawn(async (cx) => {
      try {
        if (this.live === null) this.live = await livePictures();
        if (started - this.lastRender > SETTINGS.scanEveryMs * 2.5) {
          this.feed?.stop();
          this.feed = null;
          this.viewport = null;
          this.found = null;
          return;
        }
        const d = await discover(this.machine);
        this.os = d.os;
        const s = d.sessions.find((x) => x.session === this.session && (!this.dir || x.dir === this.dir)) ?? null;
        this.ended = !s;
        this.lookupError = null;
        const same = s && this.found && s.pid === this.found.pid && s.port === this.found.port;
        if (!same) {
          this.feed?.stop();
          this.feed = null;
          this.viewport = null;
          this.found = null;
          // Another daemon under this name is another browser: start by only watching it, unasked.
          this.control = true;
          this.confirmEnd = false;
          if (s?.port) {
            const m = { name: null };
            if (!m) throw new Error(`${this.machine} is not one of Herdr's machines`);
            this.feed = new Feed(`${this.copy}-${slug(sessionKey(this.machine, s))}`, connector(m, s.port), SETTINGS.viewerFps, this.live).start(cx);
          }
          // Only now: a failed machine lookup above leaves it unset, so the next scan tries again.
          this.found = s;
        }
        if (this.feed) { await this.feed.frames.keepAlive(cx, KEEP_MS); this.resize(cx); }
      } catch (e) {
        this.lookupError = reason(e);
      } finally {
        this.scanning = false;
        cx.notify();
      }
    });
  }

  close() {
    this.feed?.stop();
    this.feed = null;
  }

  say(text, cx, error = true) {
    this.note = { text, at: Date.now(), error };
    cx.notify();
    cx.timer.after(4000, (cx) => {
      if (this.note && Date.now() - this.note.at >= 3900) this.note = null;
      cx.notify();
    });
  }

  act(body, cx) {
    const feed = this.feed;
    if (!feed) return;
    cx.spawn(async (cx) => {
      try { await feed.command(body); } catch (e) { this.say(`${body.action}: ${reason(e)}`, cx); }
    });
  }

  navigate(text, cx) {
    const url = normalizeUrl(text);
    if (url) this.act({ action: "navigate", url }, cx);
  }

  poke(cx) {
    this.feed?.settle(cx);
  }

  mouse(e, eventType, button) {
    const page = this.feed?.page;
    if (!this.control || !page) return;
    // A release, or a drag, outside the page still has to reach it.
    const clamp = eventType === "mouseReleased" || (eventType === "mouseMoved" && this.pressed);
    const at = toPage(e.local_position, e.bounds, page.width, page.height, clamp);
    if (!at) return;
    this.lastPoint = at;
    const msg = { type: "input_mouse", eventType, x: at.x, y: at.y, button, modifiers: cdpModifiers(e.modifiers, this.os) };
    if (eventType !== "mouseMoved") msg.clickCount = Math.max(1, e.click_count ?? 1);
    this.feed.send(msg, eventType === "mouseMoved");
  }

  screen(t) {
    const feed = this.feed;
    const st = this.found ? statusOf(t, feed, this.found) : null;
    const message = this.lookupError
      ? this.lookupError
      : this.ended
        ? this.starting ? "Starting browser…" : "Start this app to sign in here."
        : !feed || feed.frames.empty
          ? st?.text ?? "looking…"
          : null;
    return div()
      .id("ab-screen")
      .relative()
      .flex_1()
      .min_h(0)
      .bg(t.canvas)
      .on_size_change((size, cx) => { this.screenSize = size; this.resize(cx); })
      .track_focus(this.h)
      .when(this.control, (el) => el.cursor_pointer())
      .children(feed ? feed.frames.view() : [])
      .when(Boolean(message), (el) =>
        el.child(h_flex().absolute().inset_0().items_center().justify_center().px(20).text_size(14).text_color(t.dim).child(message)))
      .when(this.control, (el) => el.child(div().absolute().inset_0().border(1).border_color(t.border)))
      .on_mouse_down("left", (e, cx) => {
        cx.stop_propagation();
        this.h.focus();
        this.pressed = "left";
        this.mouse(e, "mousePressed", "left");
      })
      .on_mouse_up("left", (e, cx) => {
        this.pressed = null;
        this.mouse(e, "mouseReleased", "left");
        this.poke(cx);
      })
      .on_mouse_down("right", (e, cx) => {
        cx.stop_propagation();
        this.mouse(e, "mousePressed", "right");
      })
      .on_mouse_up("right", (e, cx) => {
        this.mouse(e, "mouseReleased", "right");
        this.poke(cx);
      })
      // No release arrives once the pointer has left: end the drag where it left.
      .on_hover((inside) => {
        if (inside || !this.pressed || !this.lastPoint || !this.control) return;
        this.feed?.send({ type: "input_mouse", eventType: "mouseReleased", ...this.lastPoint, button: this.pressed, clickCount: 1 });
        this.pressed = null;
      })
      .on_mouse_move((e) => {
        const now = Date.now();
        if (now - this.lastMove < 33) return;
        this.lastMove = now;
        this.mouse(e, "mouseMoved", this.pressed ?? "none");
      })
      .on_scroll_wheel((e, cx) => {
        const page = this.feed?.page;
        if (!this.control || !page) return;
        const at = toPage(e.local_position, e.bounds, page.width, page.height);
        if (!at) return;
        cx.stop_propagation();
        // GPUI's wheel delta is positive scrolling up; the page's is positive scrolling down.
        this.feed.send({ type: "input_mouse", eventType: "mouseWheel", x: at.x, y: at.y, deltaX: -e.delta.x, deltaY: -e.delta.y, modifiers: cdpModifiers(e.modifiers, this.os) });
        this.poke(cx);
      })
      .on_key_down((e, cx) => {
        if (!this.control || !this.feed) return;
        cx.stop_propagation();
        if (e.keystroke === "cmd-v" || e.keystroke === "ctrl-v") {
          for (const m of textMessages(cx.read_from_clipboard())) this.feed.send(m);
        } else {
          for (const m of keyMessages(e, this.os)) this.feed.send(m);
        }
        this.poke(cx);
      });
  }

  resize(cx) {
    if (!this.screenSize || this.feed?.phase !== "live" || this.resizing) return;
    const width = Math.max(320, Math.min(3840, Math.round(this.screenSize.width)));
    const height = Math.max(240, Math.min(2160, Math.round(this.screenSize.height)));
    const next = `${width}x${height}`;
    if (next === this.viewport) return;
    this.resizing = true;
    cx.spawn(async cx => {
      try { await this.feed.command({ action: "viewport", width, height }); this.viewport = next; }
      catch (error) { this.say(reason(error), cx); }
      finally { this.resizing = false; cx.notify(); }
    });
  }

  start(cx) {
    if (this.starting) return;
    this.starting = true;
    this.note = null;
    cx.notify();
    cx.spawn(async cx => {
      try {
        const r = await exec("herdr-siga-browser", ["start", this.key], { timeout: 120000 });
        if (r.code !== 0) throw new Error(r.stderr || r.stdout || "Browser did not start.");
        this.scan(cx);
      } catch (error) {
        const detail = reason(error);
        this.note = { text: /not found|No such file|could not start|failed to (start|spawn)/i.test(detail)
          ? "Browser support is ready in Nix. Rebuild, then press Start."
          : detail, error: true };
      } finally { this.starting = false; this.scan(cx); cx.notify(); }
    });
  }

  button(id, label, action, symbol = null) {
    const t = theme();
    return h_flex().id(id).h(30).px(symbol ? 7 : 12).gap(6).items_center().justify_center()
      .text_size(14).text_color(t.foreground).cursor_pointer().hover(s => s.bg(t.hover))
      .tooltip(label).on_mouse_down("left", (_e,cx) => cx.stop_propagation())
      .on_click((_e,cx) => { cx.stop_propagation(); action(cx); })
      .child(symbol ? svg(`mods/siga-browser/${symbol}.svg`).size(16) : label);
  }

  render(cx) {
    this.lastRender = Date.now();
    const t = theme();
    const feed = this.feed;
    const tabs = feed?.tabs ?? [];
    const current = feed?.url ?? feed?.activeTab?.url ?? this.found?.url ?? "";
    return v_flex().id("siga-web-pane").size_full().min_h(0).min_w(0).bg(t.background)
      .child(h_flex().h(40).flex_none().px(10).gap(6).items_center().bg(t.chrome).border_b(1).border_color(t.border)
        .child(div().w(3).h(18).bg("#0091D4"))
        .child(div().text_size(14).font_semibold().text_color(t.foreground).child(this.title))
        .child(div().flex_1().min_w(0).px(6).text_size(14).text_color(t.muted).truncate().tooltip(current).child(host(current)))
        .when(Boolean(this.found), el => el
          .child(this.button("web-back", "Back", cx => this.act({ action: "back" }, cx), "chevron-left"))
          .child(this.button("web-reload", "Reload", cx => this.act({ action: "reload" }, cx), "rotate-cw"))
          .child(this.button("web-stop", "Stop browser", cx => {
            if (this.confirmEnd) { this.act({ action: "close" }, cx); this.confirmEnd = false; }
            else { this.confirmEnd = true; cx.notify(); }
          }, "power")))
        .when(!this.found, el => el.child(this.button("web-start", this.starting ? "Starting…" : "Start", cx => this.start(cx))))
        .when(this.key !== "teams", el => el.child(this.button("web-expand", "Expand / restore pane", () => expandPane(this.key), "app-window"))))
      .when(this.confirmEnd, el => el.child(h_flex().h(36).flex_none().px(12).gap(8).items_center().bg(t.raised)
        .child(div().flex_1().text_size(14).text_color(t.foreground).child("Stop this browser? Unsaved work may be lost."))
        .child(this.button("stop-cancel", "Cancel", cx => { this.confirmEnd = false; cx.notify(); }))
        .child(this.button("stop-confirm", "Stop", cx => { this.act({ action: "close" }, cx); this.confirmEnd = false; }))))
      .when(tabs.length > 1, el => el.child(h_flex().h(34).flex_none().gap(2).bg(t.chrome).children(tabs.map(tab =>
        this.button(`web-tab-${tab.tabId}`, tab.title || host(tab.url) || "Tab", cx => this.act({ action: "tab_switch", tabId: tab.tabId }, cx))
          .max_w(240).overflow_hidden().bg(tab.active ? t.selected : t.chrome)))))
      .child(this.screen(t))
      .when(Boolean(this.note), el => el.child(div().p(12).text_size(14).text_color(t.muted).child(this.note.text)));
  }
}

export default class SigaBrowser extends View {
  init(_props, cx) {
    const key = props()?.service ?? "jira";
    if (!Object.hasOwn(SERVICES, key)) throw new Error("Unknown SIGA browser service");
    this.impl = new Viewer();
    this.impl.init(cx, { machine: null, session: `siga-${key}`, key, title: SERVICES[key] });
    cx.spawn(async () => { await sweep(360000); });
    cx.spawn(async cx => {
      for (;;) {
        const command = await nextCommand();
        if (command === "focus") this.impl.h.focus();
        if (command === "start") this.impl.start(cx);
        cx.notify();
      }
    });
  }
  render(cx) { return this.impl.render(cx); }
  close() { this.impl.close(); }
}
