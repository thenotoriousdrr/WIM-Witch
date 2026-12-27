# Importing Windows

The **Import WIM + .Net** tab imports a Windows image, the .NET 3.5 files and the ISO files
from either of two sources:

- **Select a Windows ISO** uses an ISO you already have.
- **Download the latest Windows 11 from Microsoft** needs no ISO.

Choose a source, tick what to import, name the WIM, and click **Import**. Both sources put
files in the same `imports` folders, so the rest of WIM Witch works the same either way.

## What can be downloaded

Only the newest Windows 11 release, for x64, in 38 languages. Use an ISO for older releases,
Windows 10 or Windows Server. Enterprise, Education and Pro come from one file, and Home
from another. Only the chosen edition is imported. An ISO import brings in every edition.

The license requirements are the same as for an ISO.

## How it works

1. WIM Witch asks Microsoft's update service for the catalog that the Media Creation Tool
   uses. **Microsoft does not document this lookup, and it can change or stop without notice.**
   Keep the ISO import working as the fallback.
2. The catalog must match its hash and be signed by Microsoft. It has the SHA256 hash of
   every Windows file.
3. The ESD file downloads to `imports\ISO`. An interrupted download continues the next time.
   A file that doesn't match its hash is deleted.
4. The ESD stays there, so importing another edition from it skips the download. When a newer
   build is downloaded, the older one for the same language is deleted.

The ESD contains more than the editions:

| Index | Contents | Used for |
| --- | --- | --- |
| 1 | Windows Setup files | ISO files and .NET 3.5 |
| 2 and 3 | Windows PE and Windows Setup | `boot.wim` |
| 4 and up | Windows editions | The imported WIM |

Importing the ISO files replaces any that were imported before for the same release.

## Adding a new release

Add the build number to `Get-DownloadRelease`. Until then, WIM Witch says that the build is
newer than it supports and doesn't download it. The release also has to be added everywhere
else that WIM Witch maps build numbers.

## Testing

On December 27, 2026, the download, the export of Enterprise, the .NET 3.5 files, `boot.wim`
and the ISO boot files were checked with build 26300.10251 (en-us) in a separate test script.
It took about 10 minutes, including 2 minutes to download 6 GB and 6 minutes to export.
The import in WIM Witch, a build from the imported WIM, and an ISO made from the imported
files have not been tested yet.
