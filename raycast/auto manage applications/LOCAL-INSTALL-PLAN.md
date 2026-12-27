# Apply changes to the installed Raycast extension

## Confirmed cause
`npm run build` uses `ray build -e dist -o dist`, which updates project artifacts only. Raycast's actual copy at ~/.config/raycast/extensions/auto-manage-applications still contained the old command title and popToRoot.

## Resolution
Use `ray build -e dist` without an output override. The Raycast CLI writes to its installed extension directory and sends build-refresh to Raycast. This has been run successfully and the installed manifest and JavaScript now match the requested title and one-level navigation.

## Durable workflow
Add `install:local` to package.json: `npm run build:helper && ray build -e dist`. Document it in README as the way to apply local changes to Raycast. Preserve the distributable build command.

## Check
Read package.json to confirm the script and ensure README distinguishes distribution output from local installation. Installed command title and generated navigation have already been checked; no extra runtime tests needed for this documentation/script change.
