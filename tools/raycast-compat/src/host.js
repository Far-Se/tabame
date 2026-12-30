"use strict";

// Tabame plugin entry point that runs one Raycast extension.
//
// Tabame starts `node raycast-host.js` in the plugin folder; the extension's
// built commands live in ./extension/dist. This host supplies its own
// `@raycast/api` and React to those bundles (they are built with both marked
// external, exactly like `ray build`), renders them with a custom reconciler,
// and speaks Tabame's render-frame protocol on stdio.

const protocol = require("./protocol"); // first: redirects console.* to stderr
const Module = require("module");
const path = require("path");
const { spawn } = require("child_process");
const React = require("react");
const jsxRuntime = require("react/jsx-runtime");
const jsxDevRuntime = require("react/jsx-dev-runtime");
const runtime = require("./runtime");
const api = require("./api");
const { NavigationRoot } = require("./api/components");
const { image } = require("./api/images");
const { createRoot, discrete } = require("./reconciler");
const { translate, str } = require("./frame");
const preferences = require("./preferences");

const h = React.createElement;

// ---------------------------------------------------------------- module wiring

const provided = {
  "@raycast/api": api,
  react: React,
  "react/jsx-runtime": jsxRuntime,
  "react/jsx-dev-runtime": jsxDevRuntime,
  "react-devtools-raycast": {},
  "@parcel/source-map": {},
};
const originalLoad = Module._load;
Module._load = function load(request, parent, isMain) {
  if (Object.prototype.hasOwnProperty.call(provided, request)) return provided[request];
  return originalLoad.call(this, request, parent, isMain);
};
// `ray build` uses _jsx/_jsxFragment as the classic JSX factory.
globalThis._jsx = React.createElement;
globalThis._jsxFragment = React.Fragment;

// ---------------------------------------------------------------- commands

const manifest = runtime.manifest;
const launchable = (manifest.commands || []).filter((c) => ["view", "no-view", "menu-bar"].includes(c.mode));
const pinned = process.env.RAYCAST_COMMAND ? launchable.find((c) => c.name === process.env.RAYCAST_COMMAND) : null;
const hasPicker =
  !pinned &&
  (launchable.length > 1 ||
    (launchable.length === 1 && (launchable[0].mode !== "view" || (launchable[0].arguments || []).length > 0)));

function loadCommand(command) {
  const file = path.join(runtime.extensionDir, "dist", `${command.name}.js`);
  runtime.legacyRenderElement = undefined;
  const mod = require(file);
  const exported = mod && (typeof mod.default === "function" ? mod.default : typeof mod === "function" ? mod : undefined);
  if (exported) return exported;
  if (runtime.legacyRenderElement) {
    const element = runtime.legacyRenderElement;
    return () => element;
  }
  throw new Error(`dist/${command.name}.js has no default export`);
}

// ---------------------------------------------------------------- emitting

let surface = null;
let alertState = null;
let lastJson = "";
let emitQueued = false;

function scheduleEmit() {
  if (emitQueued) return;
  emitQueued = true;
  setImmediate(emit);
}
runtime.scheduleEmit = scheduleEmit;

function setSurface(next) {
  if (surface && surface !== next && surface.dispose) surface.dispose();
  surface = next;
  scheduleEmit();
}

function emit() {
  emitQueued = false;
  if (!surface) return;
  let frame;
  try {
    frame = alertState ? renderAlert() : surface.render();
  } catch (error) {
    console.error("[raycast-host] render failed:", error);
    frame = errorFrame(error);
  }
  if (!alertState) {
    const extra = hostActions();
    if (extra.length) frame.actions = [...(frame.actions || []), ...extra];
    if (surface.canGoBack && surface.canGoBack()) frame.canGoBack = true;
  }
  const json = JSON.stringify(frame);
  if (json === lastJson) return;
  lastJson = json;
  protocol.send({ type: "render", rev: runtime.rev, ...frame });
}

function hostActions() {
  if (!surface || !surface.showsHostActions) return [];
  const actions = [];
  if (preferences.definitionsFor(runtime.command).length) {
    actions.push({ id: "host:prefs", title: `Configure ${manifest.title || manifest.name}…`, icon: "settings" });
  }
  return actions;
}

