# Accessibility action visibility

- Track the installed helper's Accessibility status independently from app settings.
- After the helper is installed, check permission even when no app uses Auto Minimize; display the request action only when the check says permission is not granted, or when it cannot be checked. Never treat an error as granted.
- Refresh status after requesting permission, when selecting Auto Minimize, and while the view remains open so permission granted or revoked in System Settings is reflected without reopening the command. Avoid overlapping checks or updating state after unmounting; do not repeatedly show error notifications for background refreshes.
- Preserve the existing warning when configured Auto Minimize apps lack permission, and do not change the monitor, its settings, or other actions.
- Type-check and build only this extension, then register the updated Raycast command without replacing or restarting the helper. Verify visibility logic for granted, denied, and failed checks; report if UI verification is unavailable.
