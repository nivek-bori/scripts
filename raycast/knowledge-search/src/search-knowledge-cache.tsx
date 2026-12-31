import { Action, ActionPanel, Detail, environment, Form, Icon, List } from "@raycast/api";
import { mkdir } from "node:fs/promises";
import { useEffect, useState } from "react";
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

function Results({ query }: { query: string }) {
  const [notes, setNotes] = useState<Note[]>();
  const [answer, setAnswer] = useState<string>();
  const [failure, setFailure] = useState<string>();

  useEffect(() => {
    const controller = new AbortController();
    const { signal } = controller;
    async function search() {
      const found = await rankNotes(query, await loadNotes(), signal);
      setNotes(found);
      if (!found.length) return;
      try {
        await mkdir(environment.supportPath, { recursive: true });
        setAnswer(await writeAnswer(query, found.slice(0, 5), signal, environment.supportPath));
      } catch (error) {
        if (!signal.aborted) setAnswer(`Couldn't write an answer.\n\n${message(error)}`);
      }
    }
    search().catch((error) => {
      if (!signal.aborted) setFailure(message(error));
    });
    return () => controller.abort();
  }, [query]);

  const answering = Boolean(notes?.length) && answer === undefined;

  return (
    <List
      isLoading={(!notes && !failure) || answering}
      filtering={false}
      isShowingDetail={Boolean(notes?.length)}
    >
      <List.EmptyView
        title={failure ? "Search failed" : notes ? "No relevant notes" : "Searching notes…"}
        description={failure}
      />
      {notes?.length ? (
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

export default function Command() {
  const [query, setQuery] = useState<string>();
  const [error, setError] = useState<string>();

  if (query) return <Results query={query} />;

  return (
    <Form
      actions={
        <ActionPanel>
          <Action.SubmitForm
            title="Search Notes"
            icon={Icon.MagnifyingGlass}
            onSubmit={({ query }: { query: string }) => {
              const trimmed = query.trim();
              if (!trimmed) return setError("Write something to search for");
              setQuery(trimmed);
            }}
          />
        </ActionPanel>
      }
    >
      <Form.TextArea
        id="query"
        title="Question"
        placeholder="A question, problem, or prompt"
        error={error}
        onChange={() => setError(undefined)}
      />
    </Form>
  );
}