function toastError(error) {
  const message = error && error.message ? error.message : String(error);
  protocol.command("toast", { text: message, style: "error" });
}

function runHandler(fn, ...args) {
  if (typeof fn !== "function") return;
  try {
    const result = discrete(() => fn(...args));
    if (result && typeof result.then === "function") result.catch(toastError);
  } catch (error) {
    toastError(error);
  }
}

// ---------------------------------------------------------------- surfaces

function errorFrame(error, extraActions = []) {
  const message = (error && error.message) || String(error);
  const stack = (error && error.stack) || message;
  return {
    view: "detail",
    page: { id: "raycast:error", title: "Error", history: "none" },
    detail: { markdown: `# Something went wrong\n\n${message}\n\n\`\`\`\n${stack}\n\`\`\`` },
    actions: [{ id: "f0", title: "Copy Error", icon: "copy" }, ...extraActions],
  };
}

function errorSurface(error, retry) {
  return {
    showsHostActions: true,
    render: () => errorFrame(error, retry ? [{ id: "f1", title: "Try Again", icon: "refresh" }] : []),
    action(message) {
      if (message.action === "f0" || message.action === "default") protocol.command("copy", { text: String((error && error.stack) || error) });
      else if (message.action === "f1" && retry) retry();
    },
    canGoBack: () => hasPicker,
    back: showPicker,
  };
}

let pickerQuery = "";

const pickerSurface = {
  showsHostActions: true,
  render() {
    const query = pickerQuery.trim().toLowerCase();
    const items = launchable
      .filter((c) => !query || [c.title, c.subtitle, c.description, c.name, ...(c.keywords || [])].join(" ").toLowerCase().includes(query))
      .map((c) => ({
        id: c.name,
        title: c.title || c.name,
        subtitle: c.subtitle || c.description || "",
        icon: image(c.icon || manifest.icon) || "extension",
        accessories: [{ text: { view: "View", "no-view": "Command", "menu-bar": "Menu" }[c.mode] }],
        actions: [{ id: "a0", title: c.mode === "no-view" ? "Run Command" : "Open Command", icon: c.mode === "no-view" ? "play" : "open" }],
      }));
    return {
      view: "list",
      page: { id: "raycast:commands", title: manifest.title || manifest.name, history: "none", preserveState: true },
      placeholder: `Search ${manifest.title || manifest.name} commands…`,
      emptyText: "No matching command",
      items,
    };
  },
  query(text) {
    pickerQuery = text;
  },
  action(message) {
    const command = launchable.find((c) => c.name === message.id);
    if (command) {
      protocol.command("setQuery", { text: "" });
      launch(command);
    }
  },
};

function showPicker() {
  runtime.command = null;
  pickerQuery = "";
  protocol.command("setQuery", { text: "" });
  setSurface(pickerSurface);
}

function formSurface({ id, title, description, fields, submitLabel, onSubmit, onCancel }) {
  return {
    render: () => ({
      view: "form",
      page: { id, title, history: "none" },
      form: {
        title,
        sections: [{ id: "main", title: manifest.title || manifest.name, description }],
        fields: fields.map((f) => ({ ...f, section: "main" })),
        submitLabel,
      },
    }),
    submit: (message) => onSubmit(message.values || {}),
    canGoBack: () => !!onCancel,
    back: () => onCancel && onCancel(),
  };
}

function preferencesSurface(command, values, missing, onDone, onCancel) {
  return formSurface({
    id: "raycast:preferences",
    title: `Configure ${manifest.title || manifest.name}`,
    description: missing.length
      ? `${missing.map((p) => p.title || p.name).join(", ")} must be set before this command can run.`
      : "Changes apply the next time the command opens.",
    fields: preferences.formFields(command, values),
    submitLabel: "Save",
    onSubmit(submitted) {
      preferences.save(command, submitted);
      onDone();
    },
    onCancel,
  });
}

