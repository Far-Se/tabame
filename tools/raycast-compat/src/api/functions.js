"use strict";

// Imperative @raycast/api functions, implemented on Tabame protocol commands
// where Tabame owns the capability (clipboard, toasts, hide, open, secrets)
// and directly in Node where it does not need the host (storage, cache,
// Explorer, Recycle Bin).

const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const { spawn } = require("child_process");
const protocol = require("../protocol");
const runtime = require("../runtime");

// ---------------------------------------------------------------- toast / HUD

const ToastStyle = Object.freeze({ Success: "SUCCESS", Failure: "FAILURE", Animated: "ANIMATED" });
const tabameToastStyle = { SUCCESS: "success", FAILURE: "error", ANIMATED: "progress" };

class Toast {
  constructor(options) {
    this._options = { style: ToastStyle.Success, ...options };
    this._visible = false;
  }
  get style() {
    return this._options.style;
  }
  set style(value) {
    this._options.style = value;
    this._update();
  }
  get title() {
    return this._options.title;
  }
  set title(value) {
    this._options.title = value;
    this._update();
  }
  get message() {
    return this._options.message;
  }
  set message(value) {
    this._options.message = value;
    this._update();
  }
  get primaryAction() {
    return this._options.primaryAction;
  }
  set primaryAction(value) {
    this._options.primaryAction = value;
  }
  get secondaryAction() {
    return this._options.secondaryAction;
  }
  set secondaryAction(value) {
    this._options.secondaryAction = value;
  }
  async show() {
    this._visible = true;
    this._update();
  }
  async hide() {
    if (!this._visible) return;
    this._visible = false;
    // Tabame has no "dismiss toast" command; replace a pinned progress toast
    // with a short-lived success chip so the spinner does not linger.
    if (this._options.style === ToastStyle.Animated) protocol.command("toast", { text: this._options.title || "Done" });
  }
  _update() {
    if (!this._visible) return;
    const { title = "", message = "", style } = this._options;
    const text = message ? `${title} — ${message}` : title;
    protocol.command("toast", { text, style: tabameToastStyle[style] || "success" });
    if (runtime.command && runtime.command.mode === "no-view") runtime.toastShown = true;
  }
}
Toast.Style = ToastStyle;

async function showToast(optionsOrStyle, title, message) {
  const options =
    typeof optionsOrStyle === "object" && optionsOrStyle !== null
      ? optionsOrStyle
      : { style: optionsOrStyle, title, message };
  const toast = new Toast(options);
  await toast.show();
  return toast;
}

const PopToRootType = Object.freeze({ Default: "default", Immediate: "immediate", Suspended: "suspended" });

/** Raycast closes its window and flashes a HUD; Tabame shows a toast, then hides. */
async function showHUD(title, options = {}) {
  protocol.command("toast", { text: String(title ?? ""), style: "success" });
  if (options.clearRootSearch) protocol.command("setQuery", { text: "" });
  await closeMainWindow({ delayMs: 700 });
}

// ---------------------------------------------------------------- window

let hideTimer = null;

async function closeMainWindow(options = {}) {
  if (options.clearRootSearch) protocol.command("setQuery", { text: "" });
  if (runtime.command && runtime.command.mode === "no-view") {
    // Hiding detaches the process and Tabame then drops UI commands, so a
    // later Clipboard.paste() would be lost. Defer until the command ends
    // (Tabame's paste command hides the launcher itself).
    runtime.windowCloseRequested = true;
    return;
  }
  clearTimeout(hideTimer);
  hideTimer = setTimeout(() => protocol.command("hide"), options.delayMs || 0);
}

async function popToRoot() {
  if (runtime.navigation) runtime.navigation.popToRoot();
}

async function clearSearchBar() {
  runtime.searchTexts[runtime.searchTexts.length - 1] = "";
  protocol.command("setQuery", { text: "" });
}

// ---------------------------------------------------------------- clipboard

function clipboardContent(content) {
  if (content == null) return { text: "" };
  if (typeof content === "string" || typeof content === "number") return { text: String(content) };
  if (content.file) return { file: content.file };
  return { text: String(content.text ?? content.html ?? "") };
}

