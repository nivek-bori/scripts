import { Action, ActionPanel, Detail, environment, Icon, List } from "@raycast/api";
import { mkdir } from "node:fs/promises";
import { useEffect, useRef, useState } from "react";
import { loadNotes, previewMarkdown, rankNotes, readable, writeAnswer, type Note } from "./search.ts";

const message = (error: unknown) => (error instanceof Error ? error.message : String(error));

function OpenInObsidian({ note }: { note: Note }) {
  return (
    <Action.Open
      title="Open in Obsidian"
      icon={Icon.ArrowNe}
      target={`obsidian://open?path=${encodeURIComponent(note.path)}`}
    />
  );
}

function NoteView({ note }: { note: Note }) {
  return (
    <Detail
      navigationTitle={note.title}
      markdown={readable(note.body)}
      actions={
        <ActionPanel>
          <OpenInObsidian note={note} />
        </ActionPanel>
      }
    />
  );
}

export default function Command() {
  const [searchText, setSearchText] = useState("");
  const [submitted, setSubmitted] = useState(false);
  const [notes, setNotes] = useState<Note[]>();
  const [answer, setAnswer] = useState<string>();
  const [failure, setFailure] = useState<string>();
  const activeSearch = useRef<AbortController>(null);

  useEffect(() => () => activeSearch.current?.abort(), []);

  async function search(query: string) {
    activeSearch.current?.abort();
    const controller = new AbortController();
    activeSearch.current = controller;
    const { signal } = controller;

    setSearchText("");
    setSubmitted(true);
    setNotes(undefined);
    setAnswer(undefined);
    setFailure(undefined);

    try {
      const allNotes = await loadNotes();
      if (signal.aborted) return;
      const found = await rankNotes(query, allNotes, signal);
      if (signal.aborted) return;
      setNotes(found);
      if (!found.length) return;
      try {
        await mkdir(environment.supportPath, { recursive: true });
        if (signal.aborted) return;
        const generated = await writeAnswer(query, found.slice(0, 5), signal, environment.supportPath);
        if (!signal.aborted) setAnswer(generated);
      } catch (error) {
        if (!signal.aborted) setAnswer(`Couldn't write an answer.\n\n${message(error)}`);
      }
    } catch (error) {
      if (!signal.aborted) setFailure(message(error));
    }
  }

  const query = searchText.trim();
  const searching = submitted && !notes && !failure;
  const answering = Boolean(notes?.length) && answer === undefined;
  const emptyTitle = failure ? "Search failed" : notes ? "No relevant notes" : submitted ? "Searching notes…" : "Search your notes";

  return (
    <List
      searchBarPlaceholder="Ask a question…"
      searchText={searchText}
      onSearchTextChange={setSearchText}
      isLoading={searching || answering}
      filtering={false}
      isShowingDetail={!query && Boolean(notes?.length)}
    >
      <List.EmptyView title={emptyTitle} description={failure} />
      {query ? (
        <List.Item
          id="search"
          title="Search Notes"
          icon={Icon.MagnifyingGlass}
          actions={
            <ActionPanel>
              <Action title="Search Notes" onAction={() => search(query)} />
            </ActionPanel>
          }
        />
      ) : notes?.length ? (
        <>
          <List.Item
            id="answer"
            title="AI Answer"
            icon={Icon.Stars}
            detail={<List.Item.Detail markdown={answer ?? "Writing an answer…"} />}
          />
          <List.Section title="Notes">
            {notes.map((note) => (
              <List.Item
                key={note.path}
                id={note.path}
                title={note.title}
                detail={<List.Item.Detail markdown={previewMarkdown(note)} />}
                actions={
                  <ActionPanel>
                    <Action.Push title="Expand Note" icon={Icon.Document} target={<NoteView note={note} />} />
                    <OpenInObsidian note={note} />
                  </ActionPanel>
                }
              />
            ))}
          </List.Section>
        </>
      ) : null}
    </List>
  );
}
