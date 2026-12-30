import { showHUD } from "@raycast/api";

export default async function Command() {
  await new Promise((resolve) => setTimeout(resolve, 50));
  await showHUD("Hello from no-view");
}
