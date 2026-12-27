# Patch Paladin

[Patch Paladin](https://github.com/thenotoriousdrr/PatchPaladin) is the PowerShell module WIM Witch uses to find and download updates from
the Microsoft Update Catalog. It replaces OSDSUS and OSDUpdate.

Install it from the PowerShell Gallery, in Windows PowerShell running as administrator:

```powershell
Install-Module PatchPaladin
```

Restart WIM Witch afterwards. The **Update Catalog** tab shows the installed version.

When WIM Witch starts, it uses the first of these that it finds:

1. A copy that is already loaded in the PowerShell session
2. The newest installed `PatchPaladin` module
3. `C:\PatchPaladin\PatchPaladin\PatchPaladin.psd1`

Windows 11 cumulative updates also need it when they are applied, whichever source
downloaded them.