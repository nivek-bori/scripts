# Focus v2 · ten visual directions

## Current scope — retained concepts, 2026-12-18

- Kevin retained 01 Aurora, 02 Enso, 04 Tide Poster, 08 Cutouts and 10 Window Light, and asked to continue only those.
- Review, fixes and exports cover these five directions only: 25 stage images and the existing Aurora motion study.
- Removed directions must not be restored. The original ten-direction brief below remains historical context.
- Final checks: independent visual review of the retained artboards, correct concrete findings, then export the retained stage images.
- Final polish: aligned Cutouts option labels, simplified its checking indicator, increased Aurora body copy to 15 px, strengthened Window Light status contrast, corrected Tide Poster's numeral alignment, and clarified that the action—not the verification wait—must take at least five minutes. Activity descriptions explain concrete benefits without guaranteeing mood changes.

## Brief (Kevin's words, 2026-12-18)

- Round 1: "generate full screen ui designs for something that causes me to slow down, take a breath, and realize that i dont need high dopamine stuff. negative space like a blur is fine to fill space if you just want to have a center thing. it should be visually pretty and captivating to draw my attention. then after the section that draws in my attention, preferablly some animation or something, show a screen with a similar visual language that shows options for better distractions or dopamine sources along with a text description of why they're better. generate 10 different styles and don't stop until you can't find issues in the ui designs. create an image for each section of the overall animation or progression. reference pintrest or other sources if you need inspiration for visually intersting things."
- Round 2, which replaces the flow: "this is focus v2, not the existing focus. use this plan instead: what is the system that I want? stage 1: something to make me become conscious 'become conscious' 'soft attention'. stage 2: a commitment to a more ideal action: input an action and a description of the action. verify that the action takes at least 5 minutes to do — how to choose action — how to make input bar not have high cost to input — how to make time to wait for verification still interesting and have my attention? stage 3: upload proof that the action was completed with 5 minutes of stuff — can keep the current system of uploading stuff. maybe move things into 2×2 grid and make it larger. misc: always have full screen control, either full screen ui or partial screen ui + hard blur on background."

## Deliverable

- One Blob design, "Focus v2 · Ten Directions", id `d_5bf8d5ee35479dfe9e65`.
- Ten rows, one per direction. Five artboards per row, one per section of the progression. 50 artboards.
- Design only. No change to Focus code, config, or Hammerspoon.

## The system, as five frames

| Frame | Stage | Job | Must show |
|---|---|---|---|
| `1a Notice` | 1 Become conscious | Interrupt softly. One slow focal visual in its seed state. | Headline, one line naming the distraction, stage marker. Nothing else. |
| `1b Breathe` | 1 Become conscious | The same visual at its peak (the inhale). The realization. | Breath cue, realization line, breath count "2 of 3", stage marker. |
| `2a Commit` | 2 Commit | Choose a better action and write it down cheaply. | Six suggestions, each with why it is better; one selected; Action and What it looks like fields filled from the pick; key hints; Commit button. |
| `2b Checking` | 2 Commit | Hold attention while Codex checks the action takes 5 minutes or more. | The pledge, "Codex is checking", one line of the checker's reasoning, a breath cue, the focal visual in motion. |
| `3 Proof` | 3 Proof | Upload proof of 5 minutes of it. | Recap of the pledge, four large capture tiles in a 2×2 grid, attachments, Verify with Codex. |

Answers to the open questions, which every direction carries and some vary:

- How to choose the action: six suggestions that are slower rewards, each with one honest line on why it beats the feed. One is always preselected, so Enter alone commits.
- Cheap input: picking a suggestion fills both fields; number keys 1–6 pick; Tab accepts the suggested details; focus starts in Action. Directions vary the shape (list, index grid, bands, ring, TUI menu, tickets, recents, sentence with blanks).
- Interesting wait: the stage 1 visual comes back and keeps moving, the pledge stays in view, and one line of the checker's reasoning shows what it has worked out so far. No spinner, no percent.
- Proof: the current four capture methods (Screenshot, Camera with Photo | Video, Record screen, Upload), as large tiles in a 2×2 grid.
- Full-screen control: eight directions are full-screen UIs; 01 Aurora and 05 Seedling are a partial UI over a hard-blurred, dimmed screen.

## Shared content (sample content, the same in every direction)

Keep the meaning and the sample facts. A direction may change voice (Terminal is lowercase; Tide Poster is uppercase) but not what is said.

