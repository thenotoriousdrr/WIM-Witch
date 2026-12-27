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

When WIM Witch starts, it uses the first of these that it finds:

1. A copy that is already loaded in the PowerShell session
2. The newest installed `PatchPaladin` module
3. `C:\PatchPaladin\PatchPaladin\PatchPaladin.psd1`

Windows 11 cumulative updates also need it when they are applied, whichever source
downloaded them.