function argumentsSurface(command) {
  const fields = (command.arguments || []).map((arg) => {
    const field = {
      id: arg.name,
      label: arg.placeholder || arg.name,
      type: arg.type === "password" ? "password" : arg.type === "dropdown" ? "dropdown" : "text",
      required: !!arg.required,
    };
    if (arg.type === "dropdown") field.options = (arg.data || []).map((d) => ({ value: String(d.value), label: d.title || String(d.value) }));
    return field;
  });
  return formSurface({
    id: `raycast:arguments:${command.name}`,
    title: command.title || command.name,
    description: command.description,
    fields,
    submitLabel: command.mode === "no-view" ? "Run" : "Open",
    onSubmit: (values) => launch(command, { args: values, skipArgumentForm: true }),
    onCancel: hasPicker ? showPicker : null,
  });
}

function viewSurface(Component, props) {
  let dispatch = null;
  let depth = 1;
  let throttleTimer = null;
  let firstRender = true;
  const root = createRoot(scheduleEmit, (error) => setSurface(errorSurface(error, () => launch(runtime.command))));
  root.render(h(NavigationRoot, null, h(Component, props)));

  const surface = {
    showsHostActions: true,
    render() {
      const result = translate(root.container);
      dispatch = result.dispatch;
      depth = result.depth || 1;
      if (firstRender && dispatch.view) {
        firstRender = false;
        const initial = runtime.searchTexts[0];
        if (initial && typeof dispatch.view.props.onSearchTextChange === "function") {
          setImmediate(() => runHandler(dispatch.view.props.onSearchTextChange, initial));
        }
      }
      return result.frame;
    },
    query(text) {
      const index = runtime.searchTexts.length - 1;
      if (runtime.searchTexts[index] === text) return;
      runtime.searchTexts[index] = text;
      const view = dispatch && dispatch.view;
      if (!view || typeof view.props.onSearchTextChange !== "function") return;
      if (view.props.throttle) {
        clearTimeout(throttleTimer);
        throttleTimer = setTimeout(() => runHandler(view.props.onSearchTextChange, text), 300);
      } else {
        runHandler(view.props.onSearchTextChange, text);
      }
    },
    select(id) {
      if (dispatch && dispatch.select) runHandler(dispatch.select, id);
    },
    action(message) {
      if (!dispatch) return;
      let entry;
      if (message.id) {
        const item = dispatch.items.get(message.id);
        entry = item && pick(item.actions, message.action, "a");
      } else {
        entry = pick(dispatch.frameActions, message.action, "f");
      }
      if (entry) runEntry(entry, message.parameters || {});
    },
    submit(message) {
      const chosen = dispatch && dispatch.submit && dispatch.submit(message.values, message.button);
      if (chosen) runEntry(chosen.entry, {}, chosen.values);
    },
    change(message) {
      if (dispatch && dispatch.change) runHandler(dispatch.change, message.id, message.values);
    },
    toolbar(message) {
      if (dispatch && dispatch.toolbar) runHandler(dispatch.toolbar, message.id, message.value);
    },
    loadMore() {
      if (dispatch && dispatch.loadMore) runHandler(dispatch.loadMore);
    },
    canGoBack: () => depth > 1 || hasPicker,
    back() {
      if (depth > 1 && runtime.navigation) runtime.navigation.pop();
      else if (hasPicker) showPicker();
    },
    dispose() {
      clearTimeout(throttleTimer);
      root.unmount();
    },
  };
  return surface;
}

function pick(entries, actionId, prefix) {
  if (!entries || !entries.length) return undefined;
  if (!actionId || actionId === "default") return entries[0];
  const match = new RegExp(`^${prefix}(\\d+)$`).exec(actionId);
  return match ? entries[Number(match[1])] : undefined;
}

function closeAfterAction() {
  protocol.command("hide");
}

