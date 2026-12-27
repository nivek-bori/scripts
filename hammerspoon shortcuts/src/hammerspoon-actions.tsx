import { Action, ActionPanel, closeMainWindow, List, showHUD } from "@raycast/api";
import { useRef, useState } from "react";
import { filterActions } from "./catalog";
import { createActionRunner, runActionWithFeedback } from "./runner";
import { runHammerspoonAction } from "./transport";

export default function HammerspoonActions() {
  const [searchText, setSearchText] = useState("");
  const [isRunning, setIsRunning] = useState(false);
  const runner = useRef<ReturnType<typeof createActionRunner> | null>(null);
  if (!runner.current) {
    runner.current = createActionRunner({
      closeWindow: () => closeMainWindow({ clearRootSearch: true }),
      dispatch: runHammerspoonAction,
      onBusyChange: setIsRunning,
    });
  }

  return (
    <List
      navigationTitle="Hammerspoon Actions"
      searchBarPlaceholder="Search Hammerspoon actions…"
      searchText={searchText}
      onSearchTextChange={setSearchText}
      filtering={false}
      isLoading={isRunning}
    >
      <List.EmptyView title="No Matching Actions" description="Try proof, notification, countdown, or dictation." />
      {filterActions(searchText).map((action) => (
        <List.Item
          key={action.id}
          id={action.id}
          title={action.title}
          subtitle={action.description}
          actions={
            <ActionPanel>
              <Action title="Run Action" onAction={() => runActionWithFeedback(action.id, runner.current!, showHUD)} />
            </ActionPanel>
          }
        />
      ))}
    </List>
  );
}