const Clipboard = {
  async copy(content) {
    const value = clipboardContent(content);
    if (value.file) protocol.command("copyFile", { path: value.file });
    else protocol.command("copy", { text: value.text });
  },
  async paste(content) {
    const value = clipboardContent(content);
    if (value.file) {
      protocol.command("copyFile", { path: value.file });
      protocol.command("hide");
      return;
    }
    runtime.windowCloseRequested = false; // `paste` hides the launcher itself.
    protocol.command("paste", { text: value.text });
  },
  async readText(options = {}) {
    if (options.offset) {
      const reply = await protocol.request("clipboardHistory", { op: "list", offset: options.offset, limit: 1 });
      const entry = (reply.entries || reply.items || [])[0];
      return entry ? entry.text || entry.preview : undefined;
    }
    const reply = await protocol.request("clipboardRead");
    return reply.text;
  },
  async read(options = {}) {
    const text = await Clipboard.readText(options);
    return { text };
  },
  async clear() {
    protocol.command("copy", { text: "" });
  },
};

// ---------------------------------------------------------------- storage

function jsonFile(name) {
  const file = path.join(runtime.supportDir, name);
  return {
    read() {
      try {
        return JSON.parse(fs.readFileSync(file, "utf8"));
      } catch {
        return {};
      }
    },
    write(data) {
      const temporary = `${file}.tmp`;
      fs.writeFileSync(temporary, JSON.stringify(data));
      fs.renameSync(temporary, file);
    },
  };
}

const localStore = jsonFile("local-storage.json");

const LocalStorage = {
  async getItem(key) {
    return localStore.read()[key];
  },
  async setItem(key, value) {
    const data = localStore.read();
    data[key] = value;
    localStore.write(data);
  },
  async removeItem(key) {
    const data = localStore.read();
    delete data[key];
    localStore.write(data);
  },
  async allItems() {
    return localStore.read();
  },
  async clear() {
    localStore.write({});
  },
};

/** Raycast's synchronous, size-capped key/value cache. */
class Cache {
  constructor(options = {}) {
    const namespace = String(options.namespace || "default").replace(/[^a-zA-Z0-9_.-]/g, "_");
    this.capacity = options.capacity || 10 * 1024 * 1024;
    fs.mkdirSync(path.join(runtime.supportDir, "cache"), { recursive: true });
    this._store = jsonFile(path.join("cache", `${namespace}.json`));
    this._data = this._store.read();
    this._subscribers = new Set();
    // Raycast's methods work unbound: @raycast/utils passes `cache.subscribe`
    // straight to useSyncExternalStore.
    for (const name of ["get", "has", "set", "remove", "clear", "subscribe"]) this[name] = this[name].bind(this);
  }
  get storageDirectory() {
    return path.join(runtime.supportDir, "cache");
  }
  get(key) {
    return this._data[key];
  }
  has(key) {
    return Object.prototype.hasOwnProperty.call(this._data, key);
  }
  get isEmpty() {
    return Object.keys(this._data).length === 0;
  }
  set(key, data) {
    this._data[key] = data;
    this._evict();
    this._store.write(this._data);
    this._notify(key, data);
  }
  remove(key) {
    const existed = this.has(key);
    delete this._data[key];
    this._store.write(this._data);
    this._notify(key, undefined);
    return existed;
  }
  clear(options = { notifySubscribers: true }) {
    this._data = {};
    this._store.write(this._data);
    if (options.notifySubscribers) this._notify(undefined, undefined);
  }
  subscribe(subscriber) {
    this._subscribers.add(subscriber);
    return () => this._subscribers.delete(subscriber);
  }
  _notify(key, data) {
    for (const subscriber of this._subscribers) subscriber(key, data);
  }
  _evict() {
    let size = Buffer.byteLength(JSON.stringify(this._data));
    for (const key of Object.keys(this._data)) {
      if (size <= this.capacity) break;
      size -= Buffer.byteLength(JSON.stringify(this._data[key] ?? ""));
      delete this._data[key];
    }
  }
}

// ---------------------------------------------------------------- environment

