"use strict";

// Raycast Image/Icon/Color values → what Tabame's render frames accept.
//
// Tabame item icons are a Material icon name from a small allow-list, a hex
// swatch, a data:image URI (SVG supported), or a file:// / https:// image.
// Raycast's 563 built-in icons are mapped onto that allow-list by name; local
// assets become file:// URLs; emoji become tiny inline SVGs.

const fs = require("fs");
const path = require("path");
const { pathToFileURL } = require("url");
const runtime = require("../runtime");

const Icon = require("./raycast-icons.json");
const iconValues = new Set(Object.values(Icon));

const Color = Object.freeze({
  Blue: "raycast-blue",
  Green: "raycast-green",
  Magenta: "raycast-magenta",
  Orange: "raycast-orange",
  Purple: "raycast-purple",
  Red: "raycast-red",
  Yellow: "raycast-yellow",
  PrimaryText: "raycast-primary-text",
  SecondaryText: "raycast-secondary-text",
});

const colorHex = {
  "raycast-blue": ["#0A84FF", "#3A8DFF"],
  "raycast-green": ["#1EA14B", "#59D499"],
  "raycast-magenta": ["#D6359C", "#E967B4"],
  "raycast-orange": ["#E8730F", "#FF9F43"],
  "raycast-purple": ["#8E44D8", "#B576F2"],
  "raycast-red": ["#E5372E", "#FF6363"],
  "raycast-yellow": ["#C9A400", "#FFD54A"],
  "raycast-primary-text": ["#1B1D23", "#E8E8E8"],
  "raycast-secondary-text": ["#6B7280", "#9CA3AF"],
};

const namedCss = {
  black: "#000000", white: "#FFFFFF", red: "#FF0000", green: "#008000", blue: "#0000FF",
  yellow: "#FFFF00", orange: "#FFA500", purple: "#800080", gray: "#808080", grey: "#808080",
  pink: "#FFC0CB", brown: "#A52A2A", cyan: "#00FFFF", magenta: "#FF00FF", transparent: "#00000000",
};

