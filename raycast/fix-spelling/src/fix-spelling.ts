import { Clipboard, closeMainWindow, environment, getFrontmostApplication, getSelectedText, showToast, Toast } from "@raycast/api";
import { execFile } from "node:child_process";
import { join } from "node:path";

const unavailableSelectionMessages = new Set([
  "no selected text",
  "no text selected",
  "no text is selected",
  "the selected text is empty",
  "could not get the selected text",
  "unable to get selected text",
  "unable to get selected text from frontmost application",
  "unable to get selected text from raycast",
  "failed to get selected text",
  "cannot copy selected text",
  "cannot copy selected text from frontmost application",
]);

async function readSelection(): Promise<string | undefined> {
  try {
    return (await getSelectedText()) || undefined;
  } catch (error) {
    // Raycast rejects when there is no readable selection.
    if (error instanceof Error) {
      const message = error.message.trim().toLowerCase().replace(/\.$/, "");
      if (unavailableSelectionMessages.has(message)) return undefined;
    }
    throw error;
  }
}

async function readClipboardText(): Promise<string | undefined> {
  const { text, file } = await Clipboard.read();
  return file ? undefined : text;
}

function correctSpelling(text: string): Promise<string> {
  return new Promise((resolve, reject) => {
    const executable = join(environment.assetsPath, "fix-spelling-helper");
    const helper = execFile(executable, { timeout: 10_000 }, (error, stdout, stderr) => {
      if (error) {
        reject(error);
      } else if (
        stderr.includes("Spell server connection invalidated") ||
        stderr.includes("findMisspelledWordInString received error")
      ) {
        reject(new Error("The macOS spell checker is unavailable"));
      } else {
        resolve(stdout);
      }
    });

    helper.stdin?.on("error", reject);
    helper.stdin?.end(text, "utf8");
  });
}

function changedWords(original: string, corrected: string): string {
  const words = (text: string) => text.match(/[\p{L}\p{M}\p{N}_'’-]+/gu) ?? [];
  const before = words(original);
  const after = words(corrected);
  const changes: string[] = [];

  for (let index = 0; index < Math.max(before.length, after.length); index += 1) {
    if (before[index] !== after[index] && before[index] && after[index]) {
      changes.push(`${before[index]} → ${after[index]}`);
    }
  }
  const lines: string[] = [];
  let line = "";
  for (const change of changes) {
    const next = line ? `${line}, ${change}` : change;
    if (next.length > 100 && line) {
      lines.push(line);
      line = change;
    } else {
      line = next;
    }
  }
  if (line) lines.push(line);
  return lines.join("\n");
}

async function showFailure(message: string) {
  await showToast({ style: Toast.Style.Failure, title: message });
}

export default async function fixSpelling() {
  try {
    const selection = await readSelection();
    const application = selection === undefined ? undefined : await getFrontmostApplication();
    await closeMainWindow();
    const original = selection ?? (await readClipboardText());

    if (!original?.trim()) {
      await showFailure("No text to check");
      return;
    }

    const corrected = await correctSpelling(original);
    if (corrected === original) {
      await showFailure("No spelling correction found");
      return;
    }

    const wordChanges = changedWords(original, corrected);
    if (!wordChanges) {
      await showFailure("Could not identify the spelling correction");
      return;
    }

    if (application) {
      if (
        (await getFrontmostApplication()).path !== application.path ||
        (await readSelection()) !== selection
      ) {
        await showFailure("Selection changed while checking spelling");
        return;
      }
      await Clipboard.paste(corrected);
      await showToast({ style: Toast.Style.Success, title: wordChanges });
      return;
    }

    if ((await readClipboardText()) !== original) {
      await showFailure("Clipboard changed while checking spelling");
      return;
    }
    await Clipboard.copy(corrected);
    await showToast({ style: Toast.Style.Success, title: wordChanges });
  } catch {
    await showFailure("Could not fix spelling");
  }
}
