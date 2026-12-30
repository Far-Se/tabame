"use strict";

const fs = require("fs");
const path = require("path");

// Process-wide state shared by the host, the @raycast/api shim and the frame
// translator. One host process runs one Raycast extension.

const pluginDir = process.cwd();
const extensionDir = path.resolve(pluginDir, process.env.RAYCAST_EXTENSION_DIR || "extension");
const supportDir = path.join(pluginDir, ".support");
fs.mkdirSync(supportDir, { recursive: true });

let manifestError = null;

function readManifest() {
  try {
    return JSON.parse(fs.readFileSync(path.join(extensionDir, "package.json"), "utf8"));
  } catch (error) {
    // Reported as an error screen by the host instead of crashing the process.
    manifestError = new Error(`Cannot read the Raycast manifest in ${extensionDir}: ${error.message}`);
    return { name: path.basename(pluginDir), title: path.basename(pluginDir), commands: [] };
  }
}

const runtime = {
  pluginDir,
  extensionDir,
  supportDir,
  assetsDir: path.join(extensionDir, "assets"),
  manifest: readManifest(),
  manifestError,

  /** `init.theme` from Tabame: {accent, text, background, dark}. */
  theme: { dark: true },
  locale: "en-US",

  /** The Raycast command currently mounted (manifest entry), if any. */
  command: null,
  launchType: "userInitiated",

  /** Latest query `rev` seen; frames echo it so Tabame keeps them. */
  rev: 0,

  /** Per navigation-screen search text, index 0 = command root. */
  searchTexts: [""],

  /** Set by the host: re-render the current surface soon. */
  scheduleEmit: () => {},

  /** Set by the navigation root while a view command is mounted. */
  navigation: null,

  /** No-view commands defer `hide` so a later paste/HUD still reaches Tabame. */
  windowCloseRequested: false,
};

runtime.isDark = () => runtime.theme && runtime.theme.dark !== false;

module.exports = runtime;