const LaunchType = Object.freeze({ UserInitiated: "userInitiated", Background: "background" });

const environment = {
  get raycastVersion() {
    return "1.104.0";
  },
  get ownerOrAuthorName() {
    return runtime.manifest.owner || runtime.manifest.author || "";
  },
  get extensionName() {
    return runtime.manifest.name;
  },
  get commandName() {
    return runtime.command ? runtime.command.name : "";
  },
  get commandMode() {
    return runtime.command ? runtime.command.mode : "view";
  },
  get entryPointName() {
    return environment.commandName;
  },
  get entryPointMode() {
    return environment.commandMode;
  },
  get entryPointType() {
    return "command";
  },
  get assetsPath() {
    return runtime.assetsDir;
  },
  get supportPath() {
    return runtime.supportDir;
  },
  get isDevelopment() {
    return false;
  },
  get appearance() {
    return runtime.isDark() ? "dark" : "light";
  },
  get theme() {
    return environment.appearance;
  },
  get textSize() {
    return "medium";
  },
  get launchType() {
    return runtime.launchType;
  },
  get launchContext() {
    return runtime.launchContext;
  },
  canAccess(api) {
    return !unavailableApis.has(api);
  },
};

// ---------------------------------------------------------------- preferences

function getPreferenceValues() {
  return { ...(runtime.preferenceValues || {}) };
}

async function openExtensionPreferences() {
  if (runtime.openPreferences) runtime.openPreferences();
}

// ---------------------------------------------------------------- system

function run(file, args) {
  return new Promise((resolve, reject) => {
    const child = spawn(file, args, { windowsHide: true, stdio: "ignore", detached: false });
    child.on("error", reject);
    child.on("exit", () => resolve());
  });
}

async function open(target, application) {
  const app = typeof application === "string" ? application : application && application.path;
  if (app) {
    await run(process.platform === "win32" ? "cmd.exe" : "open", process.platform === "win32" ? ["/c", "start", "", app, target] : ["-a", app, target]);
    return;
  }
  protocol.command("open", /^[a-z][a-z0-9+.-]*:/i.test(target) && !/^[a-z]:[\\/]/i.test(target) ? { url: target } : { path: target });
}

async function showInFinder(target) {
  await run("explorer.exe", [`/select,${path.resolve(target)}`]);
}

async function trash(paths) {
  const list = (Array.isArray(paths) ? paths : [paths]).map((p) => path.resolve(p));
  const script =
    "Add-Type -AssemblyName Microsoft.VisualBasic; foreach ($p in $args) { " +
    "if (Test-Path -LiteralPath $p -PathType Container) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p,'OnlyErrorDialogs','SendToRecycleBin') } " +
    "else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p,'OnlyErrorDialogs','SendToRecycleBin') } }";
  await run("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", script, ...list]);
}

function notSupported(name, hint) {
  return async () => {
    throw new Error(`${name} is not available in Tabame yet${hint ? ` (${hint})` : ""}.`);
  };
}

async function confirmAlert(options = {}) {
  if (!runtime.showAlert) return false;
  return runtime.showAlert(options);
}

const Alert = { ActionStyle: Object.freeze({ Default: "default", Cancel: "cancel", Destructive: "destructive" }) };

async function launchCommand(options = {}) {
  if (!runtime.launchCommandByName) throw new Error("launchCommand is not available");
  return runtime.launchCommandByName(options);
}

async function updateCommandMetadata(metadata) {
  runtime.commandMetadata = { ...(runtime.commandMetadata || {}), ...metadata };
}

// ---------------------------------------------------------------- services Tabame does not expose yet

const AI = {
  Model: new Proxy({}, { get: (_target, key) => String(key) }),
  Creativity: Object.freeze({ None: "none", Low: "low", Medium: "medium", High: "high", Maximum: "maximum" }),
  ask() {
    const promise = Promise.reject(new Error("Raycast AI is not available in Tabame."));
    promise.on = () => promise;
    return promise;
  },
};

