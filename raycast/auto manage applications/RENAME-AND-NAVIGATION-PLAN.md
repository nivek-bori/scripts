# Rename to Auto Manage Application and preserve search results

## Goal
Rename the Raycast extension's displayed product name from “Auto Manage Applications” to “Auto Manage Application”, and after choosing an interval, return to the filtered application results instead of Raycast's root.

## Naming scope
- Change the Raycast extension title, README title and user-facing headings/messages, and user-facing helper log prefix to the singular name.
- Keep the Raycast extension package slug, command identifier, icon filename, LaunchAgent label, helper filename, and Application Support directory stable. Those names identify the existing installation and user settings; changing them would create a second extension/service or strand the current config instead of renaming its displayed title.
- Keep “Manage Applications” as the command name: this is the existing action users invoke and it names the command rather than the extension.

## Interval navigation
- After an interval is successfully saved, close only the Change Interval list with Raycast's back navigation.
- Do not call `popToRoot`; that discards the application search/results context.
- Preserve the selected result filter and existing list state using the Raycast navigation API supported by the installed `@raycast/api` version.
- If the save fails, remain in the interval chooser as today.

## Files
- `package.json`: update displayed extension title only; retain slug and command identity.
- `src/manage-applications.tsx`: replace user-facing plural product title and return one navigation level after interval save.
- `swift/Monitor.swift`: update the log prefix only.
- `README.md`: use the singular product name in headings and descriptions while documenting the stable on-disk support directory as an implementation path.

## Acceptance checks
- Search for remaining user-facing “Auto Manage Applications” wording; only compatibility paths/identifiers and explicit legacy references may remain.
- TypeScript compile and Raycast dev build to verify the navigation API is available.
- Do not install or launch the extension as part of this change.
