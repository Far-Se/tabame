#!/usr/bin/env node
"use strict";

// tabame-raycast: install Raycast extensions from github.com/raycast/extensions
// as Tabame launcher plugins.
//
//   node cli.js info <extension>
//   node cli.js install <extension> [--plugins-dir <dir>] [--force]
//   node cli.js build <extension-folder>
//
// The monorepo is ~21 GB with 4,000+ extensions, so nothing is cloned: one
// API call pins the commit, one lists the extension's files, and the files
// come from raw.githubusercontent.com (not counted against the API limit).
// Set GITHUB_TOKEN to raise the API limit from 60 to 5,000 requests/hour.

const fs = require("fs");
const os = require("os");
const path = require("path");
const { spawnSync } = require("child_process");
const { pathToFileURL } = require("url");
const { buildExtension } = require("./build");

const REPO = "raycast/extensions";
const USER_AGENT = "tabame-raycast-compat";
const SKIP = [/^metadata\//, /^media\//, /^\.github\//, /^node_modules\//, /^dist\//, /(^|\/)\.DS_Store$/];
const MAX_BYTES = 60 * 1024 * 1024;

function log(message) {
  process.stderr.write(`${message}\n`);
}

function apiHeaders(extra = {}) {
  const headers = { "User-Agent": USER_AGENT, Accept: "application/vnd.github+json", ...extra };
  if (process.env.GITHUB_TOKEN) headers.Authorization = `Bearer ${process.env.GITHUB_TOKEN}`;
  return headers;
}

async function github(pathname, headers) {
  const response = await fetch(`https://api.github.com${pathname}`, { headers: apiHeaders(headers) });
  if (response.status === 404) return null;
  if (response.status === 403 || response.status === 429) {
    const reset = response.headers.get("x-ratelimit-reset");
    const when = reset ? new Date(Number(reset) * 1000).toLocaleTimeString() : "later";
    throw new Error(`GitHub API rate limit reached; try again after ${when} or set GITHUB_TOKEN`);
  }
  if (!response.ok) throw new Error(`GitHub API ${pathname} → HTTP ${response.status}`);
  return headers && headers.Accept === "application/vnd.github.sha" ? (await response.text()).trim() : response.json();
}

async function raw(commit, file) {
  const url = `https://raw.githubusercontent.com/${REPO}/${commit}/${file.split("/").map(encodeURIComponent).join("/")}`;
  for (let attempt = 0; attempt < 3; attempt++) {
    const response = await fetch(url, { headers: { "User-Agent": USER_AGENT } });
    if (response.ok) return Buffer.from(await response.arrayBuffer());
    if (response.status === 404) throw new Error(`Missing file ${file}`);
    await new Promise((r) => setTimeout(r, 500 * (attempt + 1)));
  }
  throw new Error(`Download failed: ${file}`);
}

function validName(name) {
  if (!/^[a-z0-9][a-z0-9._-]*$/i.test(name || "")) throw new Error(`Invalid extension name: ${name}`);
  return name;
}

function safeJoin(root, relative) {
  const target = path.resolve(root, relative);
  if (!target.startsWith(path.resolve(root) + path.sep)) throw new Error(`Unsafe path in repository tree: ${relative}`);
  return target;
}

async function resolveExtension(name) {
  const commit = await github(`/repos/${REPO}/commits/main`, { Accept: "application/vnd.github.sha" });
  const tree = await github(`/repos/${REPO}/git/trees/${commit}:extensions/${encodeURIComponent(name)}?recursive=1`);
  if (!tree) throw new Error(`No extension named "${name}" in ${REPO}`);
  if (tree.truncated) throw new Error(`The file list for ${name} is too large to download`);
  const files = tree.tree.filter((entry) => entry.type === "blob" && !SKIP.some((re) => re.test(entry.path)));
  const bytes = files.reduce((sum, f) => sum + (f.size || 0), 0);
  if (bytes > MAX_BYTES) throw new Error(`${name} is ${(bytes / 1048576).toFixed(1)} MB without screenshots; refusing to download`);
  return { commit, treeSha: tree.sha, files, bytes };
}

async function download(name, resolved, destination) {
  let next = 0;
  let done = 0;
  const workers = Array.from({ length: 8 }, async () => {
    while (next < resolved.files.length) {
      const file = resolved.files[next++];
      const data = await raw(resolved.commit, `extensions/${name}/${file.path}`);
      const target = safeJoin(destination, file.path);
      fs.mkdirSync(path.dirname(target), { recursive: true });
      fs.writeFileSync(target, data);
      done++;
    }
  });
  await Promise.all(workers);
  log(`downloaded ${done} files (${(resolved.bytes / 1024).toFixed(0)} KB)`);
}

function npm(args, cwd) {
  // npm is a .cmd shim on Windows; Node requires a shell to launch it. The
  // arguments are fixed constants, never extension-controlled.
  const result = spawnSync(`npm ${args.join(" ")}`, { cwd, shell: true, encoding: "utf8" });
  if (result.status !== 0) throw new Error(`npm ${args[0]} failed:\n${(result.stderr || result.stdout || "").trim().slice(-2000)}`);
}

/**
 * Installs production dependencies without running any package scripts.
 * Store extensions must ship a package-lock.json, so `npm ci` reproduces the
 * exact versions Raycast reviewed (peer dependencies included). `@raycast/api`
 * and `react` get installed too but stay external: the host provides them.
 */
function installDependencies(extensionDir) {
  const manifest = JSON.parse(fs.readFileSync(path.join(extensionDir, "package.json"), "utf8"));
  const count = Object.keys(manifest.dependencies || {}).length;
  if (!count) return;
  const flags = ["--omit=dev", "--ignore-scripts", "--no-audit", "--no-fund", "--loglevel=error"];
  log(`installing ${count} dependencies from the lockfile (scripts disabled)…`);
  if (fs.existsSync(path.join(extensionDir, "package-lock.json"))) {
    try {
      npm(["ci", ...flags], extensionDir);
      return;
    } catch (error) {
      log(`npm ci failed, retrying with npm install: ${error.message.split("\n")[1] || ""}`);
    }
  }
  npm(["install", ...flags], extensionDir);
}

const CATEGORY_MAP = {
  "AI": "AI Tools", "AI Extensions": "AI Tools", "Applications": "System Tools", "Communication": "Communication",
  "Data": "Utilities", "Design Tools": "Media & Design", "Developer Tools": "Developer Tools", "Documentation": "Developer Tools",
  "Finance": "Finance", "Fun": "Fun & Casual", "Media": "Media & Design", "News": "Entertainment", "Other": "Utilities",
  "Productivity": "Productivity", "Security": "Utilities", "System": "System Tools", "Web": "Web & Browser",
};

function tabameManifest(manifest, name, finalDir, resolved) {
  const icon = manifest.icon ? path.join(finalDir, "extension", "assets", manifest.icon) : null;
  const today = new Date();
  return {
    id: `raycast-${name}`,
    name: manifest.title || name,
    keyword: name,
    description: manifest.description || "",
    category: CATEGORY_MAP[(manifest.categories || [])[0]] || "Utilities",
    icon: icon ? pathToFileURL(icon).href : "extension",
    runtime: "node",
    entry: "raycast-host.js",
    version: `${today.getFullYear()}.${today.getMonth() + 1}.${today.getDate()}`,
    raycast: {
      extension: name,
      author: manifest.author,
      commit: resolved.commit,
      tree: resolved.treeSha,
      platforms: manifest.platforms || ["macOS"],
      source: `https://github.com/${REPO}/tree/${resolved.commit}/extensions/${name}`,
    },
  };
}

function defaultPluginsDir() {
  if (process.platform === "win32") return path.join(process.env.LOCALAPPDATA || os.homedir(), "Tabame", "plugins");
  return path.join(os.homedir(), ".tabame", "plugins");
}

function hostBundle() {
  const bundled = path.join(__dirname, "..", "dist", "raycast-host.js");
  if (!fs.existsSync(bundled)) throw new Error("dist/raycast-host.js is missing; run `npm run build` in tools/raycast-compat first");
  return bundled;
}

async function install(name, options) {
  validName(name);
  const pluginsDir = path.resolve(options.pluginsDir || defaultPluginsDir());
  const finalDir = path.join(pluginsDir, `raycast-${name}`);
  log(`resolving ${name} in ${REPO}…`);
  const resolved = await resolveExtension(name);

  const staging = fs.mkdtempSync(path.join(os.tmpdir(), "tabame-raycast-"));
  try {
    const extensionDir = path.join(staging, "extension");
    await download(name, resolved, extensionDir);
    const manifest = JSON.parse(fs.readFileSync(path.join(extensionDir, "package.json"), "utf8"));
    const platforms = manifest.platforms || ["macOS"];
    if (!platforms.includes("Windows") && process.platform === "win32") {
      if (!options.force) throw new Error(`${name} is marked for ${platforms.join(", ")} only. Re-run with --force to try it anyway.`);
      log(`warning: ${name} is not marked as Windows-compatible`);
    }
    installDependencies(extensionDir);
    log("building commands…");
    const result = await buildExtension(extensionDir);
    for (const skip of result.skipped) log(`skipped ${skip.name}: ${skip.reason}`);
    if (!(manifest.external || []).length) fs.rmSync(path.join(extensionDir, "node_modules"), { recursive: true, force: true });

    fs.copyFileSync(hostBundle(), path.join(staging, "raycast-host.js"));
    fs.writeFileSync(path.join(staging, "plugin.json"), JSON.stringify(tabameManifest(manifest, name, finalDir, resolved), null, 2));

    // Keep user data (preferences, LocalStorage, Cache, Tabame storage) across updates.
    fs.mkdirSync(pluginsDir, { recursive: true });
    if (fs.existsSync(finalDir)) {
      for (const keep of [".support", ".tabame-store.json"]) {
        const from = path.join(finalDir, keep);
        if (fs.existsSync(from)) fs.cpSync(from, path.join(staging, keep), { recursive: true });
      }
      fs.rmSync(finalDir, { recursive: true, force: true });
    }
    fs.cpSync(staging, finalDir, { recursive: true });
    log(`installed ${manifest.title || name} → ${finalDir}`);
    return { ok: true, pluginDir: finalDir, commands: result.built, commit: resolved.commit };
  } finally {
    fs.rmSync(staging, { recursive: true, force: true });
  }
}

async function info(name) {
  validName(name);
  const data = await raw("main", `extensions/${name}/package.json`);
  const manifest = JSON.parse(data.toString("utf8"));
  return {
    name: manifest.name,
    title: manifest.title,
    description: manifest.description,
    author: manifest.author,
    platforms: manifest.platforms || ["macOS"],
    categories: manifest.categories || [],
    commands: (manifest.commands || []).map((c) => ({ name: c.name, title: c.title, mode: c.mode })),
    preferences: (manifest.preferences || []).map((p) => ({ name: p.name, type: p.type, required: !!p.required })),
    dependencies: Object.keys(manifest.dependencies || {}),
  };
}

function parseArgs(argv) {
  const positional = [];
  const options = {};
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === "--plugins-dir") options.pluginsDir = argv[++i];
    else if (argv[i] === "--force") options.force = true;
    else positional.push(argv[i]);
  }
  return { positional, options };
}

async function main() {
  const { positional, options } = parseArgs(process.argv.slice(2));
  const [command, target] = positional;
  let result;
  if (command === "install" && target) result = await install(target, options);
  else if (command === "info" && target) result = await info(target);
  else if (command === "build" && target) result = await buildExtension(path.resolve(target));
  else {
    log("usage: cli.js install <extension> [--plugins-dir <dir>] [--force] | info <extension> | build <folder>");
    process.exit(2);
  }
  process.stdout.write(JSON.stringify(result) + "\n");
}

main().catch((error) => {
  log(`error: ${error.message}`);
  process.stdout.write(JSON.stringify({ ok: false, error: error.message }) + "\n");
  process.exit(1);
});