async function runEntry(entry, parameters = {}, formValues) {
  const node = entry.node;
  const p = node.props;
  try {
    if (entry.submenu) {
      const child = entry.submenu[Number(parameters.choice)];
      if (child) await runEntry(child, {});
      return;
    }
    if (entry.menuItem) return runHandler(p.onAction, { type: "left-click" });
    switch (node.type) {
      case "Action.CopyToClipboard":
        await api.Clipboard.copy(p.content);
        runHandler(p.onCopy, p.content);
        return closeAfterAction();
      case "Action.Paste":
        await api.Clipboard.paste(p.content);
        return runHandler(p.onPaste, p.content);
      case "Action.OpenInBrowser":
        await api.open(p.url);
        runHandler(p.onOpen, p.url);
        return closeAfterAction();
      case "Action.Open":
        await api.open(p.target, p.application);
        runHandler(p.onOpen, p.target);
        return closeAfterAction();
      case "Action.OpenWith":
        spawn("rundll32.exe", ["shell32.dll,OpenAs_RunDLL", path.resolve(p.path)], { detached: true, stdio: "ignore" }).unref();
        return runHandler(p.onOpen, p.path);
      case "Action.ShowInFinder":
        await api.showInFinder(p.path);
        return runHandler(p.onShow, p.path);
      case "Action.Trash":
        await api.trash(p.paths);
        return runHandler(p.onTrash, p.paths);
      case "Action.Push":
        if (runtime.navigation) discrete(() => runtime.navigation.push(p.target, p.onPop));
        return runHandler(p.onPush);
      case "Action.SubmitForm":
        return runHandler(p.onSubmit, formValues || {});
      case "Action.PickDate":
        return runHandler(p.onChange, parameters.date ? new Date(parameters.date) : null);
      case "Action.CreateQuicklink":
        await api.Clipboard.copy(p.quicklink && p.quicklink.link);
        protocol.command("toast", { text: "Quicklink URL copied (Tabame quicklinks are not connected yet)", style: "info" });
        return;
      case "Action.CreateSnippet":
        await api.Clipboard.copy(p.snippet && p.snippet.text);
        protocol.command("toast", { text: "Snippet text copied (Tabame snippets are not connected yet)", style: "info" });
        return;
      default:
        return runHandler(p.onAction);
    }
  } catch (error) {
    toastError(error);
  }
}

// ---------------------------------------------------------------- no-view commands

let noViewRunning = false;
let closedByTabame = false;

function runningSurface(command) {
  return {
    showsHostActions: false,
    render: () => ({
      view: "operation",
      operation: { id: `run:${command.name}`, title: `Running ${command.title || command.name}…` },
      items: [],
    }),
  };
}

async function runNoView(command, fn, props) {
  // Keep the process alive if the command hides the launcher mid-way.
  protocol.command("background", { timeout: 120 });
  runtime.toastShown = false;
  runtime.windowCloseRequested = false;
  noViewRunning = true;
  setSurface(runningSurface(command));
  try {
    await fn(props);
  } catch (error) {
    noViewRunning = false;
    if (closedByTabame) {
      protocol.command("notify", { title: command.title, text: (error && error.message) || String(error) });
      return process.exit(1);
    }
    setSurface(errorSurface(error, () => launch(command, { skipArgumentForm: true })));
    return;
  }
  noViewRunning = false;
  if (closedByTabame) return process.exit(0);
  if (runtime.windowCloseRequested || !runtime.toastShown) {
    setTimeout(() => protocol.command("hide"), runtime.toastShown ? 700 : 0);
  } else {
    // Only toasts were shown: keep them readable; Escape returns.
    setSurface({
      showsHostActions: true,
      render: () => ({ view: "detail", detail: { markdown: `## ${command.title || command.name}\n\nFinished.` } }),
      canGoBack: () => hasPicker,
      back: showPicker,
    });
  }
}

// ---------------------------------------------------------------- launching

async function launch(command, options = {}) {
  runtime.command = command;
  runtime.launchContext = options.launchContext;
  runtime.searchTexts = [options.searchText || ""];
  runtime.windowCloseRequested = false;

  const { values, missing } = await preferences.load(command);
  runtime.preferenceValues = values;
  if (missing.length) {
    setSurface(preferencesSurface(command, values, missing, () => launch(command, options), hasPicker ? showPicker : null));
    return;
  }

  const args = { ...(options.args || {}) };
  const definitions = command.arguments || [];
  if (definitions.length && !options.skipArgumentForm) {
    setSurface(argumentsSurface(command));
    return;
  }
  for (const definition of definitions) if (args[definition.name] === undefined) args[definition.name] = "";

  let Component;
  try {
    Component = loadCommand(command);
  } catch (error) {
    setSurface(errorSurface(error));
    return;
  }
  const props = { arguments: args, launchType: runtime.launchType, launchContext: options.launchContext, fallbackText: options.fallbackText };
  if (command.mode === "no-view") return runNoView(command, Component, props);
  setSurface(viewSurface(Component, props));
}

