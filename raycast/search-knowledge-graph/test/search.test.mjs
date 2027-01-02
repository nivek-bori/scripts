import assert from "node:assert/strict";
import { chmod, mkdir, mkdtemp, readFile, rm, symlink, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { after, test } from "node:test";
import { loadNotes, matchLocalNotes, prepareLocalNotes, previewMarkdown, rankNotes, readable, writeAnswer } from "../src/search.ts";

const root = await mkdtemp(join(tmpdir(), "search-knowledge-graph-"));
after(() => rm(root, { recursive: true, force: true }));
const signal = new AbortController().signal;

async function put(path, text) {
  await mkdir(dirname(join(root, path)), { recursive: true });
  await writeFile(join(root, path), text);
}

async function fake(name, source) {
  await put(name, `#!${process.execPath}\n${source}`);
  await chmod(join(root, name), 0o755);
  return join(root, name);
}

test("loads notes without .md, tag blocks, or skipped folders", async () => {
  await put("vault/Start Small.md", "---\ntags:\n  - a\n---\nBody with [[Other|a link]] and [[Plain]].");
  await put("vault/book/Nested.md", "Nested");
  for (const path of ["agents/A.md", "Word-Smith/B.md", "unprocessed/C.md", ".obsidian/D.md", "notes.txt"]) {
    await put(`vault/${path}`, "no");
  }
  await put("outside/Secret.md", "no");
  await symlink(join(root, "outside/Secret.md"), join(root, "vault/Linked.md"));
  await symlink(join(root, "outside"), join(root, "vault/linked-folder"));
  const notes = await loadNotes(join(root, "vault"));
  assert.deepEqual(notes.map((note) => note.title).sort(), ["Nested", "Start Small"]);
  const note = notes.find((entry) => entry.title === "Start Small");
  assert.equal(readable(note.body), "Body with a link and Plain.");
});

test("puts the literal filename stem above the note preview", () => {
  const note = { title: "Plan [draft] *v2* #", path: "Plan [draft] *v2* #.md", body: "## Steps\nSee [[Next]]." };
  assert.equal(previewMarkdown(note), "# Plan \\[draft\\] \\*v2\\* \\#\n\n## Steps\nSee Next.");
});

test("matches typed words across titles and bodies, ranking title matches first", () => {
  const titleMatch = { title: "Study Habits", path: "title.md", body: "" };
  const mixedMatch = { title: "Habit Tracker", path: "mixed.md", body: "Study schedule" };
  const bodyMatch = { title: "A Plan", path: "body.md", body: "Study new habits" };
  const unrelated = { title: "Draft", path: "other.md", body: "A study" };
  const local = prepareLocalNotes([titleMatch, unrelated, bodyMatch, mixedMatch]);

  assert.deepEqual(matchLocalNotes(local, " Stu   hab "), [titleMatch, mixedMatch, bodyMatch]);
  assert.deepEqual(matchLocalNotes(local, "   "), [bodyMatch, unrelated, mixedMatch, titleMatch]);
  assert.deepEqual(matchLocalNotes(local, "astronomy"), []);
});

test("limits live matches while keeping the full list for a blank query", () => {
  const notes = Array.from({ length: 30 }, (_, i) => ({ title: `Entry ${i}`, path: `${i}.md`, body: "" }));
  const local = prepareLocalNotes(notes);

  assert.equal(matchLocalNotes(local, "entry").length, 20);
  assert.equal(matchLocalNotes(local, "").length, 30);
});

test("ranks by score across batches, drops unrelated notes, keeps 20", async () => {
  const blob = await fake(
    "blob",
    `let input = "";
process.stdin.on("data", (data) => (input += data)).on("end", () => {
  const { items } = JSON.parse(input);
  const answers = Object.fromEntries(Object.entries(items).map(([id, item]) => [id, { relevance: { score: Number(item.note) } }]));
  console.log(JSON.stringify({ answers }));
});`,
  );
  const notes = Array.from({ length: 600 }, (_, index) => ({
    title: `n${String(index).padStart(3, "0")}`,
    path: `${index}`,
    body: index === 550 ? "3" : index < 30 ? "2" : "0",
  }));
  const ranked = await rankNotes("q", notes, signal, blob);
  assert.equal(ranked.length, 20);
  assert.deepEqual(ranked.slice(0, 3).map((note) => note.title), ["n550", "n000", "n001"]);
});

test("reports why a search failed", async () => {
  const blob = await fake("broken", `process.stderr.write("daily limit reached"); process.exit(1);`);
  await assert.rejects(rankNotes("q", [{ title: "a", path: "a", body: "a" }], signal, blob), /daily limit reached/);
});

test("returns Codex's final message and runs it locked down", async () => {
  const codex = await fake(
    "codex",
    `require("node:fs").writeFileSync(${JSON.stringify(join(root, "args.json"))}, JSON.stringify(process.argv.slice(2)));
console.log(JSON.stringify({ type: "turn.started" }));
console.log(JSON.stringify({ type: "item.completed", item: { type: "agent_message", text: "Do two minutes." } }));`,
  );
  assert.equal(await writeAnswer("q", [], signal, root, codex), "Do two minutes.");
  const args = await readFile(join(root, "args.json"), "utf8");
  for (const flag of ["--ephemeral", "read-only", "--ignore-user-config", "shell_tool"]) assert.ok(args.includes(flag));
});
