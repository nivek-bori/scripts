# Apply changes to the installed Raycast extension

## Confirmed cause

`npm run build` uses `ray build -e dist -o dist` and writes project artifacts. `ray build -e dist` writes to Raycast's installed extension directory and sends `build-refresh`, which only updates an already registered extension. A successful build alone leaves a fresh checkout unregistered.

## Resolution

`npm run install:local` builds the helper and installed extension, then requests persistent registration with the CLI's `build-success` notification. The notification identifies the extension by its manifest name and uses the absolute project root as `cwd`.

## Durable workflow

Run `npm run install:local` for a first install or to apply local updates. The supported development workflow also persists registration. Run `npm run dev`, wait for the build to succeed, then press Ctrl-C. Keep the registered project directory available at its original path. No ongoing development server is needed.

## Check

Run `node --test tests/register-local.test.cjs` to check the notification arguments and failure propagation with a mocked subprocess. `Raycast registration requested` confirms macOS accepted the URL. Verify native discovery and launch by opening **Auto Manage Applications** in Raycast.
