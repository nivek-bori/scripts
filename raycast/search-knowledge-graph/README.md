# Search Knowledge Graph

A Raycast command that finds the notes in `~/Github/obsidian/knowledge_cache` that help with what you type.

1. Run **Search Knowledge Graph** to browse your notes alphabetically. To search, type a question in the search bar and press ↩.
2. The submitted question stays in the search bar. Read the AI answer, or arrow down to a note to preview it on the right. Search results are sorted by relevance.
3. Press ↩ to expand a note, Esc to return to the same row, or ⌘K to open it in Obsidian.
4. Edit the question and press ↩ to search again. Reopening the command restores the last submitted question without running it.

## Where your notes go

Browsing uses local files. Submitting a search sends your question and notes to cloud AI. Nothing is indexed or cached.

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
