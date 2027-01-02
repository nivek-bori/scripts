# AI Usage

- **Native gauges** Use Raycast's ring gauge in Daily Codex, Blob daily, Codex weekly, Claude order. The ring holds the provider icon, with the percentage and the provider/reset subtitle beside it. At quarter width, show one ring per page.
- **Daily ring** Percentage of today's allowance, with the allowance as the subtitle (`Codex · 11%`). Past it, say how far over. Prefix `~` when the midnight value is inferred; say `No baseline yet` on a neutral ring when no reading precedes midnight.
- **Progress** The native ring shows the left or used fraction, per preference. By what is left, more than 40% is green, more than 20% through 40% is yellow, and 0% through 20% is red. Unknown is neutral.
- **Detail** Group windows by provider. Show local reset timestamps, last successful reads, and recovery actions.
- **Unavailable data** Omit providers with a missing CLI, or signed out or without Keychain access and no reading. Mark stale values for present providers and suppress percentages once their reported reset has passed.
- **Icon** Authored 512 px PNG. Concentric rings represent quota windows.
- **Blob letter** `blob.svg` uses a centered 1.3-unit stroke on a 24-unit viewBox. Render `blob-letter.png` at 128 px using resvg; its visible bounds are 72×94 at (28,17), giving equal opposing margins. The prior ImageMagick SVG conversion clipped the shape and lost the counters.
