"use strict";

// The object an extension receives from `require("@raycast/api")`.

const React = require("react");
const components = require("./components");
const functions = require("./functions");
const images = require("./images");
const runtime = require("../runtime");

// Keyboard.Shortcut.Common, written in Raycast's cross-platform form. The
// frame translator picks the `Windows` variant and maps cmd → ctrl.
const common = (macOS, windows) => ({ macOS, Windows: windows });
const mod = (modifiers, key) => ({ modifiers, key });
const Keyboard = {
  Shortcut: {
    Common: {
      Copy: common(mod(["cmd", "shift"], "c"), mod(["ctrl", "shift"], "c")),
      CopyDeeplink: common(mod(["cmd", "shift"], "c"), mod(["ctrl", "shift"], "c")),
      CopyName: common(mod(["cmd", "shift"], "."), mod(["ctrl", "alt"], "c")),
      CopyPath: common(mod(["cmd", "shift"], ","), mod(["alt", "shift"], "c")),
      Save: common(mod(["cmd"], "s"), mod(["ctrl"], "s")),
      Duplicate: common(mod(["cmd"], "d"), mod(["ctrl", "shift"], "s")),
      Edit: common(mod(["cmd"], "e"), mod(["ctrl"], "e")),
      MoveDown: common(mod(["cmd", "shift"], "arrowDown"), mod(["ctrl", "shift"], "arrowDown")),
      MoveUp: common(mod(["cmd", "shift"], "arrowUp"), mod(["ctrl", "shift"], "arrowUp")),
      New: common(mod(["cmd"], "n"), mod(["ctrl"], "n")),
      Open: common(mod(["cmd"], "o"), mod(["ctrl"], "o")),
      OpenWith: common(mod(["cmd", "shift"], "o"), mod(["ctrl", "shift"], "o")),
      Pin: common(mod(["cmd", "shift"], "p"), mod(["ctrl", "shift"], "p")),
      Refresh: common(mod(["cmd"], "r"), mod(["ctrl"], "r")),
      Remove: common(mod(["ctrl"], "x"), mod(["ctrl"], "d")),
      RemoveAll: common(mod(["ctrl", "shift"], "x"), mod(["ctrl", "shift"], "d")),
      ToggleQuickLook: common(mod(["cmd"], "y"), mod(["ctrl"], "y")),
    },
  },
};

/** Pre-1.0 extensions called `render(<Command />)` instead of exporting it. */
function render(element) {
  runtime.legacyRenderElement = element;
  if (runtime.onLegacyRender) runtime.onLegacyRender(element);
}

const api = {
  ...components,
  ...functions,
  Icon: images.Icon,
  Color: images.Color,
  Image: images.Image,
  ImageMask: images.Image.Mask,
  Keyboard,
  render,
  useId: React.useId,
  useActionPanel: () => ({ update() {}, unregister() {} }),
  get preferences() {
    return functions.getPreferenceValues();
  },
  Tool: {},
  Widget: {},
  // Deprecated aliases still found in older extensions.
  ActionPanelItem: components.Action,
  ActionPanelSection: components.ActionPanel.Section,
  ActionPanelSubmenu: components.ActionPanel.Submenu,
  CopyToClipboardAction: components.Action.CopyToClipboard,
  OpenAction: components.Action.Open,
  OpenInBrowserAction: components.Action.OpenInBrowser,
  OpenWithAction: components.Action.OpenWith,
  PasteAction: components.Action.Paste,
  PushAction: components.Action.Push,
  ShowInFinderAction: components.Action.ShowInFinder,
  SubmitFormAction: components.Action.SubmitForm,
  TrashAction: components.Action.Trash,
  ListItem: components.List.Item,
  ListSection: components.List.Section,
  FormTextField: components.Form.TextField,
  FormTextArea: components.Form.TextArea,
  FormCheckbox: components.Form.Checkbox,
  FormDatePicker: components.Form.DatePicker,
  FormDropdown: components.Form.Dropdown,
  FormDropdownItem: components.Form.Dropdown.Item,
  FormDropdownSection: components.Form.Dropdown.Section,
  FormTagPicker: components.Form.TagPicker,
  FormTagPickerItem: components.Form.TagPicker.Item,
  FormSeparator: components.Form.Separator,
};

api.default = api;
module.exports = api;
