import { Action, ActionPanel, Detail, environment, Icon, List, LocalStorage } from "@raycast/api";
import { mkdir } from "node:fs/promises";
import { useEffect, useRef, useState } from "react";
import { loadNotes, matchLocalNotes, prepareLocalNotes, previewMarkdown, rankNotes, readable, writeAnswer, type Note } from "./search.ts";

const message = (error: unknown) => (error instanceof Error ? error.message : String(error));
const lastQueryKey = "last-submitted-query";
let queryWrite = Promise.resolve();

type Library = { notes: ReturnType<typeof prepareLocalNotes>; error?: string };
type SemanticSearch =
  | { status: "ranking" | "answering" }
  | { status: "complete"; notes: Note[]; answer?: string }
  | { status: "failed"; error: string };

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
  const [searchText, setSearchText] = useState("");
  const [library, setLibrary] = useState<Library>();
  const [semantic, setSemantic] = useState<SemanticSearch>();
  const [selection, setSelection] = useState<string | null>(null);
  const editedSearch = useRef(false);
  const currentText = useRef("");
  const activeSearch = useRef<AbortController>(null);
  const pendingRead = useRef<Promise<Note[]> | null>(null);

  useEffect(() => {
    let cancelled = false;
    const savedQuery = queryWrite.then(() => LocalStorage.getItem<string>(lastQueryKey)).catch(() => undefined);
    const localNotes = loadNotes().then<Library, Library>(
      (notes) => ({ notes: prepareLocalNotes(notes) }),
      (error) => ({ notes: [], error: message(error) }),
    );
    Promise.all([savedQuery, localNotes]).then(([saved, loaded]) => {
      if (cancelled) return;
      if (!editedSearch.current && typeof saved === "string") {
        currentText.current = saved;
        setSearchText(saved);
      }
      setLibrary(loaded);
    });
    return () => {
      cancelled = true;
      activeSearch.current?.abort();
    };
  }, []);

  function editSearch(text: string) {
    if (text === currentText.current) return;
    currentText.current = text;
    editedSearch.current = true;
    activeSearch.current?.abort();
    setSearchText(text);
    setSelection(null);
    setSemantic(undefined);
  }

  async function search() {
    const text = currentText.current;
    const query = text.trim();
    if (!query) return;
    activeSearch.current?.abort();
    const controller = new AbortController();
    activeSearch.current = controller;
    const { signal } = controller;

    setSelection(null);
    setSemantic({ status: "ranking" });
    queryWrite = queryWrite.then(() => LocalStorage.setItem(lastQueryKey, text)).catch(() => {});

    try {
      pendingRead.current ??= loadNotes().finally(() => { pendingRead.current = null; });
      const allNotes = await pendingRead.current;
      if (signal.aborted) return;
      setLibrary({ notes: prepareLocalNotes(allNotes) });
      const found = await rankNotes(query, allNotes, signal);
      if (signal.aborted) return;
      let answer: string | undefined;
      if (found.length) {
        setSemantic({ status: "answering" });
        try {
          await mkdir(environment.supportPath, { recursive: true });
          if (signal.aborted) return;
          answer = await writeAnswer(query, found.slice(0, 5), signal, environment.supportPath);
        } catch (error) {
          answer = `Couldn't write an answer.\n\n${message(error)}`;
        }
      }
      if (!signal.aborted) setSemantic({ status: "complete", notes: found, answer });
    } catch (error) {
      if (!signal.aborted) {
        controller.abort();
        setSemantic({ status: "failed", error: message(error) });
      }
    } finally {
      if (activeSearch.current === controller) activeSearch.current = null;
    }
  }

  const query = searchText.trim();
  const ranking = semantic?.status === "ranking";
  const answering = semantic?.status === "answering";
  const loading = !library || ranking || answering;
  const result = semantic?.status === "complete" ? semantic : undefined;
  const ranked = result?.notes.length ? result : undefined;
  const failure = semantic?.status === "failed" ? semantic.error : undefined;
  const canSubmit = Boolean(!loading && query && !ranked);
  const visibleNotes = loading ? [] : ranked?.notes ?? matchLocalNotes(library.notes, query);
  const showingDetail = visibleNotes.length > 0 && (!canSubmit || (selection !== null && selection !== "search"));
  const emptyTitle = library?.error ? "Couldn’t load notes" : query ? "No matching notes" : "No notes found";
  const searchStatus = failure ? `Search failed: ${failure.split("\n", 1)[0]}` : result && !ranked ? "No semantic matches" : library?.error;

  return (
    <List
      searchBarPlaceholder="Ask a question…"
      searchText={searchText}
      onSearchTextChange={editSearch}
      onSelectionChange={setSelection}
      selectedItemId={canSubmit ? selection ?? "search" : undefined}
      isLoading={loading}
      filtering={false}
      isShowingDetail={showingDetail}
    >
      {ranking || answering ? (
        <List.EmptyView
          title={answering ? "Writing AI answer…" : "Ranking notes…"}
          icon={answering ? Icon.Stars : Icon.MagnifyingGlass}
        />
      ) : (
        <List.EmptyView title={emptyTitle} description={library?.error ?? failure} />
      )}
      {!library && <List.Item id="loading" title="Loading notes…" />}
      {canSubmit && (
        <List.Item
          id="search"
          title="Search Notes"
          subtitle={visibleNotes.length ? undefined : searchStatus ?? emptyTitle}
          icon={Icon.MagnifyingGlass}
          actions={
            <ActionPanel>
              <Action title="Search Notes" onAction={search} />
            </ActionPanel>
          }
        />
      )}
      {result?.answer && (
        <List.Item
          id="answer"
          title="AI Answer"
          icon={Icon.Stars}
          detail={<List.Item.Detail markdown={result.answer} />}
        />
      )}
      {visibleNotes.length > 0 && (
        <List.Section title={ranked ? "Notes" : query ? "Matching Notes" : "All Notes"} subtitle={searchStatus}>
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
