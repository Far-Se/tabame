"use strict";

// Translates the mounted Raycast host tree into a Tabame render frame, plus a
// dispatch table that maps the ids in that frame back to live host nodes.
// Nodes keep their latest props, so handlers always see the newest closures.

const fs = require("fs");
const path = require("path");
const runtime = require("./runtime");
const protocol = require("./protocol");
const { image, color } = require("./api/images");

const MAX_ITEMS = 400; // host-side paging for very large lists
const nodeState = new WeakMap();

function stateOf(node) {
  let state = nodeState.get(node);
  if (!state) nodeState.set(node, (state = {}));
  return state;
}

// ---------------------------------------------------------------- tree helpers

function kids(node) {
  return node ? node.children.filter((c) => !c.hidden && c.type !== "slot" && c.type !== "#text") : [];
}

function slot(node, name) {
  const found = node && node.children.find((c) => c.type === "slot" && c.props.name === name && !c.hidden);
  return found ? kids(found) : [];
}

function str(value) {
  if (value == null || value === false) return "";
  if (typeof value === "object" && !(value instanceof Date)) return str(value.value);
  return String(value);
}

const VIEW_TYPES = new Set(["List", "Grid", "Detail", "Form", "MenuBarExtra"]);

function topScreen(container) {
  const screens = container.children.filter((c) => c.type === "ray-screen" && !c.hidden);
  return screens[screens.length - 1];
}

function viewOf(screen) {
  return kids(screen).find((c) => VIEW_TYPES.has(c.type));
}

// ---------------------------------------------------------------- actions

const ACTION_DEFAULTS = {
  "Action.CopyToClipboard": ["Copy to Clipboard", "copy"],
  "Action.Paste": ["Paste", "paste"],
  "Action.OpenInBrowser": ["Open in Browser", "globe"],
  "Action.Open": ["Open", "open"],
  "Action.OpenWith": ["Open With…", "open"],
  "Action.ShowInFinder": ["Show in File Explorer", "folder"],
  "Action.Trash": ["Move to Recycle Bin", "trash"],
  "Action.SubmitForm": ["Submit", "check"],
  "Action.Push": ["Open", "open"],
  "Action.CreateQuicklink": ["Create Quicklink", "link"],
  "Action.CreateSnippet": ["Create Snippet", "note"],
  "Action.ToggleQuickLook": ["Quick Look", "search"],
  "Action.PickDate": ["Pick Date", "calendar"],
  "Action.InstallMCPServer": ["Install MCP Server", "plugin"],
  "ActionPanel.Submenu": ["More", "menu"],
};

function collectActions(nodes, out = []) {
  for (const node of nodes) {
    if (node.type === "ActionPanel" || node.type === "ActionPanel.Section") collectActions(kids(node), out);
    else if (node.type === "ActionPanel.Submenu") out.push({ node, submenu: collectActions(kids(node), []) });
    else if (node.type === "Action" || node.type.startsWith("Action.")) out.push({ node });
  }
  return out;
}

function actionTitle(node) {
  const title = str(node.props.title);
  if (title) return title;
  if (node.type === "Action.Open" && node.props.application) return `Open in ${str(node.props.application.name || node.props.application)}`;
  return (ACTION_DEFAULTS[node.type] || ["Run Action"])[0];
}

const KEY_NAMES = {
  ".": "period", ",": "comma", "/": "slash", "-": "minus", "=": "equal",
  return: "enter", enter: "enter", space: "space", tab: null, escape: null,
  delete: "delete", deleteForward: "delete", backspace: "backspace",
  arrowUp: "up", arrowDown: "down", arrowLeft: "left", arrowRight: "right", home: "home", end: "end",
};

