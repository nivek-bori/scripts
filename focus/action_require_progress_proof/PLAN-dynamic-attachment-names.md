# Dynamic attachment labels

## Goal
In the one-stage proof panel, name attachments by their type. Show a plain type label when it appears once (`screenshot`, `video`); add stable 1-based numbers only when multiple attachments share that type (`screenshot1`, `screenshot2`). Recompute the full list after every successful addition or removal so the labels always match the current list.

## Naming rules
- Captured screenshots → `screenshot`.
- Captured still photos → `photo`.
- Any video evidence (screen recording, camera video, uploaded video) → `video`.
- Uploaded raster images → `image`.
- Other uploaded files → lowercase extension (`pdf`, `txt`, etc.), or `file` if there is no extension.
- A type with exactly one attachment has no number. A type with 2+ gets labels numbered in current attachment order, beginning at 1. Numbering is per type, not global.
- Preserve the original filename as metadata and show it on hover/title; do not change filenames or evidence passed to Codex.
- Classification uses capture kind and media evidence metadata/extension, not the display label. Video extensions match the supported video list in `media.lua`.

Examples:
- One screenshot + one video → `screenshot`, `video`.
- Screenshot + video + screenshot → `screenshot1`, `video`, `screenshot2`.
- Remove one screenshot from that list → remaining screenshot becomes `screenshot`, video stays `video`.
- Two PDF uploads → `pdf1`, `pdf2`.

## Implementation
1. In `action.lua`, classify each attachment's file type and build display names from the entire current session list on each render. Add type and source filename to the view snapshot; leave stored evidence unchanged.
2. In `clover.html`, use explicit type metadata for the attachment icon, render the generated label, keep original filename as the tooltip, and preserve safe text handling and accessible Remove labels.
3. Add meaningful model tests for one-per-type, same-type numbering, mixed types, after removal/renumbering, and unchanged evidence passed to review. Add UI tests for label, icon, tooltip, accessibility, and dynamic rerender after model updates.
4. Run only `action_require_progress_proof` tests relevant to the changed action/UI, inspect the final diff and `git diff --check`.

## Ownership
Worker owns `action_require_progress_proof/action.lua`, `clover.html`, and the relevant tests (`tests/action.lua`, `tests/clover.swift`). Do not change `media.lua`, `review.lua`, other actions, config, or runtime state. Parent reviews the implementation and validation. No commits.
