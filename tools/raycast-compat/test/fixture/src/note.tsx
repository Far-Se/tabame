import { Action, ActionPanel, Detail, Form, LocalStorage, showToast, useNavigation } from "@raycast/api";

interface Values {
  title: string;
  urgent: boolean;
  kind: string;
}

export default function Command() {
  const { push } = useNavigation();

  async function handleSubmit(values: Values) {
    await LocalStorage.setItem("note", JSON.stringify(values));
    await showToast({ title: "Saved" });
    const stored = JSON.parse((await LocalStorage.getItem<string>("note")) ?? "{}");
    push(<Detail markdown={`Saved: ${stored.title}${stored.urgent ? " (urgent)" : ""} [${stored.kind}]`} />);
  }

  return (
    <Form
      actions={
        <ActionPanel>
          <Action.SubmitForm title="Save Note" onSubmit={handleSubmit} />
        </ActionPanel>
      }
    >
      <Form.TextField id="title" title="Title" placeholder="What?" />
      <Form.Checkbox id="urgent" label="Urgent" />
      <Form.Separator />
      <Form.Dropdown id="kind" title="Kind" defaultValue="todo">
        <Form.Dropdown.Item value="idea" title="Idea" />
        <Form.Dropdown.Item value="todo" title="To-do" />
      </Form.Dropdown>
    </Form>
  );
}
