# Interval chooser implementation plan

- Replace the four per-app duration actions with one **Change Interval** action that pushes a Raycast list. List 1, 3, 5, and 15 minutes, followed by **Custom Interval…**, which pushes a numeric input form.
- Accept any positive, finite number of minutes, including fractions, up to the largest value that can safely convert to seconds. Reject zero, negative, nonnumeric, and overflow values with an inline error. Show the existing interval and update only the selected application, retaining its mode and preserving unrelated settings.
- Update the JSON validator and Swift monitor to use floating-point minute durations while preserving compatibility with existing integer settings. Changing one interval restarts only that app's timer. Do not migrate, replace, or otherwise edit the user's stored settings.
- Extend focused timing and config tests for fractional, arbitrary, and invalid values. Run the Swift tests, TypeScript check, and Raycast build. Update the README. Register the updated command and update its own existing monitor; do not act on other services or apps.
