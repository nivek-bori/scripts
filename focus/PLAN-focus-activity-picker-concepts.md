# Focus activity picker: five visual directions

## Goal

Create one editable design containing five full proof-window mockups that explore more enjoyable ways to select one of Focus's seven existing activities. Keep the comparison grounded in the current Clover-style proof panel so the selector can later replace the current dropdown without redesigning the capture and verification flow.

## Product context

- Activity options: Work, Meditation, Art, Read, Go, Journal, Learn.
- Existing selection feeds activity-specific fields. Work asks for a task and a small step; other activities receive a relevant summary prompt. Do not invent additional activity types or imply behavior that the app doesn't have.
- Existing visual language: warm off-white green panel, deep forest text, sage borders, DM Sans, round 12–22 px corners, green focus/accent. Selection is one step in a proof flow, followed by task details, evidence capture and Verify with Codex.
- Use the same representative state in every concept: Art selected, realistic task text, one concrete small step, evidence methods, primary verification button.

## Five concepts

1. **Snap carousel** — horizontal wheel/track, central selected activity snapped in a large tile, adjacent choices partially visible, clear previous/next controls and selected-state label. Selection by click/keyboard; motion is decorative and user-controlled.
2. **Activity garden** — seven varied, hand-drawn botanical-like activity marks in an uneven but orderly selection grid, each with label; chosen Art opens a small color/palette treatment. Keep illustrations inline SVG and restrained.
3. **Quest deck** — one featured activity card with a tactile next/previous deck affordance and compact row of seven progress pips/labels. Show the current activity and a short factual cue; avoid implying time or rewards.
4. **Orbit selector** — seven labelled activity chips around a central selected choice; selection state remains explicit and non-color-only, with an alternative linear control row so the unusual layout remains accessible.
5. **Mood board** — seven distinct selectable tiles grouped by visual texture/illustration rather than category semantics; selected card expands into the existing activity-specific field. Prioritize strong scanning over decorative clutter.

## Shared screen and constraints

- Build five artboards side by side in one design, all desktop-sized and visually comparable.
- Each includes app/window header, Activity heading, the activity control, applicable task/step fields, evidence capture options, and Verify with Codex action.
- Keep widths, copy, form values, and surrounding layout identical where possible; vary the selection interaction, not the downstream workflow.
- Use real button controls, visible selected states, focus indication and labels. No scripts or fake behavioral claims in the design.
- Keep the picker joyful through interaction shape, expressive but subtle illustration, and satisfying visual hierarchy, not gradients, emoji, excessive badges or generic card rows.

## Execution and review

- Create a private Space design titled “Focus · Activity Picker Concepts”.
- Read existing proof CSS for palette/typography and build each artboard with coherent Clover styling.
- Make the full five-artboard comparison in a single writeDesign call.
- Inspect returned lint/outline and revise only if structural or visual problems appear.
- Link the design in chat and name the interaction idea each artboard explores.
- Do not modify the running Focus code or reload Hammerspoon; this request is for design exploration only.
