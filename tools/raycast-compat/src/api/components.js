"use strict";

// Raycast UI components as React host elements.
//
// Raycast passes UI through element-valued props (`actions={<Actions/>}`,
// `detail={...}`, `searchBarAccessory={...}`). Those elements are often custom
// function components with their own hooks, so they must be *mounted*, not
// inspected. Each component therefore moves such props into named `slot`
// children; the frame translator reads slots back out of the host tree.

const React = require("react");
const runtime = require("../runtime");
const protocol = require("../protocol");

const h = React.createElement;

function hostComponent(type, slotNames = []) {
  function Component(props) {
    const rest = {};
    const slots = [];
    for (const key of Object.keys(props)) {
      if (key === "children") continue;
      const value = props[key];
      if (slotNames.includes(key) && value != null && value !== false) {
        slots.push(h("slot", { key: `slot:${key}`, name: key }, value));
      } else {
        rest[key] = value;
      }
    }
    return h(type, rest, props.children, ...slots);
  }
  Component.displayName = type;
  return Component;
}

// ---------------------------------------------------------------- actions

const ActionStyle = Object.freeze({ Regular: "regular", Destructive: "destructive" });

const Action = hostComponent("Action");
Action.Style = ActionStyle;
for (const name of [
  "CopyToClipboard",
  "Open",
  "OpenInBrowser",
  "OpenWith",
  "Paste",
  "Push",
  "ShowInFinder",
  "SubmitForm",
  "Trash",
  "CreateQuicklink",
  "CreateSnippet",
  "ToggleQuickLook",
  "PickDate",
  "InstallMCPServer",
]) {
  Action[name] = hostComponent(`Action.${name}`);
}
Action.PickDate.Type = Object.freeze({ Date: "date", DateTime: "date_time" });
Action.PickDate.isFullDay = (date) =>
  date instanceof Date && date.getHours() === 0 && date.getMinutes() === 0 && date.getSeconds() === 0;

const ActionPanel = hostComponent("ActionPanel");
ActionPanel.Section = hostComponent("ActionPanel.Section");
ActionPanel.Submenu = hostComponent("ActionPanel.Submenu");

// ---------------------------------------------------------------- metadata

function metadataFamily(prefix) {
  const Metadata = hostComponent(`${prefix}.Metadata`);
  Metadata.Label = hostComponent(`${prefix}.Metadata.Label`);
  Metadata.Link = hostComponent(`${prefix}.Metadata.Link`);
  Metadata.Separator = hostComponent(`${prefix}.Metadata.Separator`);
  Metadata.TagList = hostComponent(`${prefix}.Metadata.TagList`);
  Metadata.TagList.Item = hostComponent(`${prefix}.Metadata.TagList.Item`);
  return Metadata;
}

function dropdownFamily(prefix) {
  const Dropdown = hostComponent(`${prefix}.Dropdown`);
  Dropdown.Item = hostComponent(`${prefix}.Dropdown.Item`);
  Dropdown.Section = hostComponent(`${prefix}.Dropdown.Section`);
  return Dropdown;
}

// ---------------------------------------------------------------- list

const List = hostComponent("List", ["actions", "searchBarAccessory"]);
List.Item = hostComponent("List.Item", ["actions", "detail"]);
List.Item.Detail = hostComponent("List.Item.Detail", ["metadata"]);
List.Item.Detail.Metadata = metadataFamily("List.Item.Detail");
List.Section = hostComponent("List.Section");
List.EmptyView = hostComponent("List.EmptyView", ["actions"]);
List.Dropdown = dropdownFamily("List");

// ---------------------------------------------------------------- grid

const Grid = hostComponent("Grid", ["actions", "searchBarAccessory"]);
Grid.Item = hostComponent("Grid.Item", ["actions"]);
Grid.Section = hostComponent("Grid.Section");
Grid.EmptyView = hostComponent("Grid.EmptyView", ["actions"]);
Grid.Dropdown = dropdownFamily("Grid");
Grid.Inset = Object.freeze({ Zero: "zero", Small: "sm", Medium: "md", Large: "lg" });
Grid.Fit = Object.freeze({ Contain: "contain", Fill: "fill" });
Grid.ItemSize = Object.freeze({ Small: "small", Medium: "medium", Large: "large" });
Grid.AspectRatio = Object.freeze({
  One: "1",
  ThreeToTwo: "3/2",
  TwoToThree: "2/3",
  FourToThree: "4/3",
  ThreeToFour: "3/4",
  SixteenToNine: "16/9",
  NineToSixteen: "9/16",
});