- Distraction caught: YouTube.
- `1a`: headline "Notice." · line "You were about to open YouTube."
- `1b`: cue "Breathe in." · line "The pull is loud. It isn't a need." · count "Breath 2 of 3".
- `2a`: heading "Choose something slower." · sub "Five minutes or more. Pick one, or write your own."
  - 1 Read — "A slow pull instead of a quick hit. You close the book calmer than you opened it." (selected)
  - 2 Walk — "Moving shifts your state faster than a feed does, and a walk ends on its own."
  - 3 Draw — "A reward you make yourself. The page is still there when you're done."
  - 4 Meditate — "Sit with the urge and watch it fade. It gets quieter each time you do."
  - 5 Journal — "Put the restlessness into words. Once it has a name, it loosens."
  - 6 Learn — "Curiosity pays back. Ten minutes in, you know something you didn't."
  - Field "Action": "Read Dune" · field "What it looks like": "Chapters 12 and 13 on the couch, phone in the other room."
  - Hints: "1–6 pick", "tab fill in the details", "esc clear" · button "Commit" (Enter).
- `2b`: heading "Checking it takes five minutes." · pledge "Read Dune — Chapters 12 and 13 on the couch, phone in the other room." · label "Codex is checking" · reasoning "Two chapters is about 25 minutes." · cue "Breathe out while it finishes."
- `3`: heading "Show what you did." · sub "Read Dune, chapters 12 and 13. Your proof should cover five minutes or more."
  - Tiles, in this order: Screenshot ("What's on the screen right now", state: 1 added) · Camera ("A photo or a silent video", Photo | Video switch with Photo on, state: 1 added) · Record screen ("The whole screen, until you stop") · Upload ("Any file from this Mac").
  - Attachments: chips "screenshot" and "photo", each with a remove ×; "2 of 5 attachments".
  - Button "Verify with Codex".
- Stage marker on all five frames, in the direction's own idiom: "1 Notice · 2 Commit · 3 Proof", current stage marked by more than colour where possible.

## Canvas and build rules

