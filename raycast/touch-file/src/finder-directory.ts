import { execFile } from "node:child_process";
import { stat } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

interface FinderContext {
  selectionCount: number;
  selectedUrl: string | null;
  windowUrl: string | null;
}

interface DirectoryPrefill {
  directory: string;
  error?: string;
}

const execFileAsync = promisify(execFile);
const finderSource = `
  const finder = Application("com.apple.finder");
  const selection = finder.selection();
  const result = { selectionCount: selection.length, selectedUrl: null, windowUrl: null };
  if (selection.length === 1) {
    try { result.selectedUrl = selection[0].url(); } catch (error) {}
  }
  if (selection.length <= 1) {
    try { result.windowUrl = finder.finderWindows()[0].target().url(); } catch (error) {}
  }
  JSON.stringify(result);
`;

async function readFinderContext(): Promise<FinderContext> {
  const { stdout } = await execFileAsync("/usr/bin/osascript", ["-l", "JavaScript", "-e", finderSource], {
    timeout: 10_000,
  });
  return JSON.parse(stdout);
}

export async function resolveDirectory(
  explicitDirectory: string | undefined,
  readFinder: () => Promise<FinderContext> = readFinderContext,
): Promise<DirectoryPrefill> {
  if (explicitDirectory) return { directory: explicitDirectory };

  try {
    const { selectionCount, selectedUrl, windowUrl } = await readFinder();
    if (selectionCount > 1) {
      return { directory: "", error: "Finder has multiple items selected. Enter a directory path." };
    }

    if (selectionCount === 1) {
      if (!selectedUrl) throw new Error("Finder did not provide a selection URL.");
      const selectedPath = fileURLToPath(selectedUrl);
      if ((await stat(selectedPath)).isDirectory()) return { directory: selectedPath };
    }

    if (windowUrl) {
      const windowPath = fileURLToPath(windowUrl);
      if ((await stat(windowPath)).isDirectory()) return { directory: windowPath };
    }
  } catch {
    return { directory: "", error: "Finder could not provide an accessible folder. Enter a directory path." };
  }

  return { directory: "", error: "Finder has no current folder. Enter a directory path." };
}