// ---------------------------------------------------------------- detail

const Detail = hostComponent("Detail", ["actions", "metadata"]);
Detail.Metadata = metadataFamily("Detail");

// ---------------------------------------------------------------- form

const Form = hostComponent("Form", ["actions", "searchBarAccessory"]);
Form.TextField = hostComponent("Form.TextField");
Form.PasswordField = hostComponent("Form.PasswordField");
Form.TextArea = hostComponent("Form.TextArea");
Form.Checkbox = hostComponent("Form.Checkbox");
Form.DatePicker = hostComponent("Form.DatePicker");
Form.DatePicker.Type = Object.freeze({ Date: "date", DateTime: "date_time" });
Form.DatePicker.isFullDay = Action.PickDate.isFullDay;
Form.Dropdown = dropdownFamily("Form");
Form.TagPicker = hostComponent("Form.TagPicker");
Form.TagPicker.Item = hostComponent("Form.TagPicker.Item");
Form.Separator = hostComponent("Form.Separator");
Form.Description = hostComponent("Form.Description");
Form.FilePicker = hostComponent("Form.FilePicker");
Form.LinkAccessory = hostComponent("Form.LinkAccessory");

// ---------------------------------------------------------------- menu bar

const MenuBarExtra = hostComponent("MenuBarExtra");
MenuBarExtra.Item = hostComponent("MenuBarExtra.Item");
MenuBarExtra.Section = hostComponent("MenuBarExtra.Section");
MenuBarExtra.Submenu = hostComponent("MenuBarExtra.Submenu");
MenuBarExtra.Separator = hostComponent("MenuBarExtra.Separator");
MenuBarExtra.isSupported = true;

// ---------------------------------------------------------------- navigation

const NavigationContext = React.createContext(null);

function syncQueryForDepth(depth) {
  const text = runtime.searchTexts[depth - 1] || "";
  protocol.command("setQuery", { text });
}

/**
 * Holds the Raycast navigation stack. Every pushed view stays mounted (so its
 * state survives a pop, as in Raycast); the translator renders the top one.
 */
function NavigationRoot({ children }) {
  const [stack, setStack] = React.useState(() => [{ element: children, onPop: null }]);
  const stackRef = React.useRef(stack);
  stackRef.current = stack;

  const navigation = React.useMemo(
    () => ({
      push(element, onPop) {
        runtime.searchTexts.push("");
        setStack((current) => [...current, { element, onPop: onPop || null }]);
        syncQueryForDepth(runtime.searchTexts.length);
      },
      pop() {
        if (stackRef.current.length <= 1) return false;
        const top = stackRef.current[stackRef.current.length - 1];
        runtime.searchTexts.pop();
        setStack((current) => current.slice(0, -1));
        syncQueryForDepth(runtime.searchTexts.length);
        if (top.onPop) queueMicrotask(top.onPop);
        return true;
      },
      popToRoot() {
        if (stackRef.current.length <= 1) return;
        runtime.searchTexts.length = 1;
        setStack((current) => current.slice(0, 1));
        syncQueryForDepth(1);
      },
      depth: () => stackRef.current.length,
    }),
    [],
  );

  runtime.navigation = navigation;
  // Each screen gets a Suspense boundary: @raycast/utils' withAccessToken and
  // other `use(promise)` callers suspend while work is pending. The fallback
  // renders nothing, which the translator shows as a loading frame.
  return h(
    NavigationContext.Provider,
    { value: navigation },
    stack.map((entry, index) =>
      h("ray-screen", { key: index, index }, h(React.Suspense, { fallback: null }, entry.element)),
    ),
  );
}

function useNavigation() {
  const navigation = React.useContext(NavigationContext);
  if (!navigation) throw new Error("useNavigation must be used inside a Raycast view command");
  return { push: navigation.push, pop: navigation.pop };
}

module.exports = {
  Action,
  ActionPanel,
  ActionStyle,
  List,
  Grid,
  Detail,
  Form,
  MenuBarExtra,
  NavigationRoot,
  useNavigation,
};
