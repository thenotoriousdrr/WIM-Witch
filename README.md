# WIM Witch

WIM Witch is a PowerShell tool with a graphical interface for updating and customizing
Windows images (WIM files) and ISOs. You can save a build as a config file and run it
again from the window or the command line. It works on its own or with Configuration
Manager.

> **Status:** WIM Witch was marked end of life in 2023. It is being developed again.
> Version 3.8.0 in this repository is still being tested. The PowerShell Gallery has 3.4.6.

## What it can do

- Download the latest Windows 11 from Microsoft, or import an ISO
- Apply Windows, .NET and OneDrive updates
- Add language packs, Features on Demand and .NET 3.5, and set the default language
- Reinstall the built-in apps after adding languages, and remove apps you don't want
- Inject drivers, Autopilot profiles, registry files, and default app and Start layouts
- Check the finished image against the build log before saving it
- Create ISOs, and create or update Configuration Manager images

## Requirements

- 64-bit Windows PowerShell 5.1, run as administrator
- Plenty of free disk space. ISOs, updates and images add up to tens of gigabytes
- [Patch Paladin](docs/Patch-Paladin.md) to download updates, unless you use Configuration Manager
- The Windows ADK Deployment Tools, only to create ISOs

## Install

1. Create a folder for WIM Witch, such as `C:\WIMWitch`, and copy `WIMWitch.ps1` into it.
2. Open Windows PowerShell as administrator and run:

   ```powershell
   Install-Module PatchPaladin
   Set-ExecutionPolicy -Scope Process RemoteSigned
   Unblock-File C:\WIMWitch\WIMWitch.ps1
   C:\WIMWitch\WIMWitch.ps1
   ```
3. Answer **Y** when it asks to install there. It creates the folders it needs.

Install it outside a clone of this repository, so that images and updates stay out of Git.

## Build an image

1. **Import WIM + .Net:** download the latest Windows 11, or import a Windows ISO.
2. **Source WIM:** choose the imported WIM and edition.
3. **Update Catalog:** choose the Windows version and download updates.
4. Choose your options on the other tabs.
5. **Make It So:** name the new WIM, then click **Make it so!**

The window doesn't respond during a build. Saving the WIM near the end can take over an hour
by itself, so don't close WIM Witch or restart the PC. The build is finished when the log says
"Job's done."

To run a saved config without the window:

```powershell
C:\WIMWitch\WIMWitch.ps1 -auto -autofile C:\WIMWitch\Configs\MyBuild.xml
```

## More information

- [Importing Windows](docs/Import-Windows.md)
- [Language packs, Features on Demand and Inbox Apps](docs/LP-FoD-Import.md)
- [App removal lists](docs/Appx-Removal.md)
- [Changelog](CHANGELOG.md)
- [Notes for contributors and coding agents](AGENTS.md)

## Tools

- `tools\Test-WIMWitchImage.ps1` checks a finished WIM against its build log.
- `tools\New-WIMWitchVhdx.ps1` puts a WIM on a bootable VHDX for a Hyper-V test. Set the paths at the top first.

## License

[MIT](LICENSE)