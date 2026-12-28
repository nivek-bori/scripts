# Auto Manage Applications background work

- The one-second observation clock, foreground checks, and action-time validation still apply.
- Each tick queries macOS by bundle ID for enabled timed rules. Open needs current presence. Quit and Minimize also need a launch identity. Screen-off cleanup keeps its separate display-triggered checks.
- Successful configuration parses are reused while the source path and full file stamp match. Actions and asynchronous Auto Open completion validation perform a full configuration read.
- In the Swift tests, 101 unchanged configuration observations invoke the full reader once. A forced read, an atomic replacement, and a same-size edit each trigger a fresh read.
- The standalone Swift tests also cover invalid or missing configuration, timer resets, and action retries.
