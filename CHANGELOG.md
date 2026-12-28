# Changelog

The same entries are in the header of [WIMWitch.ps1](WIMWitch.ps1), which is what the PowerShell Gallery shows. Update both.

## 3.8.0

Not released yet.

- Patch Paladin replaces OSDSUS and OSDUpdate as the stand alone update source, and is loaded at startup
- Support for downloading Win11 24H2, 25H2 and 26H2 updates (x64 only)
- Cumulative updates include all required checkpoint updates and are validated before being applied
- Added component cleanup after Windows updates to reduce WIM size
- Added the total build time and dismount time to the log, and a warning that saving the WIM can take over an hour
- Added an image check before the WIM is saved, with a report in the target folder. Command line builds that don't pass exit with code 1
- Check for updates when running now works with Patch Paladin, and stops the build if the check fails
- Added the name of each downloaded update file, Patch Paladin warnings, and other messages that only showed in the console, to the log
- Added a download of the latest Windows 11 to the Import WIM + .Net tab, as an alternative to an ISO. It imports the WIM, .Net binaries and ISO files
- Added Language Pack and Feature On Demand ISO downloads, and support for local ISOs
- Added Inbox Apps import, and reinstallation of the apps after language packs are added
- Added default language selection on the Customizations tab
- Added Win11 23H2, 24H2, 25H2 and 26H2 to App Removal, which no longer depends on app versions
- Existing FoD and Inbox Apps imports are detected before being replaced
- OneDrive client is only downloaded, and copied to the image, when it is newer. The 32-bit client is only downloaded for Win10 1809
- Bug fix for the OneDrive client not updating on Win11 versions newer than 22H2
- Configs that can't be loaded, or are missing required Inbox Apps, are no longer built from the command line
- Added a prompt to select a WIM before choosing language packs, FoDs, LXPs or apps to remove
- Bug fix for canceling app selection clearing the previous selection
- Bug fix for File Explorer opening when an ISO is mounted for LP, FoD or Inbox Apps imports
- Bug fix for the ISO staying mounted when importing .Net binaries fails
- Added 23H2, 24H2, 25H2 and 26H2 to -Win11Version. "all" downloads 24H2, 25H2 and 26H2
- Bug fix for -Win11Version only working with -Win10Version, and downloading nothing for "all" and 22H2
- Removed the unused status boxes from the Make It So tab
- The Update Catalog tab shows the installed and current versions of Patch Paladin, and Install / Update installs or updates it. OSDUpdate and OSDSUS are no longer used
- -UpdatePoShModules now installs or updates Patch Paladin. It is still used with -DownloadUpdates

## 3.4.7

- Deprecated all EOL Windows 10 versions (20H2, 21H1, 21H2, 22H2, 2004, 1909, 1903, 1803, 1709)
- Only Windows 10 1809 LTSC remains supported

## 3.4.5

- Fix Win10 22H2 check box label on Updates tab
- Added Win10 22H2 to the LP/LXP/FOD selection logic
- Fix for Win10 22H2 updates downloading with ConfigMgr

## 3.4.4

- Support for Win10 22H2
- Fixed bug when selection Windows 10 on Updates tab
- Added try/catch to APPX removal function

## 3.4.3

- Support for Win11 22H2
- Support for x64 OneDrive client
- Bugfix for OneDrive client not updating

## 3.4.2

- Bug Fix on greeting message that caused an error.

## 3.4.1

- Bug fix for applying .Net binaries to Windows 10 20H2
- Bug fix for applying LCU to Windows 11
- Added error output from DISM for .Net injection
