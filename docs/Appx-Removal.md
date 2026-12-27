# APPX removal catalogs

The App Removal picker uses static package-name lists in `Select-Appx` in
[WIMWitch.ps1](../WIMWitch.ps1). Selecting apps does not mount a Windows image.
Removal runs against the image already mounted by Make It So.

The picker shows and saves app names without versions, such as
`Microsoft.WindowsNotepad`. During removal, WIM Witch reads the apps in the mounted
image and removes whichever version it finds. Apps that are not in the image are
logged and skipped. Configs saved with full package names still work, because only
the name before the first underscore is used.

The following Windows 11 catalogs were inventoried from Enterprise index 3
of the supplied en-US x64 business-edition ISOs using read-only image mounts
and `Get-AppxProvisionedPackage`. Each catalog retains the exact `PackageName`
values returned by DISM, following the existing version-specific list format.

| Release | Source ISO | Reported image version | Packages |
| --- | --- | --- | --- |
| 23H2 | `en-us_windows_11_business_editions_version_23h2_updated_may_2024_x64_dvd_97f0b7e9.iso` | 10.0.22621.3593 | 46 |
| 24H2 | `en-us_windows_11_business_editions_version_24h2_updated_oct_2026_x64_dvd_b0efdbfd.iso` | 10.0.26100.9711 | 47 |
| 25H2 | `en-us_windows_11_business_editions_version_25h2_updated_oct_2026_x64_dvd_85f9974a.iso` | 10.0.26200.9711 | 47 |
| 26H2 | `en-us_windows_11_business_editions_version_26h2_x64_dvd_16357792.iso` | 10.0.26300.9457 | 47 |

These are inventories, not recommendations to remove every listed package.
They include Windows Security UI, Store, App Installer, and other infrastructure
packages. Select deliberately; some packages may not support removal.

The catalogs are snapshots of these particular media, not live inventories.
Other editions, architectures, or refreshed/customized media can have different
packages. Version differences do not affect removal, but an app added by newer media
does not appear in the picker until its name is added to the list. No package removal
was performed to create these catalogs.
Windows 11 26H1 is not covered by this inventory.
