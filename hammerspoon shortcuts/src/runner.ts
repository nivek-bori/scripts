import { ActionId, getAction } from "./catalog";
import { BridgeResult } from "./transport";

export function createActionRunner(dependencies: {
  closeWindow: () => Promise<void>;
  dispatch: (id: ActionId) => Promise<BridgeResult>;
  onBusyChange: (busy: boolean) => void;
}) {
  let busy = false;
  return async (id: string): Promise<BridgeResult | undefined> => {
    const action = getAction(id);
    if (busy) return undefined;
    busy = true;
    try {
      dependencies.onBusyChange(true);
      await dependencies.closeWindow();
      return await dependencies.dispatch(action.id);
    } finally {
      busy = false;
      dependencies.onBusyChange(false);
    }
  };
}

export async function runActionWithFeedback(
  id: ActionId,
  run: (id: ActionId) => Promise<BridgeResult | undefined>,
  showHUD: (message: string) => Promise<void>,
): Promise<void> {
  try {
    const result = await run(id);
    if (result?.status === "unchanged") await showHUD(result.message);
  } catch (error) {
    const message = error instanceof Error ? error.message : "An unexpected action error occurred.";
    await showHUD(`Hammerspoon Action Failed: ${message}`);
  }
}
