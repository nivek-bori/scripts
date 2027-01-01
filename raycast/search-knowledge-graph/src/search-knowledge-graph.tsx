import { Action, ActionPanel, Detail, environment, Icon, List, LocalStorage } from "@raycast/api";
import { mkdir } from "node:fs/promises";
import { useEffect, useRef, useState } from "react";
import { loadNotes, matchLocalNotes, prepareLocalNotes, previewMarkdown, rankNotes, readable, writeAnswer, type Note } from "./search.ts";

const message = (error: unknown) => (error instanceof Error ? error.message : String(error));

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
  const [typing, setTyping] = useState(false);
  const currentText = useRef("");
  const typingTimer = useRef<ReturnType<typeof setTimeout>>(null);
  const activeSearch = useRef<AbortController>(null);
  const pendingRead = useRef<Promise<Note[]> | null>(null);

  useEffect(() => {
    let cancelled = false;
    void LocalStorage.removeItem("last-submitted-query").catch(() => {});
    loadNotes().then<Library, Library>(
      (notes) => ({ notes: prepareLocalNotes(notes) }),
      (error) => ({ notes: [], error: message(error) }),
    ).then((loaded) => {
      if (!cancelled) setLibrary(loaded);
    });
    return () => {
      cancelled = true;
      if (typingTimer.current !== null) clearTimeout(typingTimer.current);
      activeSearch.current?.abort();
    };
  }, []);

  function editSearch(text: string) {
    if (text === currentText.current) return;
    currentText.current = text;
    activeSearch.current?.abort();
    if (typingTimer.current !== null) clearTimeout(typingTimer.current);
    setTyping(true);
    typingTimer.current = setTimeout(() => {
      typingTimer.current = null;
      setTyping(false);
    }, 250);
    setSearchText(text);
    setSelection(null);
    setSemantic(undefined);
  }

  async function search() {
    const query = currentText.current.trim();
    if (!query || typingTimer.current !== null) return;
    activeSearch.current?.abort();
    const controller = new AbortController();
    activeSearch.current = controller;
    const { signal } = controller;

    setSelection(null);
    setSemantic({ status: "ranking" });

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
  const failure = semantic?.status === "failed" ? semantic.error : undefined;
  const noSemanticMatches = result?.notes.length === 0;
  const visibleNotes = loading || typing || failure ? [] : result?.notes ?? matchLocalNotes(library.notes, query);
  const searchAction = !loading && !typing && query && !result?.notes.length ? (
    <Action title="Search with AI" icon={Icon.Stars} shortcut={{ modifiers: ["cmd", "shift"], key: "return" }} onAction={search} />
  ) : null;
  const emptyTitle = failure ? "Search failed"
    : noSemanticMatches ? "No semantic matches"
    : library?.error ? "Couldn’t load notes"
    : query ? "No matching notes" : "No notes found";

  return (
    <List
      searchBarPlaceholder="Ask a question…"
      searchText={searchText}
      onSearchTextChange={editSearch}
      onSelectionChange={setSelection}
      selectedItemId={selection ?? undefined}
      isLoading={loading && !typing}
      filtering={false}
      isShowingDetail={visibleNotes.length > 0}
    >
      {ranking || answering ? (
        <List.EmptyView
          title={answering ? "Writing AI summary…" : "Ranking notes…"}
          icon={answering ? Icon.Stars : Icon.MagnifyingGlass}
        />
      ) : (
        <List.EmptyView
          title={typing ? "" : emptyTitle}
          description={typing ? undefined : failure ?? library?.error}
          actions={searchAction && (
            <ActionPanel>
              {searchAction}
              {(failure || noSemanticMatches) && <Action title="Show Local Matches" onAction={() => setSemantic(undefined)} />}
            </ActionPanel>
          )}
        />
      )}
      {!library && !typing && <List.Item id="loading" title="Loading notes…" />}
      {result?.answer && (
        <List.Item
          id="answer"
          title="AI Summary"
          icon={Icon.Stars}
          detail={<List.Item.Detail markdown={result.answer} />}
        />
      )}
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
              {searchAction}
            </ActionPanel>
          }
        />
      ))}
    </List>
  );
}
