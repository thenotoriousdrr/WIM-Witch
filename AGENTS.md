# Notes for contributors and coding agents

## Rules

- **Keep `WIMWitch.ps1` a single file.** It is published to the PowerShell Gallery as a script.
- **Support Windows PowerShell 5.1.** Don't use syntax that needs PowerShell 7.
- **Keep the classic interface.** Donna built it by hand and it stays, even when a newer one is added. Add options to it with the smallest change that works.
- **Keep the humor and the Star Trek references.** They are deliberate.
- **Never commit** ISOs, WIMs, updates, app packages, logs or image check reports.
- Save `WIMWitch.ps1` as UTF-8 with a BOM. Windows PowerShell 5.1 misreads its non-ASCII characters without one.

## Things that are easy to break

- **Log messages are read by code.** `Test-MountedImage` works out what a build did from the wording in the log. If you change a message, check that function too.
- **The image check exists twice.** `Test-MountedImage` and `Get-ImageCheckSummary` are in both `WIMWitch.ps1` and `tools\Test-WIMWitchImage.ps1`, because each has to work as a single file. A test fails if the copies differ.
- **The order of the build matters.** Inbox Apps follow the language packs. Component cleanup runs before .NET 3.5, which leaves pending operations that block it. The image check runs after **Pause before dismount**.
- **Don't mount an image just to fill a list.** It is slow. App Removal uses built-in lists for this reason.
- **PowerShell ignores case in variable names.** `$log` and the script's `$Log` are the same variable.

## Testing

Tests need Pester 6.2 or later, in Windows PowerShell 5.1:

```powershell
Invoke-Pester -Path .\Tests -Output Detailed
```

They load functions from `WIMWitch.ps1` and fake DISM, downloads and the interface. They
don't service a real image, so changes to a build also need a full build as administrator.

## Releasing

1. Update the version in both places in `WIMWitch.ps1`: `.VERSION` and `$WWScriptVer`.
2. Update the changelog in the script header and in `CHANGELOG.md`.
3. Run the tests, then a full build.
4. Merge to `master`, tag the commit, and publish that version to the PowerShell Gallery. Publish Patch Paladin first if the release needs a newer one.