/** Raycast Keyboard.Shortcut → Tabame `ctrl+shift+x` (Ctrl/Alt required). */
function shortcut(value) {
  if (!value) return undefined;
  const spec = value.Windows || value.windows || (value.modifiers ? value : null);
  if (!spec || !spec.key) return undefined;
  const mods = new Set();
  for (const modifier of spec.modifiers || []) {
    if (modifier === "cmd" || modifier === "ctrl") mods.add("ctrl");
    else if (modifier === "opt" || modifier === "alt") mods.add("alt");
    else if (modifier === "shift") mods.add("shift");
  }
  let key = Object.prototype.hasOwnProperty.call(KEY_NAMES, spec.key) ? KEY_NAMES[spec.key] : spec.key.toLowerCase();
  if (!key || !(/^[a-z0-9]$/.test(key) || /^f([1-9]|1[0-2])$/.test(key) || Object.values(KEY_NAMES).includes(key))) return undefined;
  if (!mods.has("ctrl") && !mods.has("alt")) return undefined;
  return [...["ctrl", "alt", "shift"].filter((m) => mods.has(m)), key].join("+");
}

/** Builds Tabame action JSON; `prefix` keeps ids unique between item/frame/empty actions. */
function actionsJson(entries, prefix = "a") {
  const used = new Set();
  return entries.map((entry, index) => {
    const { node } = entry;
    const props = node.props;
    const json = {
      id: `${prefix}${index}`,
      title: actionTitle(node),
      icon: image(props.icon) || (ACTION_DEFAULTS[node.type] || [null, "run"])[1],
    };
    // Raycast binds the second action to ⌘↵; Tabame's equivalent is Ctrl+Enter.
    const keys = shortcut(props.shortcut) || (index === 1 ? "ctrl+enter" : undefined);
    if (keys && !used.has(keys)) {
      used.add(keys);
      json.shortcut = keys;
    }
    if (props.style === "destructive") json.destructive = true;
    if (entry.submenu) {
      json.parameters = [
        {
          id: "choice",
          type: "dropdown",
          label: json.title,
          required: true,
          options: entry.submenu.map((child, i) => ({ value: String(i), label: actionTitle(child.node) })),
        },
      ];
    } else if (node.type === "Action.PickDate") {
      json.parameters = [{ id: "date", type: props.type === "date_time" ? "datetime" : "date", label: json.title, required: true }];
    }
    return json;
  });
}

// ---------------------------------------------------------------- accessories & metadata

function relativeDate(value) {
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime())) return String(value);
  const seconds = Math.round((Date.now() - date.getTime()) / 1000);
  const abs = Math.abs(seconds);
  const units = [
    [60, "s", 1],
    [3600, "m", 60],
    [86400, "h", 3600],
    [604800, "d", 86400],
    [2629800, "w", 604800],
    [31557600, "mo", 2629800],
    [Infinity, "y", 31557600],
  ];
  if (abs < 45) return "now";
  for (const [limit, label, size] of units) {
    if (abs < limit) {
      const n = Math.round(abs / size);
      return seconds >= 0 ? `${n}${label}` : `in ${n}${label}`;
    }
  }
  return date.toLocaleDateString(runtime.locale);
}

function accessory(value) {
  if (!value) return undefined;
  let text = value.tag ?? value.text ?? value.date;
  let tint;
  if (text && typeof text === "object" && !(text instanceof Date)) {
    tint = text.color;
    text = text.value;
  }
  if (text instanceof Date || (value.date && value.tag == null && value.text == null && text != null)) text = relativeDate(text);
  const out = {};
  if (text != null && text !== "") out.text = String(text);
  const icon = image(value.icon);
  // A generic fallback glyph in a chip is noise; keep the text only.
  if (icon && icon !== "extension") out.icon = icon;
  const hex = color(tint);
  if (hex) out.color = hex;
  if (!out.text && !out.icon) return undefined;
  if (!out.text) out.text = "";
  return out;
}

function metadataRows(nodes) {
  const metadata = nodes.find((n) => n.type.endsWith(".Metadata"));
  if (!metadata) return [];
  const rows = [];
  for (const node of kids(metadata)) {
    const props = node.props;
    const kind = node.type.split(".").pop();
    if (kind === "Separator") rows.push({ separator: true });
    else if (kind === "Link") rows.push({ label: str(props.title), text: str(props.text) || str(props.target), url: str(props.target) });
    else if (kind === "Label") {
      const row = { label: str(props.title), text: str(props.text) };
      const icon = image(props.icon);
      if (icon) row.icon = icon;
      const hex = color(props.text && props.text.color);
      if (hex) row.color = hex;
      rows.push(row);
    } else if (kind === "TagList") {
      const tags = kids(node);
      const row = { label: str(props.title), text: tags.map((t) => str(t.props.text)).filter(Boolean).join(" · ") };
      const hex = tags[0] && color(tags[0].props.color);
      if (hex) row.color = hex;
      rows.push(row);
    }
  }
  return rows;
}

