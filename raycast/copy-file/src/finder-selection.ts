import { getSelectedFinderItems } from "@raycast/api";
import { execFile } from "node:child_process";
import { stat } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

interface FinderSelection {
  paths: string[];
  from: string;
  result: string;
}

async function readFinderPaths(): Promise<string[]> {
  try {
    const items = await getSelectedFinderItems();
    if (items.length > 0) return items.map(({ path }) => path);
  } catch {
    // The Raycast API requires Finder to be frontmost.
  }

  // Finder keeps its selection after Raycast takes focus.
  const { stdout } = await execFileAsync(
    "/usr/bin/osascript",
    ["-l", "JavaScript", "-e", 'JSON.stringify(Application("com.apple.finder").selection().map((item) => item.url()))'],
    { timeout: 10_000 },
  );
  const urls: string[] = JSON.parse(stdout);
  return urls.map((url) => fileURLToPath(url));
}

export async function inspectFinderSelection(): Promise<FinderSelection> {
  let paths: string[];
  try {
    paths = await readFinderPaths();
  } catch (error) {
    return { paths: [], from: "", result: `Finder selection lookup failed: ${String(error)}` };
  }

  if (paths.length === 0) {
    return { paths, from: "", result: "Finder reported no selected items." };
  }
  if (paths.length > 1) {
    return { paths, from: "", result: "Select exactly one file to prefill From." };
  }

  const [path] = paths;
  try {
    if ((await stat(path)).isFile()) {
      return { paths, from: path, result: "The selected file can prefill From." };
    }
    return { paths, from: "", result: "The selected item is not a regular file." };
  } catch (error) {
    return { paths, from: "", result: `Could not check the selected path: ${String(error)}` };
  }
}
