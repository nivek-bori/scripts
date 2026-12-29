# AI Usage

- **Paged tiles** Use Raycast's native tile layout in Codex, Blob, Claude order. At quarter- and third-width sizes, show one provider per page. Prioritize remaining percentage, then provider and window, then reset countdown.
- **Progress** A labeled ring shows the remaining fraction. More than 40% is green, more than 20% through 40% is yellow, and 0% through 20% is red. Unknown is neutral.
- **Detail** Group windows by provider. Show local reset timestamps, last successful reads, and recovery actions.
- **Unavailable data** Omit providers whose CLI is missing. Mark stale values for present providers and suppress percentages once their reported reset has passed.
- **Icon** Authored 512 px PNG. Concentric rings represent quota windows.