- Artboard: 1440 × 936 (the aspect of Kevin's 2560 × 1664 MacBook display), `overflow: hidden`, `position: relative`.
- Names, exactly: `NN Name · 1a Notice`, `NN Name · 1b Breathe`, `NN Name · 2a Commit`, `NN Name · 2b Checking`, `NN Name · 3 Proof` (for example `02 Enso · 1a Notice`).
- Position: one `writeDesign` call per direction with all five artboards as top elements and `x: 0`, `y: (NN − 1) × 1400`. The canvas then places them left to right with a 100 px gap (x = 0, 1540, 3080, 4620, 6160).
- Reference for structure and quality: row 01 Aurora, already in the design. Read its artboards before writing (`readDesign` with `node` `614f4b4f`, `c9df89c8`, `2f79b615`, `798d0fb2`, `4d59b0d3`).

What the renderer does (measured on row 01):

- Works: `filter: blur()`, radial and linear gradients, inline SVG with `<filter>` (`feTurbulence`, `feColorMatrix`, `feDisplacementMap`, `feGaussianBlur`), `<input value>`, `<button>`, `<label>`, Lucide icons as `<svg data-icon="name" style="width; height; color">`, Google Fonts by `font-family`, absolute positioning, grid and flex.
- Mustache `data`: one template for the five frames with per-frame sections (`{{#breathe}}…{{/breathe}}` renders only where that frame's data has it) keeps the shared backdrop written once.
- Rules to keep: one `<style>` per call with a class prefix unique to the direction (`en-`, `mo-`, …); no `::before`/`::after`, no `@keyframes`, no `@media`, no scripts; compound class selectors (`.x.on`) are fine, avoid sibling combinators; every SVG `id` (filters, gradients, clips) unique across the whole design, so prefix it with the direction and frame (`en-1a-rough`); buttons and inputs need explicit `border`, `background`, `font-family`, `color`, `margin: 0`.
- Grain: `<svg width="1440" height="936"><filter id="…"><feTurbulence type="fractalNoise" baseFrequency="0.9" numOctaves="2" seed="N"/><feColorMatrix type="saturate" values="0"/></filter><rect width="1440" height="936" filter="url(#…)"/></svg>` at opacity 0.06–0.12.
- Hard-blurred screen (01 and 05 only): a 4 × 3 grid of saturated rounded rectangles larger than the artboard, `filter: blur(72px)`, opacity about 0.6, under a dark tint layer.

Design rules that hold for every direction:

- One focal point per frame. Stage 1 frames carry almost no UI.
- Body text 15 px or more; whys 14.5 px or more; nothing under 12 px. Text contrast 4.5:1 or better (3:1 from 24 px), measured against what is actually behind it.
- Capture tiles are large: each at least 400 × 170 px.
- No emoji, no lorem ipsum, no captions about the design, no numbers nobody needs. Icons are Lucide. Illustration is inline SVG. The only photo is in direction 10.
- The five frames of a row share one visual language: same palette, type pair, focal motif, and stage marker.
- The focal motif must visibly progress 1a → 1b, shrink to a mark in 2a and 3, and return in motion in 2b.

## The ten directions

Research references for each (two per direction, with traits) are in the Focus v2 · Visual References session's report; the traits worth using are folded in below.

### 01 Aurora — built (row y = 0)

- Mode: partial UI over a hard-blurred screen. A centred column floats on the blurred, dimmed desktop.
- Look: warm orb of light (cream → apricot → rose) with a halo and one hairline ring, film grain, Instrument Serif over Geist, apricot `#FFC79A` as the one accent on `#0C0E12`.
- Progression: orb 88 px → 360 px → 40 px mark → 200 px inside a progress ring → 40 px mark.
- Choose: two-column numbered list with hairlines. Input: one two-row bar. Wait: ring fills around the breathing orb.

### 02 Enso — ink on paper (row y = 1400)

- Mode: full-screen. Asymmetric, left-aligned, wide margins (content starts at x = 160).
- Palette: paper `#F2ECDF`, paper shade `#E7DFCE`, sumi ink `#1C1A17`, wash `#5E574C` for secondary text, vermilion `#B93A24` (seal, selection, Commit), hairline `rgba(28,26,23,.18)`. Paper grain at 0.08.
- Type: Shippori Mincho (display) over Zen Kaku Gothic New (UI).
- Focal motif: an enso brushed in SVG. Build it from 5–7 concentric arcs of one circle (radii differing 2–10 px, stroke widths 3–34 px, round caps, opacities .55–1), roughened with `feTurbulence` + `feDisplacementMap` (scale about 6) so edges look dry-brushed. Heaviest where the brush lands (about 7 o'clock), thinning into dry streaks at the end; left open by 15–25° at the upper right. A few splatter dots near the end of the stroke.
  - `1a`: only the brush landing: one fat, slightly irregular ink dab (about 60 × 44 px) where the circle will start, a 430 px circle's worth of empty paper above it, centred near (860, 420). Words bottom-left.
  - `1b`: the stroke has travelled about 55% of the circle.
  - `2a`: complete enso as a 96 px mark beside the heading.
  - `2b`: enso 320 px at about 85%, its end still wet (darker, heavier), closing as the check runs.
  - `3`: complete enso as the mark.
- Seal: a vermilion rounded square (44 px, rotated 2°) with 間 (ma, the pause between things) reversed out in paper colour. Stage marker: 一 Notice · 二 Commit · 三 Proof, set vertically at the right edge, current stage in ink with a vermilion dot, the others in wash.
- Choose: six rows like a tea-house menu, name in Mincho 30 px at left, why at right, hairlines between, the selected row marked by a vermilion dot and heavier name. Input: a paper slip (a tall narrow card in paper shade with a hairline border) at the right holding Action and What it looks like; Commit is a vermilion button with paper-colour text.
- Wait: the slip sits at left with an empty dashed seal outline; the enso brushes itself at right; reasoning below it. In `3` the slip shows the seal stamped.
- Proof: tiles like shoji panes: paper shade fill, 1.5 px ink border, square-ish corners (4 px); added state = vermilion dot + "1 added". Verify button in ink with paper text.

### 03 Moon — a moon that waxes (row y = 2800)

- Mode: full-screen. Asymmetric: moon right of centre, words bottom-left.
- Palette: sky `#0B1020` to `#141C38` near the bottom (a sky gradient, top to bottom), moon `#F1E9D2`, crater `#CFC6AC`, text `#EFE9DA`, muted `rgba(239,233,218,.76)`, gold `#E9C46A` (selection, Commit). No purple.
- Type: Cormorant Garamond (display, 300–500, italic for the realization line) over Jost (UI).
- Sky: 50–60 stars from a fixed list, mostly 1–1.5 px dots at .4–.9 opacity, four or five small four-point sparkles; keep them out from behind text.
- Focal motif: SVG moon. Lit disc in cream with five or six soft craters and slight limb shading; the phase is made by a sky-coloured ellipse over it (terminator); a hairline outline of the full disc at .25 so the dark part still reads as moon.
  - `1a`: thin waxing crescent, r = 110, centred near (960, 360). "Notice." bottom-left at about 120 px, light weight.
  - `1b`: waxing gibbous (about 65% lit), r = 190.
  - `2a`: half moon as a 64 px mark; each of the six suggestions has a small moon glyph in a successive phase (crescent → full) as its marker, 3 × 2, name in Cormorant 32 px, why beneath; selected one ringed in gold.
  - `2b`: r = 150, nearly full (about 88%): the lit part is the check's progress.
  - `3`: full moon as the mark.
- Input: two underlined fields without boxes, values in Cormorant 26 px, labels in Jost 12 px caps; a small mic hint "hold space to say it" beside the key hints. Commit: gold pill, dark text.
- Stage marker: three small moons (crescent, half, full) with labels, bottom-right; current one in gold with its label brighter.
- Proof: tiles with a hairline cream border (1 px at .3), fill `rgba(241,233,210,.05)`, 20 px radius; added = gold border + check.

### 04 Tide Poster — Swiss type that breathes (row y = 4200)

- Mode: full-screen. Strict 12-column grid, 60 px margins, 24 px gutters, square corners everywhere.
- Palette: paper `#EDE8DC`, ink `#14140F`, cobalt `#1E3FD0`, muted `#55554B`, rules `rgba(20,20,15,.2)`.
- Type: Archivo only. Display uppercase 800–900, tracking −0.03em, line-height 0.9; light 300 where the type "exhales"; UI 400/500; numerals tabular. Small 11 px caps annotations with index numbers (01, 02…) like poster metadata.
- Focal motif: the tide, a cobalt field whose height changes with the breath, and the type that sits in it.
  - `1a`: cobalt floods the whole frame. "NOTICE." in paper, 900 weight, about 300 px, bottom-left, bleeding slightly off the left edge is fine. Annotation top-left: "You were about to open YouTube."
  - `1b`: the tide has gone out to the lower 45%. Above it on paper, "BREATHE" in weight 300 with its seven letters spread one per column pair across the full width; in the cobalt below, "IN." at about 220 px in paper, plus the realization line and "BREATH 2 OF 3".
  - `2a`: paper. Heading top-left across eight columns at 64 px. Index grid 3 × 2 with a 2 px ink rule on top and hairlines between: numeral (01–06) in cobalt 56 px, name 28 px, why 14.5 px in sentence case. Selected cell is solid cobalt with paper text. The tide is a 210 px cobalt band at the bottom holding the two fields (labels in 11 px caps, values 22 px, thin paper rules) and a paper-coloured Commit button with ink text.
  - `2b`: paper. The estimate as giant numerals: "25" in ink at about 420 px with "MIN, ESTIMATED" beside it and a small "MINIMUM 05" marker on a rule; the pledge and "CODEX IS CHECKING" in a 300 px cobalt band at the bottom with the reasoning line.
  - `3`: paper. Heading top-left. The 2 × 2 grid is one large rectangle divided by an ink cross (2 px), quadrants without radius; added quadrants are solid cobalt with paper text and "1 ADDED". Verify is a full-width ink bar. The tide is a thin 60 px cobalt band at the very bottom carrying the stage marker.
- Stage marker: "01 NOTICE — 02 COMMIT — 03 PROOF" on the top rule (in the bottom band on `3`), current one in heavier weight with a filled square before it.

### 05 Seedling — the Clover panel grown up (row y = 5600)

- Mode: partial UI over a hard-blurred screen: a centred panel, 1080 × 780, 28 px radius, on the blurred grid under a green-black tint `rgba(14,26,19,.5)`. Panel `#F5F2E7`, 1 px border `#D9DCC9`, shadow `0 40px 120px rgba(6,16,10,.5)`.
- Palette: forest `#1F3A2B` (text, primary), leaf `#4E7D5B`, sage `#8FA98F`, soil `#A9744B`, tile `#ECE9D9`, muted text `#4F6355`.
- Type: DM Serif Display (display, italic for sub-lines) over DM Sans (UI). This is the direction closest to today's Clover panel.
- Focal motif: a botanical line drawing in SVG. Single 1.75 px forest stroke, round caps and joins; flat sage/leaf fills at 35–55% sitting slightly off the lines like misregistered print; a hand-drawn soil line with a few short dashes under it. L-shaped crop marks at the illustration's corners and a tiny vertical caption "Specimen · five minutes" on its margin.
  - `1a`: a seed (almond shape) just under the soil line with one root hair; nothing above ground. Words in the panel's left column, drawing in the right column (about 420 px wide).
  - `1b`: the sprout is up about 220 px with two cotyledon leaves open and three roots below.
  - `2a`: a 56 px sprig as the mark.
  - `2b`: the plant beside a thin stake with one tick labelled "5 min"; the plant's top leaf is above the tick and a bud is forming.
  - `3`: the plant in flower (one small soil-coloured bloom) as the mark.
- Choose: an "Again" row of three recent commitments as one-tap pills ("Read Dune", "Sketch the oak outside", "Walk to the park and back"), then the six suggestions as two columns of list rows with a small Lucide icon (book-open, footprints, pencil, leaf, notebook-pen, graduation-cap), name, why; hairlines, no cards. Selected row has a forest dot and bold name.
- Input: two boxed fields (fill `#FFFDF6`, 1.5 px sage border, 12 px radius), Commit in forest with cream text.
- Proof: tiles `#ECE9D9`, 1.5 px sage border, 18 px radius; added = forest border + leaf-green check. Verify in forest.
- Stage marker: three small leaves with labels in the panel's footer; current one filled.

### 06 Horizon — banded sunrise (row y = 7000)

- Mode: full-screen. Flat bands, hard edges, no gradients inside a band. Paper grain at 0.08 for a printed feel.
- Palette: night `#1D2A44`, plum `#4A3558`, rose `#C96F6A`, coral `#EE8D5F`, amber `#F4B860`, cream `#F6E7C8`, sun `#F7C35A`, sea bands from `#2F6F84` down to `#173B52`, text on dark `#FBF3E0`, text on light `#2A2433`.
- Type: Bricolage Grotesque (display 700–800, tight; UI 400/500).
- Focal motif: a stripe sun on a horizon at about y = 560. The sun is a circle whose lower half is cut by horizontal gaps that thicken toward the bottom (2, 4, 6, 8, 10 px). The sky is five or six horizontal bands; the sea is five bands with the sun's reflection as short rounded bars that narrow with distance.
  - `1a`: before dawn. Sky bands night → plum → rose at the horizon; only the top sliver of the sun (r = 150) shows. Words top-left in cream.
  - `1b`: the sun is about 60% up (r = 190), bands warm to rose → coral → amber, reflection longer.
  - `2a`: day. Sky is cream and amber in the top 330 px with the heading at left and a small sun (r = 64) at right. The sea's six bands (each about 62 px, darkening downward) are the six suggestions: number, name 26 px bold, why 15 px, in cream; the selected band is amber with dark text. Under the sea, a cream "shore" band holds the two fields and a dark Commit button.
  - `2b`: the sun is rising past a thin line across the sky labelled "5 min"; its top is above the line. The pledge and status sit in the sea.
  - `3`: full day, small sun. Tiles are flat cream panels with a 2 px dark outline and 10 px radius on the sea; added = amber fill. Verify is dark with cream text.
- Stage marker: top-right, "1 Notice — 2 Commit — 3 Proof", current one underlined and brighter.

### 07 Ripple — still pond from above (row y = 8400)

- Mode: full-screen.
- Palette: water `#0E2A2C` to `#081A1C` at the edges (radial), ring `#BFE3D7` at opacities .15–.8, text `#E6F2EC`, muted `rgba(230,242,236,.76)`, koi `#F2955A` as the single accent (the drop, selection, Commit).
- Type: Outfit, display in weight 200–300, labels in caps with wide tracking.
- Focal motif: concentric rings in SVG, 1–1.5 px strokes, spacing growing outward, opacity fading outward. A few faint long curved highlights for the water's surface.
  - `1a`: one drop: a koi dot (r = 5) and two tight rings (r = 18, 34) at (720, 400). Words under it.
  - `1b`: nine rings out to r = 520, running off the frame.
  - `2a`: ring centre at the right (about x = 1020, y = 440). Left column: the six suggestions as a list with whys. Inside the innermost ring (r about 215): the two fields stacked and centred, and Commit below them, so the commitment is the stone about to be dropped. A hairline links the selected suggestion to the ring.
  - `2b`: the pledge sits at the centre and rings radiate from it; one ring in koi is the wave now travelling out. Status below.
  - `3`: two faint wide rings centred on the middle of the 2 × 2 grid, passing behind the tiles. Tiles: 1 px ring-colour border at .35, transparent fill, 28 px radius; added = koi border + check.
- Stage marker: bottom-left, three small ring glyphs (one, two, three rings) with labels; current one in koi.

### 08 Cutouts — paper shapes that make room (row y = 9800)

- Mode: full-screen.
- Palette: paper `#F4EBDD`, ultramarine `#2B3FB8`, coral `#F0624D`, mustard `#F2B63C`, sage `#7FA88B`, plum `#6B2D5C`, ink `#1E1B2E`. Flat fills, no strokes, each shape rotated a degree or two; a 1 px lower shadow at .08 so shapes read as paper.
- Type: Caprasimo (display) over Figtree (UI).
- Focal motif: cut-paper shapes drawn as SVG paths: algae and leaf fronds with lobes, arches, half circles, wobbly circles, a four-lobed flower, a squiggle. A slight `feDisplacementMap` wobble on edges is welcome.
  - `1a`: crowded: 14–16 shapes jostle in from every edge and overlap, leaving a small clearing in the middle with "Notice." in it.
  - `1b`: the shapes have drifted out to the edges, half off the canvas; a wide calm clearing holds "Breathe in." at about 120 px.
  - `2a`: the six suggestions are six cut-paper tickets of different shapes and colours (pill, arch, blob, scalloped circle, leaf, rectangle with a wavy edge) carrying the name in Caprasimo, each with its why beside it in ink, 3 × 2. The selected one has a small hand-cut star tucked on its corner. The two fields sit on a pale paper strip (`#FFFAF0`) across the bottom; Commit is a coral pill with ink text.
  - `2b`: a big ultramarine cut-out "5" with small shapes circling it as if settling into place; pledge and status beside it.
  - `3`: the four tiles are four large hand-cut rectangles (edges slightly off-square) in ultramarine (paper text), coral, mustard, and sage (ink text); added = a small star sticker and "1 added". Verify in ink.
- Stage marker: three small shapes (circle, arch, star) with labels, bottom-centre; current one filled in coral, the others outlined in ink.

### 09 Terminal — phosphor TUI (row y = 11200)

- Mode: full-screen.
- Palette: screen `#0B0A08`, amber `#FFB000`, bright `#FFD27A`, dim `#B37A00`, rule `#3A2C0A`. Scanlines (`repeating-linear-gradient`, 2 px period, opacity .06) and a soft dark vignette. No glow heavy enough to blur the text.
- Type: JetBrains Mono only, 400/500/700, everything lowercase. Hierarchy by brightness and inverse video.
- Focal motif: a shaded ASCII sphere that grows. Use the three precomputed spheres in `.build/4d588ac7-focus-v2/ascii-spheres.txt` exactly; one element per line, `white-space: pre`, `line-height: 1.2em`, leading spaces as U+00A0.
  - `1a`: top-left, dim: `$ open https://youtube.com` then `^C  caught by focus`. Centre: the small sphere at about 22 px. Under it: `notice.` and `you were about to open youtube.`
  - `1b`: the large sphere at about 20 px; `breathe in` with a block bar `████████░░░░ 4s`; the realization line; `breath 2/3`.
  - `2a`: two panes with 1 px rule borders and titles set into the border. Left "suggestions": six rows `1  read` + why on a dim second line, the selected row in inverse video with a `>` cursor. Right "commit": `action` and `looks like` fields with a block cursor after the action, then the key hints and `[ commit ↵ ]` in inverse video. Small sphere as the mark, top-right.
  - `2b`: left, a log: `$ focus verify --min 5m` / `✓ read the plan` / `✓ two chapters of dune ≈ 25 min` / `… comparing with the 5 min minimum` and a block cursor; right, the medium sphere and `breathe out while codex finishes`. Pledge above the log.
  - `3`: `proof` heading and recap; four bordered boxes 2 × 2 with a Lucide icon in amber, `[s] screenshot`, `[c] camera` with `photo | video` (photo in inverse), `[r] record screen`, `[u] upload`, hints dim; added = bright border and `✓ 1 added`. Line `attached: screenshot, photo  (2/5)`. Verify: a full-width inverse bar `verify with codex ↵`.
- Stage marker: a tmux-like status bar along the bottom: `1:notice  2:commit  3:proof`, current one in inverse video with `*`.

### 10 Window Light — a photograph that comes into focus (row y = 12600)

- Mode: full-screen photograph with editorial type.
- Picture: `/Users/kevinboriboonsomsin/Github/scripts/focus/.build/4d588ac7-focus-v2/window-a.png` (1536 × 1024; plain taupe wall on the left half, a sunlit patch with leaf and window-frame shadows on the right). Use it as an `<img>` covering the artboard (`object-fit: cover`). `window-b.png` beside it is a spare.
- Palette, taken from the picture: wall shadow `#7C6C58`, sunlit plaster `#F0D9A8`, cream text `#FBF4E6`, ink `#26211B`, ochre `#E7B866` (selection, Commit, with ink text).
- Type: Newsreader (display, 300–500, italic for the realization line) over Hanken Grotesk (UI).
- Focal motif: the light itself.
  - `1a`: the picture heavily blurred (`filter: blur(26px)`, scaled 1.08 so its edges stay covered) and dimmed (a `rgba(30,24,18,.35)` layer). Words at left in cream, about 110 px.
  - `1b`: the same picture sharp and bright, no dimming. Words at left on the plain wall under a soft left-to-right scrim (`rgba(38,31,24,.45)` fading to transparent by x = 760) so cream text holds 4.5:1.
  - `2a`: picture sharp; a cream paper panel (`#F7F0E1`, about 600 px wide, full height, docked left, a hairline at its right edge) holds everything, leaving the sunlit patch clear at right. Choose and input are one sentence with blanks, set large in Newsreader: "I will" + underlined "Read Dune" + "—" + underlined "chapters 12 and 13 on the couch, phone in the other room." Under it the six suggestions as a quiet list with whys; the selected one has an ochre marker bar and ink bold name. Commit in ochre.
  - `2b`: picture sharp, full bleed, with the left scrim. The pledge as one large italic sentence at left; "Codex is checking", the reasoning line and the breath cue under it. A thin ochre line under the pledge is drawn about 80% of its width, as the check's progress.
  - `3`: the paper panel again, wider (about 760 px), holding recap, the 2 × 2 tiles (fill `#FFFBF1`, 1 px `#D9CDB6` border, 16 px radius; added = ochre border + check), attachments, and Verify in ink with cream text.
- Stage marker: bottom-left of the text column, "1 Notice · 2 Commit · 3 Proof", current one with an ochre dot before it.

## Process

1. Lead (this session): plan, shared content, row 01 as the reference, picture and ASCII assets, final review.
2. Nine helpers on Claude Opus 5.5, one direction each (02–10), in parallel. Each: read this file and the designs skill, read row 01, write its five artboards in one `writeDesign` at its row, then look at each artboard alone (`readDesign` with `node` and `picture: true`), fix with `editDesign`, and repeat until its own checklist passes (three rounds at most). It touches only its own five artboards and starts no other sessions.
3. Lead reviews every artboard at full size, fixes what it finds, adds row titles.
4. Independent read-only verifier passes over all 50 artboards; fix; verify again until a pass returns no findings.

## Acceptance checklist (per row)

- [ ] Five artboards, 1440 × 936, named and placed as specified.
- [ ] Every frame keeps full-screen control: a full-screen UI, or a panel over the hard-blurred screen.
- [ ] `1a` and `1b`: one focal visual, at most two text lines plus the breath count, and the visual clearly grows from 1a to 1b.
- [ ] `2a`: six suggestions each with its why; one selected; both fields filled; key hints; Commit.
- [ ] `2b`: pledge, "Codex is checking", reasoning line, breath cue, focal visual in a motion state.
- [ ] `3`: recap; four tiles 2 × 2, each at least 400 × 170; Screenshot and Camera show added; Camera has Photo | Video; two attachment chips; "2 of 5 attachments"; Verify with Codex.
- [ ] Stage marker on all five frames.
- [ ] No text cut off, overlapping, or pressed against an edge; nothing unintended outside the artboard; lints empty or explained.
- [ ] Contrast 4.5:1 for text (3:1 from 24 px).
- [ ] Shared content used as written; no emoji, lorem ipsum, or filler.
- [ ] The row reads as one visual language, distinct from the other nine.
