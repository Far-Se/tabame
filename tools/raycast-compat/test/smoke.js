"use strict";

// End-to-end protocol test: builds test/fixture like an installed extension,
// starts the bundled host the way Tabame does (cwd = plugin folder), and plays
// the launcher's side of the newline-delimited JSON protocol.

const assert = require("assert");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawn } = require("child_process");
const { buildExtension } = require("../src/build");

const root = path.join(__dirname, "..");
const hostBundle = path.join(root, "dist", "raycast-host.js");

async function preparePlugin() {
  const pluginDir = fs.mkdtempSync(path.join(os.tmpdir(), "raycast-smoke-"));
  fs.cpSync(path.join(__dirname, "fixture"), path.join(pluginDir, "extension"), { recursive: true });
  await buildExtension(path.join(pluginDir, "extension"));
  fs.copyFileSync(hostBundle, path.join(pluginDir, "raycast-host.js"));
  return pluginDir;
}

function startHost(pluginDir) {
  const child = spawn(process.execPath, ["raycast-host.js"], { cwd: pluginDir, stdio: ["pipe", "pipe", "pipe"] });
  const messages = [];
  const waiters = [];
  let stderr = "";
  let buffer = "";
  child.stderr.on("data", (d) => (stderr += d));
  child.stdout.on("data", (chunk) => {
    buffer += chunk;
    let i;
    while ((i = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, i);
      buffer = buffer.slice(i + 1);
      if (!line.trim()) continue;
      const message = JSON.parse(line);
      // Play Tabame's secret storage: nothing stored yet.
      if (message.type === "command" && message.command === "storage" && message.requestId) {
        send({ type: "storage", requestId: message.requestId, key: message.key, value: null });
        continue;
      }
      messages.push(message);
      for (const waiter of [...waiters]) waiter();
    }
  });
  function send(message) {
    child.stdin.write(JSON.stringify(message) + "\n");
  }
  let cursor = 0;
  function next(predicate, label, timeoutMs = 4000) {
    return new Promise((resolve, reject) => {
      const check = () => {
        for (let i = cursor; i < messages.length; i++) {
          if (predicate(messages[i])) {
            cursor = i + 1;
            waiters.splice(waiters.indexOf(check), 1);
            clearTimeout(timer);
            resolve(messages[i]);
            return;
          }
        }
      };
      const timer = setTimeout(() => {
        waiters.splice(waiters.indexOf(check), 1);
        reject(new Error(`timed out waiting for ${label}\nlast messages:\n${messages.slice(-5).map((m) => JSON.stringify(m)).join("\n")}\nstderr:\n${stderr}`));
      }, timeoutMs);
      waiters.push(check);
      check();
    });
  }
  return { child, send, next, stderr: () => stderr };
}

const isFrame = (predicate) => (m) => m.type === "render" && predicate(m);
const isCommand = (name, predicate = () => true) => (m) => m.type === "command" && m.command === name && predicate(m);
const titles = (frame) => (frame.items || []).map((i) => i.title);

