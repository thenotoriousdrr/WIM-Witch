# Windows 11 language packs and Features on Demand

The **Import LP+FOD+IA** tab supports manual folders, local Languages and Optional
Features ISOs, and downloads of Microsoft's x64 media.

- **Download and use source** downloads or reuses cached media, mounts it,
  and fills **Selected items** with the chosen language packs (or the complete
  FoD repository). Press **Import** to copy them into the library; selecting
  media does not import it or display an import-confirmation popup.
  **Use local ISO** provides the same workflow without downloading.
- **Select** still accepts a source folder or the root of mounted media.
  Standalone language-pack folders remain supported; without FoD metadata their
  compatibility cannot be prevalidated and is checked by DISM at injection.
- ISOs stay mounted while the selected items await **Import**. WIM Witch releases
  its mounts after import (including failed imports), canceled item selection,
  changing the source/type/OS/version, or closing the window. Already-mounted ISOs
  are left mounted. If dismounting fails, the error is logged and ownership is
  retained for a retry; closing is canceled rather than abandoning an owned mount.

## Media and repository mapping

For FoDs and Inbox Apps, which are imported whole, the tab shows whether the files
for the selected Windows 11 version are already imported. If they are, choosing an
ISO or pressing **Import** asks before replacing them. The check looks for key files
rather than verifying every file. Language packs are picked individually, so they
are not checked.

The import dropdown offers 23H2, 24H2, 25H2 and 26H2. Deprecated 21H2 and
22H2 choices are hidden. 26H1 is excluded from the LP/FoD import dropdown and the
Updates tab; its update-download checkbox and dispatch are removed. Existing
build identification and legacy internal media mappings remain intact, but do
not imply supported 26H1 servicing.

| Windows 11 release | Shared repository version | Download |
| --- | --- | --- |
| 22H2 / 23H2 | 22H2 | Microsoft 22621 x64 media |
| 24H2 / 25H2 / 26H2 | 24H2 | Microsoft 26100 x64 media |
| 21H2 | Separate release folder | Matching manual media only (legacy) |

