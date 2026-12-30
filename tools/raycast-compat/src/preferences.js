"use strict";

// Raycast preferences: declared per extension and per command in the
// manifest, read synchronously through getPreferenceValues(). The host loads
// them before mounting a command. Plain values live in the support folder;
// `password` preferences go to Tabame's secret storage (Windows Credential
// Manager on Windows) through the `storage` command.

const fs = require("fs");
const path = require("path");
const protocol = require("./protocol");
const runtime = require("./runtime");

const file = () => path.join(runtime.supportDir, "preferences.json");

function readPlain() {
  try {
    return JSON.parse(fs.readFileSync(file(), "utf8"));
  } catch {
    return {};
  }
}

function writePlain(data) {
  fs.writeFileSync(file(), JSON.stringify(data, null, 2));
}

/** Extension preferences overlaid by the command's own (same name wins). */
function definitionsFor(command) {
  const byName = new Map();
  for (const pref of runtime.manifest.preferences || []) byName.set(pref.name, { ...pref, scope: "extension" });
  for (const pref of (command && command.preferences) || []) byName.set(pref.name, { ...pref, scope: command.name });
  return [...byName.values()];
}

function storageKey(pref) {
  return `raycast-pref:${pref.scope}:${pref.name}`;
}

function defaultValue(pref) {
  if (pref.default !== undefined) return pref.default;
  if (pref.type === "checkbox") return false;
  if (pref.type === "dropdown" && Array.isArray(pref.data) && pref.data.length) return pref.data[0].value;
  return "";
}

async function readSecret(pref) {
  try {
    const reply = await protocol.request("storage", { op: "get", key: storageKey(pref), secret: true }, 5000);
    return reply.value == null ? undefined : String(reply.value);
  } catch {
    return undefined;
  }
}

/** Resolves every preference value; returns `{values, missing}`. */
async function load(command) {
  const plain = readPlain();
  const values = {};
  const missing = [];
  for (const pref of definitionsFor(command)) {
    let value = pref.type === "password" ? await readSecret(pref) : (plain[pref.scope] || {})[pref.name];
    if (value === undefined || value === null) value = defaultValue(pref);
    if (pref.type === "checkbox") value = value === true || value === "true";
    values[pref.name] = value;
    if (pref.required && (value === "" || value === undefined)) missing.push(pref);
  }
  return { values, missing };
}

function formFields(command, current) {
  return definitionsFor(command).map((pref) => {
    const field = {
      id: pref.name,
      label: pref.title || pref.name,
      required: !!pref.required,
    };
    if (pref.description) field.description = pref.description;
    if (pref.placeholder) field.placeholder = pref.placeholder;
    switch (pref.type) {
      case "password":
        field.type = "password";
        break;
      case "checkbox":
        field.type = "checkbox";
        if (pref.label) field.label = pref.title ? `${pref.title}: ${pref.label}` : pref.label;
        field.required = false;
        break;
      case "dropdown":
        field.type = "dropdown";
        field.options = (pref.data || []).map((d) => ({ value: String(d.value), label: d.title || String(d.value) }));
        break;
      case "file":
        field.type = "filepicker";
        break;
      case "directory":
        field.type = "folderpicker";
        break;
      case "appPicker":
        field.type = "apppicker";
        break;
      default:
        field.type = "text";
    }
    const value = current[pref.name];
    if (value !== undefined && value !== "") field.value = value;
    return field;
  });
}

function save(command, values) {
  const plain = readPlain();
  for (const pref of definitionsFor(command)) {
    if (!(pref.name in values)) continue;
    const value = values[pref.name];
    if (pref.type === "password") {
      protocol.command("storage", { op: "set", key: storageKey(pref), value: String(value ?? ""), secret: true });
    } else {
      plain[pref.scope] = plain[pref.scope] || {};
      plain[pref.scope][pref.name] = value;
    }
  }
  writePlain(plain);
}

module.exports = { definitionsFor, load, formFields, save };
