import test from "node:test";
import assert from "node:assert/strict";
import { registerHooks } from "node:module";
import { readFileSync } from "node:fs";

// Load the real single-file mod without a GPUI host. The tests below only call
// its settings helpers; a host API call here is an error, not a silent no-op.
const unavailable = '() => { throw new Error("Herdr host API called in a settings test"); }';
const hostModules = new Map([
  ["gpui-kit", `export class View {} export const div = ${unavailable}, svg = ${unavailable}, image = ${unavailable};`],
  ["gpui-base", `export const h_flex = ${unavailable}, v_flex = ${unavailable};`],
  ["herdr", ["appHome", "readTextFile", "writeTextFile", "theme", "settings", "run", "notify", "layout", "spaces", "agents", "props", "home", "exec", "shared", "setShared", "window", "nextCommand"]
    .map(name => `export const ${name} = ${unavailable};`).join("\n")],
]);
const hooks = registerHooks({
  resolve(specifier, context, nextResolve) {
    if (hostModules.has(specifier)) {
      return { url: `data:text/javascript,${encodeURIComponent(hostModules.get(specifier))}`, shortCircuit: true };
    }
    return nextResolve(specifier, context);
  },
});
const { withAppearance, saveAppearance } = await import("./files/mods/siga-appearance/main.js");
const { DEFAULT_WORKSPACES, categorize, workspaceSpec } = await import("./files/mods/siga-workbench/main.js");
const { sidebarTarget } = await import("./files/mods/siga-brand/main.js");
hooks.deregister();

test("collapse fits the layout minimum and restores a usable remembered width", () => {
  const layout = JSON.parse(readFileSync(new URL("./files/layouts/siga.json", import.meta.url)));
  const sidebar = layout.children.find(node => node.id === "sidebar");
  for (const platform of ["linux", "macos"]) {
    const compact = sidebarTarget(300, 300, platform);
    assert.ok(compact >= sidebar.min && compact < 160);
    assert.equal(sidebarTarget(compact, 340, platform), 340);
    assert.equal(sidebarTarget(compact, 44, platform), 260);
    assert.equal(sidebarTarget(compact, 900, platform), 440);
  }
});

test("switching appearance preserves unrelated user preferences", () => {
  const original = { zoom: 1.25, sounds: { enabled: false }, core: "/custom/hc", theme: { light: "custom" } };
  for (const mode of ["light", "dark"]) {
    assert.deepEqual(JSON.parse(withAppearance(JSON.stringify(original), mode)), { ...original, appearance: mode });
  }
  assert.deepEqual(JSON.parse(withAppearance(JSON.stringify({ ...original, appearance: "dark" }), "system")), original);
});

test("first use creates settings, but malformed settings are not replaced", () => {
  assert.deepEqual(JSON.parse(withAppearance(null, "dark")), { appearance: "dark" });
  for (const raw of ["{broken", "null", "[]", '"string"', "42"]) {
    assert.throws(() => withAppearance(raw, "light"));
  }
  assert.throws(() => withAppearance("{}", "invalid"));
});

test("a concurrent Settings-window edit survives the retry", async () => {
  let contents = '{"zoom":1}';
  let calls = 0;
  const write = async (_path, next, expected) => {
    calls++;
    if (calls === 1) contents = '{"zoom":1.5,"sounds":{"enabled":false}}';
    if (expected !== contents) throw new Error("Settings changed");
    contents = next;
  };
  await saveAppearance("settings.json", "light", async () => contents, write);
  assert.equal(calls, 2);
  assert.deepEqual(JSON.parse(contents), { zoom: 1.5, sounds: { enabled: false }, appearance: "light" });
});

test("an unwritable settings file reports failure without claiming success", async () => {
  let calls = 0;
  await assert.rejects(saveAppearance("settings.json", "dark", async () => "{}", async () => {
    calls++;
    throw new Error("Permission denied");
  }), /Permission denied/);
  assert.equal(calls, 1);
});

test("persistent concurrent writes are bounded and reported", async () => {
  let revision = 0;
  await assert.rejects(saveAppearance("settings.json", "dark", async () => JSON.stringify({ revision }), async () => {
    revision++;
    throw new Error("Settings changed");
  }), /Settings changed/);
  assert.equal(revision, 3);
});

test("space categories retain unknown and remote spaces", () => {
  const list = [
    { id: "1", name: "Webshop", folder: "/home/dev", machine: null },
    { id: "2", name: "Nix Config", folder: "/home/dev", machine: null },
    { id: "3", name: "Notes", folder: "/home/dev/notes", machine: null },
    { id: "4", name: "Something else", folder: "/tmp/project", machine: null },
    { id: "5", name: "Webshop", folder: "/remote/repo", machine: "server" },
  ];
  const grouped = categorize(list, DEFAULT_WORKSPACES, "/home/dev");
  assert.deepEqual(Object.fromEntries(Object.entries(grouped).map(([key, rows]) => [key, rows.map(s => s.id)])), {
    work: ["1"], system: ["2"], knowledge: ["3"], remote: ["5"], other: ["4"],
  });
});

test("a nested checkout chooses its own preset rather than webshop", () => {
  const space = { name: "A checkout task", folder: "/home/dev/siga/webshop/src/html/vue-apps/checkout/src", machine: null };
  assert.equal(workspaceSpec(space, DEFAULT_WORKSPACES, "/home/dev").name, "Checkout");
  assert.equal(workspaceSpec({ ...space, folder: "/home/dev/siga/webshop-other" }, DEFAULT_WORKSPACES, "/home/dev"), null);
});