/** Raycast ColorLike → `#RRGGBB` (or undefined). */
function color(value) {
  if (!value) return undefined;
  if (typeof value === "object") {
    if (value.light || value.dark) return color(runtime.isDark() ? value.dark || value.light : value.light || value.dark);
    return undefined;
  }
  const text = String(value).trim();
  if (colorHex[text]) return colorHex[text][runtime.isDark() ? 1 : 0];
  if (/^#([0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})$/i.test(text)) return text;
  const rgb = /^rgba?\((\d+)\s*,\s*(\d+)\s*,\s*(\d+)/i.exec(text);
  if (rgb) return "#" + rgb.slice(1, 4).map((n) => Number(n).toString(16).padStart(2, "0")).join("").toUpperCase();
  return namedCss[text.toLowerCase()];
}

// Tabame's icon allow-list (lib/pages/launcher/plugins/plugin_icons.dart).
const tabameIcons = new Set(
  ("search star favorite heart pin reply home settings gear folder file document link globe world cloud sun weather " +
    "moon bolt flash terminal code calculator calc clock timer calendar mail email message chat person user people image " +
    "photo music video play download upload copy content_copy clipboard paste edit pencil delete trash add plus remove " +
    "minus check close info warning error help tag label bookmark money currency cart shop chart graph database server " +
    "wifi bluetooth battery power lock unlock key shield bell flag location map translate language palette color brush " +
    "emoji grid list menu app window extension plugin refresh sync gamepad game book note run open").split(" "),
);

// Raycast icon-name tokens → Tabame names. Checked token by token, so
// "arrow-clockwise" hits "clockwise" and "magnifying-glass" hits "magnifying".
const synonyms = {
  magnifying: "search", house: "home", cog: "settings", blank: "document", text: "document", envelope: "mail",
  speech: "message", bubble: "chat", two: "people", headphones: "music", film: "video", clapper: "video",
  xmark: "close", multiply: "close", checkmark: "check", exclamation: "warning", question: "help",
  coin: "money", coins: "money", dollar: "money", bar: "chart", pie: "chart", line: "chart", stack: "database",
  hard: "database", memory: "server", desktop: "window", sidebar: "window", plug: "plugin", clockwise: "refresh",
  counterclockwise: "refresh", rotate: "refresh", repeat: "sync", game: "gamepad", sticky: "note", paper: "note",
  ne: "open", save: "download", tray: "download", eye: "search", dropper: "palette", swatch: "palette",
  wand: "bolt", rocket: "run", hammer: "settings", wrench: "settings", switch: "settings", stopwatch: "timer",
  alarm: "clock", hourglass: "timer", person: "person", people: "people", lightning: "bolt", heartbeat: "heart",
  bubbles: "chat", trash: "trash", minus: "minus", plus: "add", pencil: "edit", brush: "brush", pin: "pin",
  "map-pin": "location", compass: "map", airplane: "location", car: "location", train: "location", camera: "photo",
  microphone: "music", speaker: "music", livestream: "video", window: "window", app: "app", grid: "grid",
  terminal: "terminal", code: "code", bug: "code", box: "extension", gift: "star", crown: "star", trophy: "star",
  shopping: "cart", bag: "shop", receipt: "money", wallet: "money", bank: "money", credit: "money",
  key: "key", lock: "lock", unlock: "unlock", shield: "shield", fingerprint: "lock", bell: "bell", flag: "flag",
  tag: "tag", bookmark: "bookmark", book: "book", folder: "folder", document: "document", link: "link",
  globe: "globe", cloud: "cloud", sun: "sun", moon: "moon", calendar: "calendar", clock: "clock", image: "image",
  music: "music", video: "video", play: "play", download: "download", upload: "upload", copy: "copy",
  clipboard: "clipboard", info: "info", warning: "warning", star: "star", heart: "heart", list: "list",
  bullet: "list", menu: "menu", filter: "list", sort: "list", chart: "chart", wifi: "wifi", bluetooth: "bluetooth",
  battery: "battery", power: "power", emoji: "emoji", stars: "star", sparkles: "star",
};

function mapIconName(value) {
  const name = String(value).replace(/-16$/, "");
  if (tabameIcons.has(name)) return name;
  const tokens = name.split("-");
  for (let i = 0; i < tokens.length - 1; i++) {
    const pair = `${tokens[i]}-${tokens[i + 1]}`;
    if (synonyms[pair]) return synonyms[pair];
  }
  for (const token of tokens) {
    if (synonyms[token]) return synonyms[token];
    if (tabameIcons.has(token)) return token;
  }
  return "extension";
}

const emojiPattern = /\p{Extended_Pictographic}/u;

function emojiIcon(text) {
  const svg =
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">` +
    `<text x="32" y="50" font-size="50" text-anchor="middle">${escapeXml(text)}</text></svg>`;
  return "data:image/svg+xml;base64," + Buffer.from(svg, "utf8").toString("base64");
}

function escapeXml(text) {
  return String(text).replace(/[<>&"']/g, (c) => ({ "<": "&lt;", ">": "&gt;", "&": "&amp;", '"': "&quot;", "'": "&apos;" })[c]);
}

/** Raw `data:image/svg+xml,<svg …>` is common in extensions but not a valid URI; re-encode as base64. */
function normalizeDataUri(text) {
  const comma = text.indexOf(",");
  if (comma < 0) return undefined;
  const meta = text.slice(5, comma);
  if (/;base64$/i.test(meta)) return text;
  let payload = text.slice(comma + 1);
  try {
    payload = decodeURIComponent(payload);
  } catch {
    // Already raw text.
  }
  return `data:${meta.split(";")[0]};base64,${Buffer.from(payload, "utf8").toString("base64")}`;
}

function assetUrl(relative) {
  const absolute = path.isAbsolute(relative) ? relative : path.join(runtime.assetsDir, relative);
  if (runtime.isDark()) {
    // Raycast convention: `icon@dark.png` next to `icon.png`.
    const parsed = path.parse(absolute);
    const darkVariant = path.join(parsed.dir, `${parsed.name}@dark${parsed.ext}`);
    if (fs.existsSync(darkVariant)) return pathToFileURL(darkVariant).href;
  }
  if (fs.existsSync(absolute)) return pathToFileURL(absolute).href;
  return undefined;
}

function sourceString(source) {
  if (source == null) return undefined;
  if (typeof source === "object") {
    if (source.light || source.dark) return sourceString(runtime.isDark() ? source.dark || source.light : source.light || source.dark);
    return undefined;
  }
  const text = String(source);
  if (!text) return undefined;
  if (/^data:image\//i.test(text)) return normalizeDataUri(text);
  if (/^(https?:|file:)/i.test(text)) return text;
  if (iconValues.has(text)) return mapIconName(text);
  const asset = assetUrl(text);
  if (asset) return asset;
  if (emojiPattern.test(text) && text.length <= 16) return emojiIcon(text);
  if (/^#[0-9a-f]{3,8}$/i.test(text)) return text;
  return mapIconName(text);
}

/** Raycast Image.ImageLike → Tabame `icon` string (or undefined). */
function image(value) {
  if (value == null || value === false) return undefined;
  if (typeof value === "string") return sourceString(value);
  if (typeof value === "object") {
    if (value.fileIcon) return "file";
    if (value.source !== undefined) return sourceString(value.source) || image(value.fallback);
    if (value.light || value.dark) return sourceString(value);
    if (value.value !== undefined) return image(value.value); // Grid content {value, tooltip}
    if (value.color !== undefined) return color(value.color);
  }
  return undefined;
}

const Image = {
  Mask: Object.freeze({ Circle: "circle", RoundedRectangle: "roundedRectangle" }),
};

module.exports = { Icon, Color, Image, color, image, mapIconName };
