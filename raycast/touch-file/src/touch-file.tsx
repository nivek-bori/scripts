import { Action, ActionPanel, Form, LaunchProps, popToRoot, showToast, Toast } from "@raycast/api";
import { useEffect, useRef, useState } from "react";
import { resolveDirectory } from "./finder-directory";
import { filenameError, touchFile } from "./touch-path";

interface LaunchArguments {
  filename: string;
  directory?: string;
}

interface FormValues {
  filename: string;
  directory: string;
}

export default function TouchFile({ arguments: launchArguments }: LaunchProps<{ arguments: LaunchArguments }>) {
  const [prefill, setPrefill] = useState<Awaited<ReturnType<typeof resolveDirectory>>>();
  const [nameError, setNameError] = useState<string>();
  const [directoryError, setDirectoryError] = useState<string>();
  const isSubmitting = useRef(false);
  const { filename, directory } = launchArguments;

  useEffect(() => {
    void resolveDirectory(directory).then((result) => {
      setDirectoryError(result.error);
      setPrefill(result);
    });
  }, [directory]);

  async function handleSubmit({ filename, directory }: FormValues) {
    if (isSubmitting.current) return;
    const invalidFilename = filenameError(filename);
    setNameError(invalidFilename);
    if (!directory) setDirectoryError(prefill?.error ?? "Enter a directory path.");
    if (invalidFilename || !directory) return;

    isSubmitting.current = true;
    try {
      const destination = await touchFile(filename, directory);
      await showToast({ style: Toast.Style.Success, title: "File Touched", message: destination });
      await popToRoot();
    } catch (error) {
      await showToast({
        style: Toast.Style.Failure,
        title: "Touch Failed",
        message: error instanceof Error ? error.message : String(error),
      });
    } finally {
      isSubmitting.current = false;
    }
  }

  if (prefill === undefined) return <Form isLoading />;

  return (
    <Form
      actions={
        <ActionPanel>
          <Action.SubmitForm title="Create File" onSubmit={handleSubmit} />
        </ActionPanel>
      }
    >
      <Form.TextField
        id="filename"
        title="Filename"
        defaultValue={filename}
        placeholder="notes.txt"
        autoFocus
        error={nameError}
        onChange={() => setNameError(undefined)}
      />
      <Form.TextField
        id="directory"
        title="Directory"
        defaultValue={prefill.directory}
        placeholder="~/Documents"
        error={directoryError}
        onChange={() => setDirectoryError(undefined)}
      />
    </Form>
  );
}
