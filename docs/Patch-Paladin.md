# Patch Paladin

Patch Paladin is the PowerShell module WIM Witch uses to find and download updates from
the Microsoft Update Catalog. It replaces OSDSUS and OSDUpdate.

**It has not been published yet.** Until it is, update downloads work only with
Configuration Manager, or with a copy of the module in `C:\PatchPaladin`.

When WIM Witch starts, it uses the first of these that it finds:

1. A copy that is already loaded in the PowerShell session
2. The newest installed `PatchPaladin` module
3. `C:\PatchPaladin\PatchPaladin\PatchPaladin.psd1`

Windows 11 cumulative updates also need it when they are applied, whichever source
downloaded them.