class PKCEClient {
  constructor(options = {}) {
    this.options = options;
    this.providerName = options.providerName;
    this.providerIcon = options.providerIcon;
    this.providerId = options.providerId;
    this.description = options.description;
    this._key = `oauth:${options.providerId || options.providerName || "default"}`;
  }
  async authorizationRequest() {
    throw new Error("OAuth sign-in through Raycast's redirect service is not available in Tabame. Use a personal token if the extension offers one.");
  }
  async authorize() {
    throw new Error("OAuth sign-in through Raycast's redirect service is not available in Tabame.");
  }
  async setTokens(tokens) {
    const set = {
      accessToken: tokens.access_token ?? tokens.accessToken,
      refreshToken: tokens.refresh_token ?? tokens.refreshToken,
      idToken: tokens.id_token ?? tokens.idToken,
      scope: tokens.scope,
      expiresIn: tokens.expires_in ?? tokens.expiresIn,
      updatedAt: new Date().toISOString(),
    };
    await LocalStorage.setItem(this._key, JSON.stringify(set));
  }
  async getTokens() {
    const raw = await LocalStorage.getItem(this._key);
    if (!raw) return undefined;
    const set = JSON.parse(raw);
    const updatedAt = new Date(set.updatedAt);
    return {
      ...set,
      updatedAt,
      isExpired() {
        return set.expiresIn ? Date.now() > updatedAt.getTime() + (set.expiresIn - 10) * 1000 : false;
      },
    };
  }
  async removeTokens() {
    await LocalStorage.removeItem(this._key);
  }
}

const OAuth = {
  PKCEClient,
  RedirectMethod: Object.freeze({ Web: "web", App: "app", AppURI: "appURI", ClientIdMetadataDocument: "clientIdMetadataDocument" }),
};

const BrowserExtension = {
  getContent: notSupported("BrowserExtension.getContent", "Tabame's browser bridge can provide this later"),
  getTabs: notSupported("BrowserExtension.getTabs", "Tabame's browser bridge can provide this later"),
};

const WindowManagement = {
  getActiveWindow: notSupported("WindowManagement.getActiveWindow"),
  getWindowsOnActiveDesktop: notSupported("WindowManagement.getWindowsOnActiveDesktop"),
  getDesktops: notSupported("WindowManagement.getDesktops"),
  setWindowBounds: notSupported("WindowManagement.setWindowBounds"),
  DesktopType: Object.freeze({ User: "user", FullScreen: "fullscreen" }),
};

const unavailableApis = new Set([AI, BrowserExtension, WindowManagement]);

module.exports = {
  Toast,
  ToastStyle,
  showToast,
  showHUD,
  PopToRootType,
  closeMainWindow,
  popToRoot,
  clearSearchBar,
  Clipboard,
  copyTextToClipboard: (text) => Clipboard.copy(text),
  pasteText: (text) => Clipboard.paste(text),
  clearClipboard: () => Clipboard.clear(),
  LocalStorage,
  getLocalStorageItem: LocalStorage.getItem,
  setLocalStorageItem: LocalStorage.setItem,
  removeLocalStorageItem: LocalStorage.removeItem,
  allLocalStorageItems: LocalStorage.allItems,
  clearLocalStorage: LocalStorage.clear,
  Cache,
  LaunchType,
  environment,
  getPreferenceValues,
  openExtensionPreferences,
  openCommandPreferences: openExtensionPreferences,
  open,
  showInFinder,
  trash,
  confirmAlert,
  Alert,
  AlertActionStyle: Alert.ActionStyle,
  launchCommand,
  updateCommandMetadata,
  getSelectedText: notSupported("getSelectedText", "needs a Tabame host command"),
  getSelectedFinderItems: notSupported("getSelectedFinderItems", "needs a Tabame host command"),
  getApplications: async () => [],
  getDefaultApplication: notSupported("getDefaultApplication"),
  getFrontmostApplication: notSupported("getFrontmostApplication", "needs a Tabame host command"),
  captureException: (error) => console.error("[captureException]", error),
  captureMemorySnapshot: async () => undefined,
  randomId: () => crypto.randomUUID(),
  AI,
  unstable_AI: AI,
  OAuth,
  BrowserExtension,
  WindowManagement,
};
