"use strict";

// Bundles a Raycast extension's commands the way `ray build` does (read from
// @raycast/api 2.18's CLI): esbuild, platform node, CommonJS, one file per
// command in dist/, with `@raycast/api` and `react` left external so the
// runtime can inject its own implementation. Native `.node` addons are
// rejected by Raycast too, so Store extensions are pure JS/WASM.

const fs = require("fs");
const path = require("path");
const esbuild = require("esbuild");

const EXTERNAL = ["@raycast/api", "react", "react-devtools-raycast", "@parcel/source-map"];

function entryFor(extensionDir, name) {
  for (const base of [path.join("src", name), path.join("src", name, "index")]) {
    for (const ext of [".tsx", ".ts", ".jsx", ".js"]) {
      const candidate = path.join(extensionDir, base + ext);
      if (fs.existsSync(candidate)) return candidate;
    }
  }
  return null;
}

// `import { fn } from "swift:../swift"` (macOS) / `"rust:../rust"` (Windows)
// compile native helpers in `ray build`. Not supported here yet: calls reject.
const nativeHelperStub = {
  name: "raycast-native-helpers",
  setup(build) {
    build.onResolve({ filter: /^(swift|rust):/ }, (args) => ({ path: args.path, namespace: "raycast-native" }));
    build.onLoad({ filter: /.*/, namespace: "raycast-native" }, (args) => ({
      loader: "js",
      contents:
        `const kind = ${JSON.stringify(args.path.split(":")[0])};` +
        `module.exports = new Proxy({}, { get: (_t, name) => name === "__esModule" ? false : () => ` +
        `Promise.reject(new Error(kind + " helper '" + String(name) + "' is not supported in Tabame")) });`,
    }));
  },
};

const nativeAddonGuard = {
  name: "native-addons",
  setup(build) {
    build.onResolve({ filter: /\.node$/ }, () => ({
      errors: [{ text: "native .node bindings are not supported (Raycast rejects them as well)" }],
    }));
  },
};

/**
 * Builds every launchable command into `<extensionDir>/dist/<name>.js`.
 * Returns `{built: [...names], skipped: [{name, reason}]}`.
 */
async function buildExtension(extensionDir) {
  const manifest = JSON.parse(fs.readFileSync(path.join(extensionDir, "package.json"), "utf8"));
  const commands = (manifest.commands || []).filter((c) => ["view", "no-view", "menu-bar"].includes(c.mode));
  const entryPoints = [];
  const skipped = [];
  for (const command of commands) {
    const entry = entryFor(extensionDir, command.name);
    if (entry) entryPoints.push({ in: entry, out: command.name });
    else skipped.push({ name: command.name, reason: "no source entry point in src/" });
  }
  if (!entryPoints.length) throw new Error("No command entry points found in src/");

  const outdir = path.join(extensionDir, "dist");
  fs.rmSync(outdir, { recursive: true, force: true });
  const result = await esbuild.build({
    absWorkingDir: extensionDir,
    entryPoints,
    outdir,
    bundle: true,
    platform: "node",
    format: "cjs",
    target: "node22",
    external: [...EXTERNAL, ...(manifest.external || [])],
    jsxFactory: "_jsx",
    jsxFragment: "_jsxFragment",
    loader: { ".wasm": "binary" },
    logLevel: "silent",
    plugins: [nativeAddonGuard, nativeHelperStub],
  });
  for (const warning of result.warnings) console.error(`[build] warning: ${warning.text}`);
  return { built: entryPoints.map((e) => e.out), skipped };
}

module.exports = { buildExtension, entryFor };

if (require.main === module) {
  const dir = path.resolve(process.argv[2] || ".");
  buildExtension(dir).then(
    (result) => console.log(JSON.stringify(result)),
    (error) => {
      console.error(error.message);
      process.exit(1);
    },
  );
}