// ---------------------------------------------------------------- search & dropdowns

/**
 * Raycast-style built-in filtering over title + keywords. Returns a score
 * (0 = no match): word-start hits beat substring hits beat fuzzy hits.
 */
function matchScore(searchText, title, keywords) {
  const query = searchText.trim().toLowerCase();
  if (!query) return 1;
  const lowerTitle = title.toLowerCase();
  const haystack = [lowerTitle, ...(keywords || []).map((k) => String(k).toLowerCase())].join(" ");
  let score = 0;
  for (const token of query.split(/\s+/)) {
    const at = haystack.indexOf(token);
    if (at >= 0) score += at === 0 || /[\s\-_/.:([]/.test(haystack[at - 1]) ? 3 : 2;
    else if (fuzzy(token, lowerTitle)) score += 1;
    else return 0;
  }
  return score;
}

function matches(searchText, title, keywords) {
  return matchScore(searchText, title, keywords) > 0;
}

function fuzzy(token, text) {
  let i = 0;
  for (const ch of text) if (ch === token[i] && ++i === token.length) return true;
  return false;
}

/** Filters and ranks entries; sections stay grouped unless the list allows reordering them. */
function filterEntries(entries, searchText, keepSectionOrder) {
  if (!searchText.trim()) return entries;
  const scored = entries
    .map((e) => ({ e, score: matchScore(searchText, str(e.node.props.title), e.node.props.keywords) }))
    .filter((s) => s.score > 0);
  const sections = new Map();
  for (const s of scored) {
    const key = s.e.section || "";
    if (!sections.has(key)) sections.set(key, { best: 0, order: sections.size, items: [] });
    const group = sections.get(key);
    group.items.push(s);
    group.best = Math.max(group.best, s.score);
  }
  const groups = [...sections.values()];
  if (!keepSectionOrder) groups.sort((a, b) => b.best - a.best || a.order - b.order);
  return groups.flatMap((g) => g.items.sort((a, b) => b.score - a.score || a.e.index - b.e.index).map((s) => s.e));
}

const dropdownStore = {
  file: () => path.join(runtime.supportDir, "dropdowns.json"),
  read() {
    try {
      return JSON.parse(fs.readFileSync(this.file(), "utf8"));
    } catch {
      return {};
    }
  },
  write(key, value) {
    const data = this.read();
    data[key] = value;
    fs.writeFileSync(this.file(), JSON.stringify(data));
  },
};

function dropdownOptions(node) {
  const options = [];
  const visit = (nodes) => {
    for (const child of nodes) {
      if (child.type.endsWith("Dropdown.Section")) visit(kids(child));
      else if (child.type.endsWith("Dropdown.Item")) {
        const option = { value: String(child.props.value), label: str(child.props.title) || String(child.props.value) };
        const icon = image(child.props.icon);
        if (icon && /^[a-z_]+$/.test(icon)) option.icon = icon;
        options.push(option);
      }
    }
  };
  visit(kids(node));
  return options;
}

/** The searchBarAccessory dropdown, including Raycast's initial onChange. */
function dropdownControl(node, dispatch) {
  const options = dropdownOptions(node);
  if (!options.length) return undefined;
  const props = node.props;
  const state = stateOf(node);
  const storeKey = `${runtime.command ? runtime.command.name : ""}:${props.id || "searchBarAccessory"}`;
  if (state.value === undefined) {
    const stored = props.storeValue ? dropdownStore.read()[storeKey] : undefined;
    const candidates = [props.value, stored, props.defaultValue, options[0].value].map((v) => (v == null ? v : String(v)));
    state.value = candidates.find((v) => v != null && options.some((o) => o.value === v)) ?? options[0].value;
    const initial = state.value;
    // Raycast reports the initial selection through onChange.
    setImmediate(() => props.onChange && node.props.onChange(initial));
  }
  const value = props.value != null ? String(props.value) : state.value;
  dispatch.toolbar = (id, next) => {
    if (id !== "dropdown" || next == null) return;
    state.value = String(next);
    if (node.props.storeValue) dropdownStore.write(storeKey, state.value);
    if (node.props.onChange) node.props.onChange(state.value);
  };
  return { scope: { id: "dropdown", label: str(props.tooltip) || str(props.placeholder), value, options } };
}

/** A controlled `searchText` prop changed by the extension → push to Tabame. */
function syncControlledSearch(view) {
  const state = stateOf(view);
  const value = view.props.searchText;
  if (value === undefined || value === state.lastSearchTextProp) return;
  state.lastSearchTextProp = value;
  const depth = runtime.searchTexts.length - 1;
  if (runtime.searchTexts[depth] !== value) {
    runtime.searchTexts[depth] = value;
    protocol.command("setQuery", { text: value });
  }
}

// ---------------------------------------------------------------- views

function commonFrame(view, dispatch, frame) {
  const props = view.props;
  frame.placeholder = str(props.searchBarPlaceholder) || (view.type === "Form" ? undefined : "Search…");
  if (props.isLoading) frame.loading = true;
  const accessoryNode = slot(view, "searchBarAccessory").find((n) => n.type.endsWith(".Dropdown"));
  if (accessoryNode) {
    const toolbar = dropdownControl(accessoryNode, dispatch);
    if (toolbar) frame.toolbar = toolbar;
  }
  dispatch.view = view;
}

function itemPage(view, dispatch, frame, itemType, sectionType) {
  const props = view.props;
  const searchText = runtime.searchTexts[runtime.searchTexts.length - 1] || "";
  const filtering =
    props.filtering === undefined ? typeof props.onSearchTextChange !== "function" : props.filtering !== false;

  const entries = [];
  const visit = (nodes, section) => {
    for (const node of nodes) {
      if (node.type === sectionType) visit(kids(node), str(node.props.title));
      else if (node.type === itemType) entries.push({ node, section, index: entries.length });
    }
  };
  visit(kids(view), undefined);

  const keepSectionOrder = !!(props.filtering && props.filtering.keepSectionOrder);
  const visible = filtering ? filterEntries(entries, searchText, keepSectionOrder) : entries;
  const state = stateOf(view);
  state.limit = state.limit || MAX_ITEMS;
  const shown = visible.slice(0, state.limit);
  const hostPaged = visible.length > shown.length;

  const ids = new Set();
  const items = shown.map((entry) => {
    const p = entry.node.props;
    let id = p.id != null ? String(p.id) : `i${entry.index}`;
    if (ids.has(id)) id = `${id}#${entry.index}`;
    ids.add(id);
    const actionEntries = collectActions(slot(entry.node, "actions"));
    dispatch.items.set(id, { node: entry.node, actions: actionEntries });
    return { id, entry, actionEntries };
  });

  const pagination = props.pagination;
  frame.hasMore = hostPaged || !!(pagination && pagination.hasMore);
  dispatch.loadMore = () => {
    if (hostPaged) {
      state.limit += MAX_ITEMS;
      runtime.scheduleEmit();
    } else if (pagination && pagination.onLoadMore) pagination.onLoadMore();
  };

  if (typeof props.onSelectionChange === "function") dispatch.select = (id) => props.onSelectionChange(id || null);
  if (props.selectedItemId != null && props.selectedItemId !== state.lastSelected) {
    state.lastSelected = props.selectedItemId;
    frame.selectId = String(props.selectedItemId);
  }

  const empty = kids(view).find((n) => n.type.endsWith(".EmptyView"));
  if (!items.length) {
    const emptyActions = collectActions(slot(empty, "actions").length ? slot(empty, "actions") : slot(view, "actions"));
    dispatch.frameActions = emptyActions;
    if (empty) {
      frame.empty = { title: str(empty.props.title) || "No Results", hint: str(empty.props.description) || undefined };
      const icon = image(empty.props.icon);
      if (icon) frame.empty.icon = icon;
      if (emptyActions.length) frame.empty.action = { id: "f0", title: actionTitle(emptyActions[0].node) };
    } else if (!props.isLoading) {
      frame.emptyText = searchText ? "No Results" : "Nothing here yet";
    }
    frame.actions = actionsJson(emptyActions, "f");
  }
  return items;
}

function listFrame(view, dispatch) {
  const frame = { view: "list" };
  commonFrame(view, dispatch, frame);
  const items = itemPage(view, dispatch, frame, "List.Item", "List.Section");
  if (view.props.isShowingDetail) frame.preview = { enabled: true, resizable: true };
  frame.items = items.map(({ id, entry, actionEntries }) => {
    const p = entry.node.props;
    const item = { id, title: str(p.title) };
    const subtitle = str(p.subtitle);
    if (subtitle) item.subtitle = subtitle;
    const icon = image(p.icon);
    if (icon) item.icon = icon;
    if (entry.section) item.section = entry.section;
    const accessories = (p.accessories || []).map(accessory).filter(Boolean);
    if (accessories.length) item.accessories = accessories;
    if (actionEntries.length) item.actions = actionsJson(actionEntries);
    if (view.props.isShowingDetail) {
      const detail = slot(entry.node, "detail").find((n) => n.type === "List.Item.Detail");
      if (detail) {
        item.preview = {};
        if (detail.props.markdown) item.preview.markdown = String(detail.props.markdown);
        const metadata = metadataRows(slot(detail, "metadata"));
        if (metadata.length) item.preview.metadata = metadata;
      }
    }
    return item;
  });
  return frame;
}

function aspectRatio(value) {
  if (!value) return 1;
  const [a, b] = String(value).split("/").map(Number);
  return b ? a / b : a || 1;
}

function gridFrame(view, dispatch) {
  const props = view.props;
  const frame = {};
  commonFrame(view, dispatch, frame);
  const items = itemPage(view, dispatch, frame, "Grid.Item", "Grid.Section");
  const columns = Math.max(2, Math.min(8, props.columns || { small: 8, medium: 5, large: 3 }[props.itemSize] || 5));
  const ratio = aspectRatio(props.aspectRatio);
  const rendered = items.map(({ id, entry, actionEntries }) => {
    const p = entry.node.props;
    const content = p.content;
    const item = { id, title: str(p.title) };
    const subtitle = str(p.subtitle);
    if (subtitle) item.subtitle = subtitle;
    if (content && typeof content === "object" && content.color) item.tileColor = color(content.color);
    else {
      const icon = image(content);
      if (icon) item.icon = icon;
    }
    if (entry.section) item.section = entry.section;
    if (actionEntries.length) item.actions = actionsJson(actionEntries);
    return item;
  });
  // Photo-like grids read better in Tabame's gallery view.
  const media = rendered.length > 0 && rendered.every((i) => i.icon && /^(https?:|file:|data:image\/(?!svg))/.test(i.icon));
  if (media) {
    frame.view = "gallery";
    frame.gallery = { columns, aspectRatio: Math.max(0.5, Math.min(2.5, ratio)), fit: props.fit === "fill" ? "cover" : "contain", showLabels: rendered.some((i) => i.title) };
    frame.items = rendered.map(({ icon, ...rest }) => ({ ...rest, media: { url: icon, type: "image" } }));
  } else {
    frame.view = "grid";
    frame.grid = { columns, aspectRatio: ratio };
    frame.items = rendered;
  }
  return frame;
}

function detailFrame(view, dispatch) {
  const props = view.props;
  const frame = { view: "detail", detail: { markdown: str(props.markdown) } };
  dispatch.view = view;
  if (props.isLoading && !props.markdown) frame.loading = true;
  const metadata = metadataRows(slot(view, "metadata"));
  if (metadata.length) frame.detail.metadata = metadata;
  dispatch.frameActions = collectActions(slot(view, "actions"));
  frame.actions = actionsJson(dispatch.frameActions, "f");
  return frame;
}

// ---------------------------------------------------------------- form

const formStore = {
  file: () => path.join(runtime.supportDir, "form-values.json"),
  read() {
    try {
      return JSON.parse(fs.readFileSync(this.file(), "utf8"));
    } catch {
      return {};
    }
  },
  write(data) {
    fs.writeFileSync(this.file(), JSON.stringify(data));
  },
};

function isoValue(date, withTime) {
  if (!(date instanceof Date) || Number.isNaN(date.getTime())) return undefined;
  const pad = (n) => String(n).padStart(2, "0");
  const day = `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
  return withTime ? `${day}T${pad(date.getHours())}:${pad(date.getMinutes())}` : day;
}

const FIELD_TYPES = {
  "Form.TextField": "text",
  "Form.PasswordField": "password",
  "Form.TextArea": "textarea",
  "Form.Checkbox": "checkbox",
  "Form.DatePicker": "date",
  "Form.Dropdown": "dropdown",
  "Form.TagPicker": "multiselect",
  "Form.FilePicker": "filepicker",
};

function fieldJson(node, section, stored) {
  const p = node.props;
  const field = { id: String(p.id), type: FIELD_TYPES[node.type], label: str(p.title) };
  if (section) field.section = section;
  if (p.placeholder) field.placeholder = String(p.placeholder);
  if (p.info) field.description = String(p.info);
  if (p.error) field.error = String(p.error);
  if (typeof p.onChange === "function") field.watch = true;
  let value = p.value !== undefined ? p.value : p.defaultValue !== undefined ? p.defaultValue : p.storeValue ? stored[p.id] : undefined;

  switch (node.type) {
    case "Form.Checkbox":
      if (!field.label) field.label = str(p.label);
      else if (p.label) field.description = String(p.label);
      value = !!value;
      break;
    case "Form.DatePicker": {
      const withTime = p.type !== "date";
      field.type = withTime ? "datetime" : "date";
      value = isoValue(value instanceof Date ? value : value ? new Date(value) : undefined, withTime);
      break;
    }
    case "Form.Dropdown":
      field.options = dropdownOptions(node).map(({ value: v, label }) => ({ value: v, label }));
      if (value == null && field.options.length) value = field.options[0].value;
      break;
    case "Form.TagPicker":
      field.options = kids(node)
        .filter((n) => n.type === "Form.TagPicker.Item")
        .map((n) => ({ value: String(n.props.value), label: str(n.props.title) || String(n.props.value) }));
      break;
    case "Form.FilePicker":
      if (p.canChooseDirectories && p.canChooseFiles === false) field.type = "folderpicker";
      if (p.allowMultipleSelection !== false) field.multiple = true;
      break;
    case "Form.TextArea":
      field.rows = 4;
      break;
  }
  if (value !== undefined && value !== null) field.value = value;
  return field;
}

function convertFormValue(node, raw) {
  switch (node.type) {
    case "Form.Checkbox":
      return !!raw;
    case "Form.DatePicker":
      return raw ? new Date(raw) : null;
    case "Form.TagPicker":
    case "Form.FilePicker":
      return Array.isArray(raw) ? raw.map(String) : raw ? [String(raw)] : [];
    default:
      return raw == null ? "" : raw;
  }
}

function formFrame(view, dispatch) {
  const props = view.props;
  const commandName = runtime.command ? runtime.command.name : "";
  const stored = formStore.read()[commandName] || {};
  const fields = [];
  const fieldNodes = new Map();
  const sections = [];
  let section;
  for (const node of kids(view)) {
    if (node.type === "Form.Separator") {
      section = `s${sections.length}`;
      sections.push({ id: section });
    } else if (node.type === "Form.Description") {
      section = `s${sections.length}`;
      sections.push({ id: section, title: str(node.props.title), description: str(node.props.text) });
    } else if (FIELD_TYPES[node.type] && node.props.id != null) {
      fields.push(fieldJson(node, section, stored));
      fieldNodes.set(String(node.props.id), node);
    }
  }

  const actions = collectActions(slot(view, "actions"));
  const submits = actions.filter((a) => a.node.type === "Action.SubmitForm");
  const primary = submits[0] || actions[0];
  const others = actions.filter((a) => a !== primary && !submits.includes(a));

  const frame = { view: "form", form: { title: str(props.navigationTitle) || (runtime.command && runtime.command.title) || "", fields } };
  if (sections.length) frame.form.sections = [{ id: "main" }, ...sections];
  if (submits.length > 1) frame.form.buttons = submits.map((a, i) => ({ id: `b${i}`, label: actionTitle(a.node), destructive: a.node.props.style === "destructive" }));
  else if (primary) frame.form.submitLabel = actionTitle(primary.node);
  if (props.isLoading) frame.loading = true;

  const collect = (values) => {
    const out = {};
    for (const [id, node] of fieldNodes) out[id] = convertFormValue(node, values[id]);
    return out;
  };

  dispatch.view = view;
  dispatch.frameActions = others;
  frame.actions = actionsJson(others, "f");
  dispatch.submit = (values, button) => {
    const converted = collect(values || {});
    const remembered = { ...stored };
    for (const [id, node] of fieldNodes) if (node.props.storeValue) remembered[id] = values[id];
    formStore.write({ ...formStore.read(), [commandName]: remembered });
    const chosen = button && /^b\d+$/.test(button) ? submits[Number(button.slice(1))] : primary;
    return chosen ? { entry: chosen, values: converted } : null;
  };
  dispatch.change = (id, values) => {
    const node = fieldNodes.get(id);
    if (node && typeof node.props.onChange === "function") node.props.onChange(convertFormValue(node, (values || {})[id]));
  };
  return frame;
}

// ---------------------------------------------------------------- menu bar (rendered as a list)

function menuBarFrame(view, dispatch) {
  const props = view.props;
  const frame = { view: "list", placeholder: `Search ${str(props.title) || str(props.tooltip) || "menu"}…` };
  if (props.isLoading) frame.loading = true;
  const searchText = runtime.searchTexts[runtime.searchTexts.length - 1] || "";
  const items = [];
  const visit = (nodes, section) => {
    for (const node of nodes) {
      if (node.type === "MenuBarExtra.Section" || node.type === "MenuBarExtra.Submenu") visit(kids(node), str(node.props.title) || section);
      else if (node.type === "MenuBarExtra.Item") {
        const p = node.props;
        if (!matches(searchText, str(p.title), [])) continue;
        const id = `m${items.length}`;
        const item = { id, title: str(p.title) };
        if (p.subtitle) item.subtitle = str(p.subtitle);
        const icon = image(p.icon);
        if (icon) item.icon = icon;
        if (section) item.section = section;
        if (p.tooltip) item.accessories = [{ text: str(p.tooltip) }];
        const entries = typeof p.onAction === "function" ? [{ node, menuItem: true }] : [];
        if (entries.length) item.actions = [{ id: "a0", title: "Run", icon: "play" }];
        dispatch.items.set(id, { node, actions: entries });
        items.push(item);
      }
    }
  };
  visit(kids(view), undefined);
  frame.items = items;
  if (!items.length && !props.isLoading) frame.emptyText = str(props.title) || "Nothing in this menu";
  dispatch.view = view;
  return frame;
}

// ---------------------------------------------------------------- entry

function translate(container) {
  const dispatch = { items: new Map(), frameActions: [] };
  const screen = topScreen(container);
  const view = screen && viewOf(screen);
  if (!view) return { frame: { view: "list", loading: true, items: [] }, dispatch };
  if (view.props.searchText !== undefined) syncControlledSearch(view);
  let frame;
  if (view.type === "List") frame = listFrame(view, dispatch);
  else if (view.type === "Grid") frame = gridFrame(view, dispatch);
  else if (view.type === "Detail") frame = detailFrame(view, dispatch);
  else if (view.type === "Form") frame = formFrame(view, dispatch);
  else frame = menuBarFrame(view, dispatch);
  const title = str(view.props.navigationTitle);
  const depth = screen.props.index + 1;
  frame.page = { id: `raycast:${runtime.command ? runtime.command.name : ""}:${depth}`, history: "none", preserveState: true };
  if (title) frame.page.title = title;
  return { frame, dispatch, depth };
}

module.exports = { translate, collectActions, actionsJson, actionTitle, str };
