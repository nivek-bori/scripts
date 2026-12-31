import { Action, ActionPanel, Detail, environment, Icon, List, LocalStorage } from "@raycast/api";
import { mkdir } from "node:fs/promises";
import { useEffect, useRef, useState } from "react";
import { loadNotes, previewMarkdown, rankNotes, readable, writeAnswer, type Note } from "./search.ts";

const message = (error: unknown) => (error instanceof Error ? error.message : String(error));
const alphabetical = (notes: Note[]) => [...notes].sort((a, b) => a.title.localeCompare(b.title) || a.path.localeCompare(b.path));
const lastQueryKey = "last-submitted-query";
let queryWrite = Promise.resolve();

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

export default function SearchKnowledgeGraph() {
  const [input, setInput] = useState({ text: "", isDraft: true });
  const [submitted, setSubmitted] = useState(false);
  const [library, setLibrary] = useState<{ notes: Note[]; error?: string }>();
  const [notes, setNotes] = useState<Note[]>();
  const [answer, setAnswer] = useState<string>();
  const [failure, setFailure] = useState<string>();
  const editedSearch = useRef(false);
  const activeSearch = useRef<AbortController>(null);
  const searchText = input.text;

  useEffect(() => {
    let cancelled = false;
    queryWrite
      .then(() => LocalStorage.getItem<string>(lastQueryKey))
      .then((saved) => {
        if (!cancelled && !editedSearch.current && typeof saved === "string") {
          setInput({ text: saved, isDraft: true });
        }
      })
      .catch(() => {});
    loadNotes().then(
      (loaded) => {
        if (!cancelled) setLibrary((current) => current ?? { notes: alphabetical(loaded) });
      },
      (error) => {
        if (!cancelled) setLibrary((current) => current ?? { notes: [], error: message(error) });
      },
    );
    return () => {
      cancelled = true;
      activeSearch.current?.abort();
    };
  }, []);

  async function search(query: string) {
    activeSearch.current?.abort();
    const controller = new AbortController();
    activeSearch.current = controller;
    const { signal } = controller;

    setInput({ text: searchText, isDraft: false });
    setSubmitted(true);
    queryWrite = queryWrite.then(() => LocalStorage.setItem(lastQueryKey, searchText)).catch(() => {});
    setNotes(undefined);
    setAnswer(undefined);
    setFailure(undefined);

    try {
      const allNotes = await loadNotes();
      if (signal.aborted) return;
      setLibrary({ notes: alphabetical(allNotes) });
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
  const canSubmit = Boolean(query && (input.isDraft || failure));
  const ranked = notes?.length ? notes : undefined;
  const visibleNotes = ranked ?? library?.notes ?? [];
  const searching = submitted && !notes && !failure;
  const answering = Boolean(ranked) && answer === undefined;
  const emptyTitle = library?.error ? "Couldn’t load notes" : "No notes found";
  const searchStatus = failure ? `Search failed: ${failure.split("\n", 1)[0]}` : notes?.length === 0 ? "No matches" : undefined;

  return (
    <List
      searchBarPlaceholder="Ask a question…"
      searchText={searchText}
      onSearchTextChange={(text) => {
        if (text !== searchText) {
          editedSearch.current = true;
          setInput({ text, isDraft: true });
        }
      }}
      selectedItemId={canSubmit ? "search" : undefined}
      isLoading={!library || searching || answering}
      filtering={false}
      isShowingDetail={!canSubmit && visibleNotes.length > 0}
    >
      <List.EmptyView title={emptyTitle} description={library?.error ?? failure} />
      {canSubmit && (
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
      )}
      {ranked && (
        <List.Item
          id="answer"
          title="AI Answer"
          icon={Icon.Stars}
          detail={<List.Item.Detail markdown={answer ?? "Writing an answer…"} />}
        />
      )}
      {visibleNotes.length > 0 && (
        <List.Section title={ranked ? "Notes" : "All Notes"} subtitle={searchStatus}>
          {visibleNotes.map((note) => (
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
      )}
    </List>
  );
}
