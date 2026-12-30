import { Action, ActionPanel, Detail, environment, Form, Icon, List, useNavigation } from "@raycast/api";
import { mkdir } from "node:fs/promises";
import { useEffect, useState } from "react";
import { loadNotes, rankNotes, readable, writeAnswer, type Note } from "./search.ts";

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
  const [selected, setSelected] = useState("answer");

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
      isShowingDetail={Boolean(notes?.length) && selected === "answer"}
      onSelectionChange={(id) => setSelected(id ?? "answer")}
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
                actions={
                  <ActionPanel>
                    <Action.Push title="Show Note" icon={Icon.Document} target={<NoteView note={note} />} />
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
  const { push } = useNavigation();
  const [error, setError] = useState<string>();

  return (
    <Form
      actions={
        <ActionPanel>
          <Action.SubmitForm
            title="Search Notes"
            icon={Icon.MagnifyingGlass}
            onSubmit={({ query }: { query: string }) => {
              if (!query.trim()) return setError("Write something to search for");
              push(<Results query={query.trim()} />);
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