async function main() {
  const pluginDir = await preparePlugin();
  const host = startHost(pluginDir);
  const { send, next } = host;
  let rev = 0;
  const query = (text) => send({ type: "query", text, rev: ++rev });

  try {
    send({ type: "init", query: "", protocol: 14, theme: { accent: "#63A0EA", text: "#E8E8E8", background: "#1B1D23", dark: true }, locale: "en-US" });
    query("");

    // 1. Several commands → command picker.
    const picker = await next(isFrame((f) => f.page && f.page.id === "raycast:commands"), "command picker");
    assert.deepStrictEqual(titles(picker), ["Search Produce", "New Note", "Say Hello"]);
    assert.ok(picker.items[0].icon.startsWith("file:"), "command icon resolves to the asset file");

    // 2. Required preference missing → preferences form, then the command.
    send({ type: "action", id: "search", action: "default" });
    const prefs = await next(isFrame((f) => f.view === "form" && f.page.id === "raycast:preferences"), "preferences form");
    assert.deepStrictEqual(prefs.form.fields.map((f) => f.id), ["greeting", "loud"]);
    send({ type: "submit", values: { greeting: "Hi", loud: false } });

    // 3. List with dropdown; Raycast reports the initial value through onChange.
    const list = await next(isFrame((f) => f.view === "list" && f.items && f.items[0] && f.items[0].section === "Hi fruit"), "list after dropdown onChange");
    assert.deepStrictEqual(titles(list), ["Apple", "Banana", "Cherry"]);
    assert.strictEqual(list.toolbar.scope.value, "fruit");
    assert.strictEqual(list.placeholder, "Filter produce");
    assert.strictEqual(list.items[0].icon, "star");
    assert.deepStrictEqual(list.items[0].accessories[0], { text: "fresh", color: "#59D499" });
    assert.deepStrictEqual(list.items[0].actions.map((a) => a.title), ["Show Details", "Bump", "Copy to Clipboard"]);
    assert.strictEqual(list.items[0].actions[1].shortcut, "ctrl+b");
    assert.ok(list.actions.some((a) => a.id === "host:prefs"), "Configure action offered");
    assert.strictEqual(list.canGoBack, true, "Escape returns to the command picker");

    // 4. Built-in filtering (no onSearchTextChange).
    query("ban");
    const filtered = await next(isFrame((f) => f.view === "list" && f.items.length === 1), "filtered list");
    assert.deepStrictEqual(titles(filtered), ["Banana"]);
    assert.strictEqual(filtered.rev, rev);
    query("");
    await next(isFrame((f) => f.view === "list" && f.items.length === 3), "unfiltered list");

    // 5. Custom action with state update, Cache and toast.
    send({ type: "action", id: "Apple", action: "a1" });
    await next(isCommand("toast", (m) => m.text === "Bumped Apple"), "toast");
    await next(isFrame((f) => f.view === "list" && f.items[0].accessories[1].text === "1"), "re-render after setState");
    const cache = JSON.parse(fs.readFileSync(path.join(pluginDir, ".support", "cache", "default.json"), "utf8"));
    assert.strictEqual(cache.last, "Apple");

    // 6. Dropdown change (toolbarChange) → onChange → new items; storeValue persisted.
    send({ type: "toolbarChange", id: "dropdown", value: "veg", rev });
    const veg = await next(isFrame((f) => f.view === "list" && f.items[0] && f.items[0].title === "Carrot"), "vegetables");
    assert.deepStrictEqual(titles(veg), ["Carrot", "Potato"]);
    assert.strictEqual(JSON.parse(fs.readFileSync(path.join(pluginDir, ".support", "dropdowns.json"), "utf8"))["search:searchBarAccessory"], "veg");

    // 7. Action.Push → Detail with metadata; back → list keeps its state.
    send({ type: "action", id: "Carrot", action: "default" });
    const detail = await next(isFrame((f) => f.view === "detail"), "pushed detail");
    assert.strictEqual(detail.detail.markdown, "# Carrot");
    assert.deepStrictEqual(detail.detail.metadata, [
      { label: "Name", text: "Carrot" },
      { separator: true },
      { label: "Wiki", text: "Open", url: "https://en.wikipedia.org/wiki/Carrot" },
    ]);
    assert.strictEqual(detail.canGoBack, true);
    send({ type: "action", id: "", action: "default" }); // Enter → first action = pop()
    const back = await next(isFrame((f) => f.view === "list"), "list after pop");
    assert.deepStrictEqual(titles(back), ["Carrot", "Potato"], "list state survived the push");

    // 8. Action.CopyToClipboard → copy + hide, like Raycast closing its window.
    send({ type: "action", id: "Potato", action: "a2" });
    await next(isCommand("copy", (m) => m.text === "Potato"), "copy");
    await next(isCommand("hide"), "hide after copy");

    // 9. Back to the picker → form command.
    send({ type: "back", rev });
    await next(isFrame((f) => f.page && f.page.id === "raycast:commands"), "picker again");
    send({ type: "action", id: "note", action: "default" });
    const form = await next(isFrame((f) => f.view === "form" && f.form.submitLabel === "Save Note"), "note form");
    assert.deepStrictEqual(form.form.fields.map((f) => [f.id, f.type, f.value]), [
      ["title", "text", undefined],
      ["urgent", "checkbox", false],
      ["kind", "dropdown", "todo"],
    ]);
    send({ type: "submit", values: { title: "Buy milk", urgent: true, kind: "idea" } });
    await next(isCommand("toast", (m) => m.text === "Saved"), "saved toast");
    const saved = await next(isFrame((f) => f.view === "detail"), "saved detail");
    assert.strictEqual(saved.detail.markdown, "Saved: Buy milk (urgent) [idea]");

    // 10. No-view command: background grace, HUD → toast, then hide.
    send({ type: "back", rev });
    await next(isFrame((f) => f.view === "form"), "form after pop");
    send({ type: "back", rev });
    await next(isFrame((f) => f.page && f.page.id === "raycast:commands"), "picker for no-view");
    send({ type: "action", id: "hello", action: "default" });
    await next(isCommand("background"), "background grace");
    await next(isCommand("toast", (m) => m.text === "Hello from no-view"), "HUD toast");
    await next(isCommand("hide"), "hide after no-view", 3000);

    send({ type: "close" });
    const code = await new Promise((resolve) => host.child.on("exit", resolve));
    assert.strictEqual(code, 0);
    console.log("smoke test passed");
  } catch (error) {
    host.child.kill();
    console.error(error.stack || error);
    console.error("--- host stderr ---\n" + host.stderr());
    process.exitCode = 1;
  } finally {
    fs.rmSync(pluginDir, { recursive: true, force: true });
  }
}

main();
