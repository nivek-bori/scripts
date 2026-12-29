import { execFile } from "node:child_process";
import { lstat, stat } from "node:fs/promises";
import { homedir } from "node:os";
import { isAbsolute } from "node:path";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

function expandDirectory(directory: string): string {
  const home = homedir();
  if (directory === "~" || directory === "$HOME") return home;
  if (directory.startsWith("~/")) return home + directory.slice(1);
  if (directory.startsWith("$HOME/")) return home + directory.slice(5);
  return isAbsolute(directory) ? directory : `${home}/${directory}`;
}

export function filenameError(filename: string): string | undefined {
  if (!filename.trim()) return "Enter a filename.";
  if (filename === "." || filename === ".." || filename.includes("/") || filename.includes("\0")) {
    return "Enter a single filename without slashes or NUL characters. Dot and dot-dot are reserved.";
  }
}

export async function touchFile(filename: string, directory: string): Promise<string> {
  const invalidFilename = filenameError(filename);
  if (invalidFilename) throw new Error(invalidFilename);
  if (!directory) throw new Error("Enter a directory path.");

  const expandedDirectory = expandDirectory(directory);
  const directoryInfo = await stat(expandedDirectory).catch(() => undefined);
  if (!directoryInfo?.isDirectory()) throw new Error(`Enter an existing directory: ${expandedDirectory}`);

  const separator = expandedDirectory.endsWith("/") ? "" : "/";
  const destination = expandedDirectory + separator + filename;

  const entry = await lstat(destination).catch((error: NodeJS.ErrnoException) => {
    if (error.code !== "ENOENT") throw error;
  });
  const destinationInfo = entry?.isSymbolicLink() ? await stat(destination) : entry;
  if (destinationInfo?.isDirectory()) throw new Error(`A directory already exists at ${destination}`);

  await execFileAsync("/usr/bin/touch", [destination]);
  return destination;
}