**26H2 uses the 24H2/25H2 media.** Microsoft's listing names this media only for 24H2
and 25H2. On December 23, 2026, WIM Witch added two language packs (es-mx and fr-fr) and
their ten language FoDs from it to an offline 26H2 Enterprise image without DISM errors.
An image built the same way was deployed on December 26; see
[Deployment test](#deployment-test). Other languages and FoDs have not been tested.
26H1 is not included in that mapping.

Download URLs and expected sizes are explicitly maintained in `Get-LpFodMedia`,
from [Microsoft's media listing](https://learn.microsoft.com/en-us/azure/virtual-desktop/windows-11-language-packs).
They are not scraped at runtime. Downloads use BITS, show progress, check disk
space, and retain interrupted BITS jobs for a subsequent retry. Only a completed,
size-validated download is promoted from `.partial` to `.iso`. Downloads are
cached once per media family in `imports\ISO`.

If BITS fails with network-logon error `0x800704DD`, WIM Witch logs the error and
downloads directly through HTTP instead. This fallback does not require an
interactive BITS logon, displays download progress, and uses a separate
`.http.partial` file. Interrupted HTTP fallback downloads restart rather than
resume. The same completion, size and hash checks apply before publishing the ISO.
Other BITS errors remain explicit failures rather than silently switching methods.

A JSON cache receipt records the URL and local SHA256, checked before reuse.
No published Microsoft hash is currently supplied for these catalog entries:
the local hash detects subsequent corruption, **not publisher authenticity**.
If Microsoft publishes a hash, populate the catalog's `Sha256` field to enforce
it on downloads and cached copies. Invalid caches produce an error; they are not
silently reused or deleted.

## Import and installation

Language packs retain their original CAB filenames and use
`Add-WindowsPackage -PackagePath`. FoDs use capability identities extracted from
`FoDMetadata_Client.cab`, then validated against the mounted image before
`Add-WindowsCapability -Name ... -Source ... -LimitAccess`.

FoD imports copy the entire `LanguagesAndOptionalFeatures` repository, including
neutral, WOW64 and language satellite packages, the metadata CAB and the
`metadata` directory. They do not import the separate WinPE directory or Inbox
Apps ISO. The existing FoD repository is replaced only after a staged copy
succeeds and its file sizes are verified. Space is required for the staged
repository while retaining the previous one.

Selection, import and injection use the same shared-version folders. Reimport
older per-release libraries into those shared folders if necessary. Saved
configurations containing FoD **CAB filenames** must have their FoDs reselected;
filenames are not guessed or passed to `Add-WindowsCapability`.

Legacy Windows 10/Server import behavior and Local Experience Packs are unchanged.

## Default language

**Default language** on the **Customizations** tab lists the selected language packs.
Choosing one makes **Make It So** run `DISM /Set-AllIntl` after the language packs and
FoDs are added. This sets the default display language, regional formats, keyboard,
and the language for non-Unicode programs. **Leave unchanged** is the default. A DISM
failure is logged as an error and the build continues.

On Windows 11 commercial editions, Windows is displayed in the language chosen during
first-time setup (OOBE), which overrides this display language. For unattended
deployments, set the same language in the answer file or task sequence.

## Inbox Apps

Microsoft requires the built-in apps to be reinstalled after a language is added,
so that they pick up resources for that language. Choose **Inbox Apps** as the
object type on the **Import LP+FOD+IA** tab, use the same download, local ISO or
**Select** options, then press **Import**. The x64 apps, dependencies and licenses
are copied to `imports\InboxApps\Windows 11\<version>`; ARM packages are not.

| Windows 11 release | Shared repository version | Media |
| --- | --- | --- |
| 22H2 / 23H2 | 22H2 | 22621.2501 Inbox Apps ISO |
| 24H2 / 25H2 / 26H2 | 24H2 | 26100.9457 Inbox Apps ISO |

Microsoft lists this ISO for 26H2 as well as 24H2 and 25H2. Importing media for the
wrong release is rejected, based on the Windows build in the Windows Security package
version.

Selecting language packs on the **Customizations** tab checks whether the Inbox Apps
for the source WIM's Windows 11 version are imported, and warns if they are not.
**Reinstall Inbox Apps for added languages** is ticked either way and can be unticked.
**Make It So** stops with an error, before copying the source WIM, if that box is
ticked and the Inbox Apps are still missing.

Loading a saved config runs the same check. Configs saved before this setting existed
have the box ticked if they include language packs; a box that was saved unticked stays
unticked. If the Inbox Apps are missing:

- **From the UI**, all of the config's options are loaded and a warning is shown.
- **From the command line** (`-auto`), that config is not built and WIM Witch exits with
  code 1. A config file that cannot be loaded fails the same way. With `-autopath`, the
  remaining configs are still built. The exit code reaches
  the caller only if WIM Witch was started as administrator, because the relaunch as
  administrator does not wait for the new window.

Select **Reinstall Inbox Apps for added languages** on the **Customizations** tab
to apply them. This runs after language packs and FoDs, and before updates:

- Only apps already provisioned in the image are reinstalled. The same version is
  reinstalled; a newer version in the image is never replaced and is logged.
- Apps selected on the **App Removal** tab are skipped, because removal runs later.
- Apps that are not on the media, such as HEVC Video Extensions, are left as is.
- The 22H2 media's Windows Terminal needs a newer `Microsoft.UI.Xaml.2.7` than that
  media contains. It is reinstalled only if the image already has a suitable copy.

An image refreshed after the ISO was released can contain newer apps than the ISO.
Those apps do not gain the added language's resources from this step.

## Validation

Run the focused tests on Windows PowerShell 5.1 with Pester:

```powershell
Invoke-Pester -Path .\Tests\LpFod.Tests.ps1, .\Tests\InboxApps.Tests.ps1 -Output Detailed
```

Tests use small synthetic media and mocked servicing/network commands, not real
image servicing or multi-gigabyte downloads. Validate actual offline LP/FoD
injection against a disposable matching WIM before production use, especially
for 26H2 with languages or FoDs other than those listed above.

**Verify image** on the **Make It So** tab, on by default, checks the mounted image against
the build log just before it is saved. Results go to the build log, and to a
`<WIM name>-check-<date>.txt` report in the target folder. A failed check never stops the
build, but command line builds then exit with code 1. The check cannot tell whether the
later save and export worked.

`Test-WIMWitchImage.ps1` runs the same checks on a finished WIM. It mounts the WIM, so run
it as administrator. The check functions are duplicated in both scripts so that each works
as a single file; `ImageCheck.Tests.ps1` fails if the copies differ.

### Deployment test

On December 26, 2026, a 26H2 Enterprise x64 image (build 26300.10253) was applied to a
VHDX with `New-WIMWitchVhdx.ps1` and booted in a Hyper-V VM. It was built with the es-mx
and fr-fr language packs, their ten FoDs, Inbox Apps reinstallation, and es-mx as the
default language.

- Windows used Spanish (Mexico) by default, and French was available.
- Notepad and Paint appeared in Spanish. Paint reinstalled itself after the first logon,
  probably through a Microsoft Store update; this was not confirmed.
- Other apps, and the speech, handwriting, OCR and text-to-speech features, were not
  checked in the VM. The FoDs were confirmed as installed in the offline image.

That image set the default language before the FoDs were added. WIM Witch now sets it
afterwards, and that order has not been tested on a deployed image.
