# AI Usage

- **Compact rows** Native Raycast typography in provider order. Prioritize remaining percentage, then provider and window, then reset countdown.
- **Progress** A labeled ring shows the remaining fraction. Green, orange, red, and neutral reinforce a number or explicit status.
- **Detail** Group windows by provider. Show local reset timestamps, last successful reads, and recovery actions.
- **Unavailable data** Omit providers whose CLI is missing. Mark stale values for present providers and suppress percentages once their reported reset has passed.
- **Icon** Authored 512 px PNG. Concentric rings represent quota windows.
