# Patch Paladin

[Patch Paladin](https://github.com/thenotoriousdrr/PatchPaladin) is the PowerShell module WIM Witch uses to find and download updates from
the Microsoft Update Catalog. It replaces OSDSUS and OSDUpdate.

To install or update it, click **Install / Update** on the **Update Catalog** tab. You don't need to
restart WIM Witch. The button is only on when there is something to install, or when the check of the
PowerShell Gallery failed and you can try again.

You can also install it yourself, in Windows PowerShell running as administrator:

```powershell
Install-Module PatchPaladin
```

Restart WIM Witch if you install it this way. On the command line, `-UpdatePoShModules` installs or
updates it before the downloads when used with `-DownloadUpdates`. WIM Witch never updates it by itself.

## Without the PowerShell Gallery

If **Current Version** shows **Check Failed**, the log says why. Repositories are registered
separately for each account, so check with the account that runs WIM Witch:

```powershell
Get-PSRepository
```

If `PSGallery` is missing and your organization allows it, add it with
`Register-PSRepository -Default`. If the Gallery is blocked, copy the module instead:

1. Download the ZIP from [GitHub](https://github.com/thenotoriousdrr/PatchPaladin).
2. Open its **Properties**, tick **Unblock**, and extract it.
3. Copy the contents to `C:\PatchPaladin`, so that `C:\PatchPaladin\PatchPaladin\PatchPaladin.psd1` exists.
4. Restart WIM Witch.

This copy is only used when no version is installed. To update it, copy the new version over it.

## Which copy is used

When WIM Witch starts, it uses the first of these that it finds:

1. A copy that is already loaded in the PowerShell session
2. The newest installed `PatchPaladin` module
3. `C:\PatchPaladin\PatchPaladin\PatchPaladin.psd1`

Windows 11 cumulative updates also need it when they are applied, whichever source
downloaded them.