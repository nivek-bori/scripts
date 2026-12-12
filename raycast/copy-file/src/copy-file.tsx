import { Action, ActionPanel, environment, Form, popToRoot, showToast, Toast } from "@raycast/api";
import { execFile } from "node:child_process";
import { join } from "node:path";
import { useEffect, useRef, useState } from "react";
import { inspectFinderSelection } from "./finder-selection";

function runCopy(from: string, to: string): Promise<string> {
  const script = join(environment.assetsPath, "copy.sh");
  return new Promise((resolve, reject) => {
    execFile("/bin/bash", [script, from, to], (error, stdout, stderr) => {
      if (error) {
        reject(new Error(stderr.trimEnd() || error.message));
        return;
      }
      resolve(stdout.trimEnd());
    });
  });
}

export default function CopyFile() {
  const [initialSource, setInitialSource] = useState<string>();
  const [destinationError, setDestinationError] = useState<string>();
  const isCopying = useRef(false);

  useEffect(() => {
    void inspectFinderSelection().then(({ from }) => setInitialSource(from));
  }, []);

  async function handleSubmit({ from, to }: { from: string; to: string }) {
    if (isCopying.current) return;
    if (!to) {
      setDestinationError("Enter a destination path.");
      return;
    }

    isCopying.current = true;
    try {
      const message = await runCopy(from, to);
      await showToast({ style: Toast.Style.Success, title: "Copy Complete", message });
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Copy Failed",
        message: error instanceof Error ? error.message : String(error),
      });
      return;
    } finally {
      isCopying.current = false;
    }
    await popToRoot();
  }

  if (initialSource === undefined) return <Form isLoading />;

  return (
    <Form
      actions={
        <ActionPanel>
          <Action.SubmitForm title="Copy File" onSubmit={handleSubmit} />
        </ActionPanel>
      }
    >
      <Form.TextField
        id="from"
        title="From"
        defaultValue={initialSource}
        placeholder="Newest file in Downloads"
        autoFocus={initialSource === ""}
      />
      <Form.TextField
        id="to"
        title="To"
        placeholder="Destination file or directory path"
        autoFocus={initialSource !== ""}
        error={destinationError}
        onChange={() => setDestinationError(undefined)}
      />
    </Form>
  );
}
