# Search Knowledge Graph

A Raycast command that finds the notes in `~/Github/obsidian/knowledge_cache` that help with what you type.

1. Run **Search Knowledge Graph**. After the notes load, an empty search bar shows the alphabetical list. The results area stays blank while you type. After a 250 ms pause, local title and body matches appear with the selected note’s preview.
2. Arrow to a note to preview it. Press ↩ to expand it, Esc to return to the same row, or ⌘K to open the action panel and select **Open in Obsidian**.
3. Use **Search with AI** from the action panel or press ⌘⇧↩ to run a semantic search. The question stays in the search bar through **Ranking notes…** and **Writing AI summary…**. The ranked list starts with **AI Summary**.
4. Edit the question to return to local matches. Going back from a note keeps your question and selection. Exit to Raycast and launch the command again to start with a blank question.

## Where your notes go

Browsing and typing use local files. The command prepares the notes in memory and refreshes them when you submit. Submitting a search sends your question and notes to cloud AI.

- Ranking: `blob platform decide`, paid by Blob usage, about 1 cent a search for 364 notes.
- Answer: the Codex CLI on your ChatGPT plan, given the top 5 notes, with its shell and web search off.

It needs `~/.local/bin/blob` and `~/.local/bin/codex`, both signed in, and the notes folder added to Obsidian as a vault. The `agents`, `Word-Smith`, and `unprocessed` folders are skipped, as are symlinks.

## Develop

```bash
npm ci
npm test
npm run typecheck
npm run dev
```

The first install needs `npm run dev`, which registers the command in Raycast; stop it with Ctrl-C once it has built. After that, `npm run install:local` updates it.
