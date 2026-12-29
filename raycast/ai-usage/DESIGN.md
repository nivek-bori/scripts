# AI Usage

- **Native gauges** Use Raycast's ring gauge in Codex, Blob, Claude order. The ring holds the provider icon, with remaining percentage and the provider/reset subtitle beside it. At quarter width, show one provider per page.
- **Progress** The native ring shows the remaining fraction. More than 40% is green, more than 20% through 40% is yellow, and 0% through 20% is red. Unknown is neutral.
- **Detail** Group windows by provider. Show local reset timestamps, last successful reads, and recovery actions.
- **Unavailable data** Omit providers whose CLI is missing. Mark stale values for present providers and suppress percentages once their reported reset has passed.
- **Icon** Authored 512 px PNG. Concentric rings represent quota windows.
