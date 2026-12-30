import {
  Action,
  ActionPanel,
  Cache,
  Color,
  Detail,
  Icon,
  List,
  showToast,
  Toast,
  getPreferenceValues,
  useNavigation,
} from "@raycast/api";
import { useState } from "react";

const cache = new Cache();

export default function Command() {
  const { greeting, loud } = getPreferenceValues<{ greeting: string; loud: boolean }>();
  const [kind, setKind] = useState<string>();
  const [count, setCount] = useState(0);
  const produce = kind === "veg" ? ["Carrot", "Potato"] : ["Apple", "Banana", "Cherry"];

  return (
    <List
      searchBarPlaceholder="Filter produce"
      searchBarAccessory={
        <List.Dropdown tooltip="Kind" storeValue onChange={setKind}>
          <List.Dropdown.Item title="Fruit" value="fruit" />
          <List.Dropdown.Item title="Vegetables" value="veg" />
        </List.Dropdown>
      }
    >
      <List.Section title={`${loud ? greeting.toUpperCase() : greeting} ${kind ?? ""}`}>
        {produce.map((name) => (
          <List.Item
            key={name}
            id={name}
            title={name}
            icon={Icon.Star}
            accessories={[{ tag: { value: "fresh", color: Color.Green } }, { text: String(count) }]}
            actions={<ProduceActions name={name} onBump={() => setCount((c) => c + 1)} />}
          />
        ))}
      </List.Section>
    </List>
  );
}

function ProduceActions(props: { name: string; onBump: () => void }) {
  return (
    <ActionPanel>
      <Action.Push title="Show Details" target={<ProduceDetail name={props.name} />} />
      <Action
        title="Bump"
        icon={Icon.Plus}
        shortcut={{ modifiers: ["cmd"], key: "b" }}
        onAction={async () => {
          props.onBump();
          cache.set("last", props.name);
          await showToast({ style: Toast.Style.Success, title: `Bumped ${props.name}` });
        }}
      />
      <Action.CopyToClipboard content={props.name} />
    </ActionPanel>
  );
}

function ProduceDetail(props: { name: string }) {
  const { pop } = useNavigation();
  return (
    <Detail
      markdown={`# ${props.name}`}
      metadata={
        <Detail.Metadata>
          <Detail.Metadata.Label title="Name" text={props.name} />
          <Detail.Metadata.Separator />
          <Detail.Metadata.Link title="Wiki" text="Open" target={`https://en.wikipedia.org/wiki/${props.name}`} />
        </Detail.Metadata>
      }
      actions={
        <ActionPanel>
          <Action title="Back" onAction={pop} />
        </ActionPanel>
      }
    />
  );
}