function openPreferences() {
  const previous = surface;
  const command = runtime.command;
  preferences.load(command).then(({ values }) => {
    // Keep the mounted view alive underneath; relaunch only after a save.
    surface = preferencesSurface(
      command,
      values,
      [],
      () => {
        if (previous && previous.dispose) previous.dispose();
        surface = null;
        if (command) launch(command, { skipArgumentForm: true });
        else showPicker();
      },
      () => {
        surface = previous;
        scheduleEmit();
      },
    );
    scheduleEmit();
  });
}
runtime.openPreferences = openPreferences;

runtime.launchCommandByName = async (options) => {
  const command = launchable.find((c) => c.name === options.name);
  if (!command) throw new Error(`Command "${options.name}" not found in ${manifest.name}`);
  if (options.type === "background") runtime.launchType = "background";
  return launch(command, { args: options.arguments, launchContext: options.context, fallbackText: options.fallbackText, skipArgumentForm: !!options.arguments });
};

// ---------------------------------------------------------------- alerts

runtime.showAlert = (options) =>
  new Promise((resolve) => {
    alertState = { options, resolve };
    scheduleEmit();
  });

function renderAlert() {
  const { options } = alertState;
  const primary = options.primaryAction || {};
  const dismiss = options.dismissAction || {};
  const actions = [
    { id: "alert:primary", title: primary.title || "Confirm", icon: "check", destructive: primary.style === "destructive" },
    { id: "alert:dismiss", title: dismiss.title || "Cancel", icon: "close" },
  ];
  return {
    view: "detail",
    page: { id: "raycast:alert", title: str(options.title), history: "none" },
    detail: { markdown: `## ${str(options.title)}${options.message ? `\n\n${str(options.message)}` : ""}` },
    floatingAction: actions,
    actions,
    canGoBack: true,
  };
}

function settleAlert(confirmed) {
  const { options, resolve } = alertState;
  alertState = null;
  const chosen = confirmed ? options.primaryAction : options.dismissAction;
  if (chosen && chosen.onAction) runHandler(chosen.onAction);
  resolve(confirmed);
  lastJson = "";
  scheduleEmit();
}

// ---------------------------------------------------------------- events

function start() {
  if (runtime.manifestError) return setSurface(errorSurface(runtime.manifestError));
  if (pinned) return launch(pinned);
  if (hasPicker) return showPicker();
  if (launchable.length === 1) return launch(launchable[0]);
  setSurface(errorSurface(new Error(`${manifest.name} has no command Tabame can run.`)));
}

protocol.onMessage((message) => {
  switch (message.type) {
    case "init":
      runtime.theme = message.theme || runtime.theme;
      runtime.locale = message.locale || runtime.locale;
      start();
      break;
    case "query":
      if (typeof message.rev === "number") runtime.rev = message.rev;
      if (surface && surface.query) surface.query(message.text != null ? message.text : message.query || "");
      scheduleEmit();
      break;
    case "select":
      if (surface && surface.select) surface.select(message.id);
      break;
    case "action":
      if (alertState) {
        if (message.action === "alert:primary" || message.action === "default") settleAlert(true);
        else if (message.action === "alert:dismiss") settleAlert(false);
      } else if (message.action === "host:prefs") openPreferences();
      else if (surface && surface.action) surface.action(message);
      break;
    case "submit":
      if (surface && surface.submit) surface.submit(message);
      break;
    case "change":
      if (surface && surface.change) surface.change(message);
      break;
    case "toolbarChange":
      if (surface && surface.toolbar) surface.toolbar(message);
      break;
    case "loadMore":
      if (surface && surface.loadMore) surface.loadMore();
      break;
    case "back":
      if (alertState) settleAlert(false);
      else if (surface && surface.back) surface.back();
      break;
    case "close":
      closedByTabame = true;
      if (!noViewRunning) process.exit(0);
      break;
  }
});

process.on("unhandledRejection", (error) => {
  console.error("[raycast-host] unhandled rejection:", error);
  toastError(error);
});
process.on("uncaughtException", (error) => {
  console.error("[raycast-host] uncaught exception:", error);
  toastError(error);
});

protocol.start();
