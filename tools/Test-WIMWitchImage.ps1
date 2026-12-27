<#
Checks a WIM built by WIM Witch against its build log.

WIM Witch saves its log in every image as Windows\WIMWitch.log, so only the WIM is needed.
The WIM is mounted read-only and is always discarded afterwards, so nothing in it changes.
Run it in 64-bit PowerShell or ISE as administrator. The report is saved next to the WIM.
#>
param(
    [string]$WimPath = '',                          # Blank: choose the WIM in a file picker
    [string]$LogPath = '',                          # Blank: use the log inside the WIM
    [int]$Index = 1,
    [string]$MountRoot = "$env:SystemDrive\WWVerify"
)

function Test-WWAdministrator {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Test-MountedImage and Get-ImageCheckSummary are in both WIMWitch.ps1 and Test-WIMWitchImage.ps1, because each has to work as a single file.
# Change both copies together. ImageCheck.Tests.ps1 fails if they differ.
function Test-MountedImage([string]$Mount, [string]$LogSource, [string]$ImageBuild, [scriptblock]$OnResult) {
    $ErrorActionPreference = 'Stop'
    $results = New-Object System.Collections.Generic.List[object]
    $inventory = New-Object System.Collections.Generic.List[string]
    $logLines = @()
    # Offline changes can stay pending until the first boot. That is normal.
    $present = 'Installed', 'InstallPending'

    function Add-Result([string]$Status, [string]$Area, [string]$Message) {
        $result = [pscustomobject]@{ Status = $Status; Area = $Area; Message = $Message }
        $results.Add($result)
        & $OnResult $result | Out-Null
    }
    # One check that can't run must not stop the others.
    function Invoke-Check([string]$Area, [scriptblock]$Check) {
        try { . $Check } catch { Add-Result 'NOT CHECKED' $Area $_.Exception.Message }
    }

    try {
        #region Read the build log
        $entries = @()
        if (Test-Path -LiteralPath $logSource -PathType Leaf) {
            $logLines = @(Get-Content -LiteralPath $logSource)
            $entries = @(foreach ($line in $logLines) {
                if ($line -match '\d\d/\d\d/\d{4} \d\d:\d\d:\d\d (\w+)\s+-\s+(.*)$') { [pscustomobject]@{ Class = $Matches[1]; Text = $Matches[2].Trim() } }
            })
        }
        # A log can hold several builds. Use the last one, up to WIM Witch's own image check or the point where the image was saved.
        $start = 0
        for ($i = 0; $i -lt $entries.Count; $i++) { if ($entries[$i].Text -like 'Copying source WIM to the staging folder*') { $start = $i } }
        $entries = @($entries | Select-Object -Skip $start)
        for ($i = 0; $i -lt $entries.Count; $i++) {
            if ($entries[$i].Text -like 'Verifying the image against the build log*' -or $entries[$i].Text -like 'Dismounting WIM file, committing changes*') { $entries = @($entries | Select-Object -First $i); break }
        }

        $items = @{ LP = @(); LXP = @(); FOD = @(); Update = @(); App = @() }
        $removed = @(); $failedRemovals = @()
        $section = ''; $current = $null
        $netRequested = $false; $cleanup = ''; $demo = $false
        $oneDrive = @{ Status = 'NotLogged'; Folder = ''; Before = $null; Download = $null; Reason = '' }
        $language = $null; $languageStatus = 'NotLogged'

        foreach ($entry in $entries) {
            $text = $entry.Text
            if ($text -like 'Demo mode active*') { $demo = $true }
            if ($text -eq 'Applying Language Packs...') { $section = 'LP' }
            elseif ($text -eq 'Applying Local Experience Packs...') { $section = 'LXP' }
            elseif ($text -eq 'Applying Features On Demand...') { $section = 'FOD' }
            elseif ($text -match '^(Language Pack|Local Experience Pack|Feature on Demand) injections complete') { $section = '' }
            elseif ($section -and $text -match '^Applying (.+)$') {
                $current = [pscustomobject]@{ Name = $Matches[1].Trim(); Failed = $false }
                $items[$section] += $current
            }
            elseif ($text -match '^Applying (.*\((KB\d+)\).*)$') {
                $current = [pscustomobject]@{ Name = $Matches[1].Trim(); KB = $Matches[2]; Revision = $null; Failed = $false }
                if ($current.Name -match '\(\d{5}\.(\d+)\)') { $current.Revision = $Matches[1] }
                $items.Update += $current
            }
            elseif ($text -match '^Failed to (inject Language Pack|apply )' -and $current) { $current.Failed = $true }
            elseif ($text -match '^Reinstalling (\S+) (\d+(?:\.\d+)+)$') { $items.App += [pscustomobject]@{ Name = $Matches[1]; Version = [version]$Matches[2]; Failed = $false } }
            elseif ($text -match '^Failed to reinstall (\S+)') { $name = $Matches[1]; $items.App | Where-Object Name -eq $name | ForEach-Object { $_.Failed = $true } }
            elseif ($text -match '^Removing ([^\s_]+)_\S+$') { $removed += $Matches[1] }
            elseif ($text -match '^Failed to remove ([^\s_]+)_') { $failedRemovals += $Matches[1] }
            elseif ($text -like 'Injecting .Net 3.5 binaries*') { $netRequested = $true }
            elseif ($text -match 'Starting component cleanup') { $cleanup = 'Done' }
            elseif ($text -like 'Component cleanup skipped*') { $cleanup = 'Skipped' }
            elseif ($text -like 'Component cleanup failed*') { $cleanup = 'Failed' }
            elseif ($text -like 'OneDrive agent update skipped*') { $oneDrive.Status = 'NotSelected' }
            elseif ($text -match '^Updating OneDrive (x64|x86) client') { $oneDrive.Status = 'Started'; $oneDrive.Folder = if ($Matches[1] -eq 'x64') { 'System32' } else { 'SysWOW64' } }
            elseif ($text -match '^OneDrive installer version in the image: (\d+(?:\.\d+)+)\. Downloaded version: (\d+(?:\.\d+)+)') { $oneDrive.Before = [version]$Matches[1]; $oneDrive.Download = [version]$Matches[2] }
            elseif ($text -like 'OneDrive installer successfully copied*') { $oneDrive.Status = 'Copied' }
            elseif ($text -like 'The OneDrive installer in the image is already*') { $oneDrive.Status = 'Current' }
            elseif ($text -match "^(This image has .*OneDrive installer|The OneDrive installer has not been downloaded|Couldn't compare the OneDrive versions)") { $oneDrive.Status = 'Skipped'; $oneDrive.Reason = $text }
            elseif ($text -match "^Couldn't (set the ACL on the original file|copy the OneDrive installer file)") { $oneDrive.Status = 'Failed'; $oneDrive.Reason = $text }
            elseif ($text -like 'Default language not selected*') { $languageStatus = 'NotSelected' }
            elseif ($text -match '^Setting the default language, regional formats and keyboard to (\S+)') { $language = $Matches[1]; $languageStatus = 'Started' }
            elseif ($text -match '^Default language set to (\S+)') { $language = $Matches[1]; $languageStatus = 'Set' }
            elseif ($text -match '^Failed to set the default language to (\S+?)\.? ') { $language = $Matches[1]; $languageStatus = 'Failed' }
        }
        #endregion

        #region Build log
        if (-not $entries.Count) {
            Add-Result 'WARN' 'Build log' "No WIM Witch log was found at $logSource. The report lists what is in the image, but there is nothing to compare it with."
        }
        else {
            $errors = @($entries | Where-Object Class -eq 'Error')
            if ($errors.Count) { foreach ($entry in $errors) { Add-Result 'FAIL' 'Build log' $entry.Text } }
            else { Add-Result 'PASS' 'Build log' 'No errors were logged during the build' }
            foreach ($entry in $entries | Where-Object Class -eq 'Warning') { Add-Result 'INFO' 'Build log' "Warning: $($entry.Text)" }
            if ($demo) { Add-Result 'WARN' 'Build log' 'Demo mode was on, so some steps were not really done' }
            switch ($cleanup) {
                'Done' { Add-Result 'PASS' 'Component cleanup' 'It started, and no problem was logged' }
                'Skipped' { Add-Result 'WARN' 'Component cleanup' 'It was skipped because of pending operations. The image works, but is larger' }
                'Failed' { Add-Result 'FAIL' 'Component cleanup' 'It failed' }
                default { Add-Result 'INFO' 'Component cleanup' 'It is not in the log' }
            }
            $steps = [ordered]@{
                'JSON not selected' = 'Autopilot JSON'; 'Drivers were not selected' = 'Drivers'; 'Default Application Association not selected' = 'Default apps'
                'Start Menu Layout injection not selected' = 'Start menu layout'; 'Registry file injection not selected' = 'Registry files'
            }
            foreach ($step in $steps.Keys) {
                if (-not @($entries | Where-Object { $_.Text -like "$step*" }).Count) { Add-Result 'NOT CHECKED' $steps[$step] 'This was part of the build, but it is not checked' }
            }
        }
        #endregion

        #region Packages: language packs, updates
        $packages = New-Object System.Collections.Generic.List[object]
        Invoke-Check 'Packages' {
            Get-WindowsPackage -Path $mount | ForEach-Object { $packages.Add($_) }
            if (-not $packages.Count) { throw 'DISM returned no packages, so language packs and updates could not be checked.' }
            foreach ($package in $packages | Sort-Object PackageName) { $inventory.Add("Package     $($package.PackageState)  $($package.PackageName)") }
            $pending = @($packages | Where-Object { "$($_.PackageState)" -like '*Pending' }).Count
            Add-Result 'INFO' 'Packages' "$($packages.Count) packages, $pending waiting for the first boot (normal for an offline image)"
        }
        if ($packages.Count) {
            foreach ($item in $items.LP) {
                $tag = if ($item.Name -match '_([a-z]{2,3}(?:-[a-z0-9]+)+)\.cab$') { $Matches[1] }
                if (-not $tag) { Add-Result 'NOT CHECKED' 'Language pack' "No language was recognized in $($item.Name)"; continue }
                $found = @($packages | Where-Object { $_.PackageName -match "^Microsoft-Windows-.*Language\w*Pack-Package~[^~]*~[^~]*~$([regex]::Escape($tag))~" })
                $good = @($found | Where-Object { "$($_.PackageState)" -in $present })
                if ($good.Count) { Add-Result 'PASS' 'Language pack' "$tag is installed" }
                elseif ($found.Count) { Add-Result 'FAIL' 'Language pack' "$tag is in the image, but its state is $(@($found.PackageState) -join ', ')" }
                else { Add-Result 'FAIL' 'Language pack' "$tag is missing" }
            }

            if ($items.Update.Count) {
                Invoke-Check 'Update' {
                    $details = @($packages | Where-Object PackageName -like 'Package_for_*' | ForEach-Object {
                        $detail = Get-WindowsPackage -Path $mount -PackageName $_.PackageName
                        [pscustomobject]@{ Name = $_.PackageName; State = "$($_.PackageState)"; Text = "$($_.PackageName) $($detail.Description) $($detail.SupportInformation)" }
                    })
                    foreach ($item in $items.Update) {
                        $number = $item.KB -replace 'KB'
                        # The cumulative update can be labeled with an older base build, so only its revision is compared.
                        $found = @($details | Where-Object {
                            $_.Text -match "(?<!\d)$number(?!\d)" -or ($item.Revision -and $_.Name -match "^Package_for_RollupFix~.*~\d+\.$($item.Revision)\.")
                        })
                        $good = @($found | Where-Object State -in $present)
                        if ($good.Count) { Add-Result 'PASS' 'Update' "$($item.Name) is installed" }
                        elseif ($found.Count) { Add-Result 'FAIL' 'Update' "$($item.Name) is in the image, but its state is $(@($found.State) -join ', ')" }
                        else { Add-Result 'FAIL' 'Update' "$($item.Name) is missing" }
                        if ($item.Revision) {
                            if ($ImageBuild -notmatch '^\d+\.\d+$') { Add-Result 'NOT CHECKED' 'Windows build' 'The build number of the image could not be read' }
                            elseif ([int]($ImageBuild -split '\.')[1] -ge [int]$item.Revision) { Add-Result 'PASS' 'Windows build' "$imageBuild matches the cumulative update" }
                            else { Add-Result 'FAIL' 'Windows build' "$imageBuild is older than the cumulative update ($($item.Revision))" }
                        }
                    }
                }
            }
        }
        #endregion

        #region Features on Demand and .NET 3.5
        Invoke-Check 'FoD' {
            $capabilities = @(Get-WindowsCapability -Path $mount -LimitAccess)
            foreach ($capability in $capabilities | Where-Object { "$($_.State)" -in $present } | Sort-Object Name) { $inventory.Add("Capability  $($capability.State)  $($capability.Name)") }
            foreach ($item in $items.FOD) {
                $found = $capabilities | Where-Object Name -eq $item.Name | Select-Object -First 1
                if (-not $found) { Add-Result 'FAIL' 'FoD' "$($item.Name) is missing" }
                elseif ("$($found.State)" -in $present) { Add-Result 'PASS' 'FoD' "$($item.Name) is installed" }
                else { Add-Result 'FAIL' 'FoD' "$($item.Name) is not installed. Its state is $($found.State)" }
            }
        }
        # WIM Witch logs .NET 3.5 as complete even if DISM reported an error, so the image has the final say.
        Invoke-Check '.NET 3.5' {
            $state = "$((Get-WindowsOptionalFeature -Path $mount -FeatureName NetFx3).State)"
            if (-not $netRequested) { Add-Result 'INFO' '.NET 3.5' "It was not part of the build. Its state is $state" }
            elseif ($state -in 'Enabled', 'EnablePending') { Add-Result 'PASS' '.NET 3.5' "It is turned on ($state)" }
            else { Add-Result 'FAIL' '.NET 3.5' "It is not turned on. Its state is $state" }
        }
        #endregion

        #region Apps
        Invoke-Check 'Apps' {
            $apps = @(Get-AppxProvisionedPackage -Path $mount | ForEach-Object {
                $name, $version = ($_.PackageName -split '_')[0, 1]
                [pscustomobject]@{ Name = $name; Version = [version]$version; PackageName = $_.PackageName }
            })
            foreach ($app in $apps | Sort-Object PackageName) { $inventory.Add("App         $($app.PackageName)") }
            Add-Result 'INFO' 'Apps' "$($apps.Count) apps are provisioned in the image"

            foreach ($item in $items.App) {
                if ($item.Name -in $removed) { continue }
                $found = $apps | Where-Object Name -eq $item.Name | Sort-Object Version -Descending | Select-Object -First 1
                if (-not $found) { Add-Result 'FAIL' 'Inbox App' "$($item.Name) is missing" }
                elseif ($found.Version -lt $item.Version) { Add-Result 'FAIL' 'Inbox App' "$($item.Name) is version $($found.Version), but the log says $($item.Version)" }
                elseif ($item.Failed) { Add-Result 'FAIL' 'Inbox App' "$($item.Name) is in the image, but reinstalling it failed" }
                else { Add-Result 'PASS' 'Inbox App' "$($item.Name) $($found.Version)" }
            }
            foreach ($name in $removed | Select-Object -Unique) {
                if ($name -in $apps.Name) { Add-Result 'FAIL' 'App removal' "$name is still in the image" }
                elseif ($name -in $failedRemovals) { Add-Result 'WARN' 'App removal' "$name is gone, but the log says removing it failed" }
                else { Add-Result 'PASS' 'App removal' "$name is gone" }
            }
            if ($items.LXP.Count) {
                $lxps = @($apps | Where-Object Name -like 'Microsoft.LanguageExperiencePack*')
                $status = if ($lxps.Count -ge $items.LXP.Count) { 'PASS' } else { 'FAIL' }
                Add-Result $status 'LXP' "$($items.LXP.Count) applied in the log, $($lxps.Count) in the image: $($lxps.Name -join ', ')"
            }
        }
        #endregion

        #region Default language
        Invoke-Check 'Default language' {
            $intl = @(& dism.exe /English "/Image:$mount" /Get-Intl)
            if ($LASTEXITCODE -ne 0) { throw "DISM could not read the language settings (exit code $LASTEXITCODE)." }
            foreach ($line in $intl | Where-Object { "$_".Trim() }) { $inventory.Add("Language    $line") }
            $read = { param($Label) foreach ($line in $intl) { if ($line -match "^\s*$Label[^:]*:\s*(\S+)") { return $Matches[1] } } }
            $display = & $read 'Default system UI language'
            $system = & $read 'System locale'
            $user = & $read 'User locale'
            $now = "display language $display, system locale $system, user locale $user"

            if ($languageStatus -eq 'NotLogged') { Add-Result 'INFO' 'Default language' "This build has no default language step. The image has $now" }
            elseif ($languageStatus -eq 'NotSelected') { Add-Result 'INFO' 'Default language' "It was left unchanged. The image has $now" }
            elseif ($languageStatus -eq 'Failed') { Add-Result 'FAIL' 'Default language' "Setting it to $language failed. The image has $now" }
            elseif (-not $display) { Add-Result 'NOT CHECKED' 'Default language' 'The display language was not found in the DISM output. See the end of the report' }
            elseif ($display -ne $language) { Add-Result 'FAIL' 'Default language' "It should be $language. The image has $now" }
            else {
                Add-Result 'PASS' 'Default language' "The display language is $display"
                foreach ($locale in @{ Name = 'system locale'; Value = $system }, @{ Name = 'user locale'; Value = $user }) {
                    if (-not $locale.Value) { Add-Result 'NOT CHECKED' 'Default language' "The $($locale.Name) was not found in the DISM output" }
                    elseif ($locale.Value -eq $language) { Add-Result 'PASS' 'Default language' "The $($locale.Name) is $($locale.Value)" }
                    else { Add-Result 'WARN' 'Default language' "The $($locale.Name) is $($locale.Value), not $language" }
                }
            }
        }
        #endregion

        #region OneDrive and image health
        Invoke-Check 'OneDrive' {
            $setup = @(foreach ($folder in 'System32', 'SysWOW64') {
                $file = Join-Path $mount "Windows\$folder\OneDriveSetup.exe"
                if (Test-Path -LiteralPath $file -PathType Leaf) {
                    $version = [version]'0.0.0.0'
                    $text = (Get-Item -LiteralPath $file).VersionInfo.FileVersion
                    if (-not [version]::TryParse($text, [ref]$version)) { $version = $null }
                    [pscustomobject]@{ Folder = $folder; Version = $version; Text = "$folder has version $(if ($version) { $version } else { 'unknown' })" }
                }
            })
            $now = if ($setup.Count) { $setup.Text -join ', ' } else { 'The image has no OneDrive installer' }
            $found = $setup | Where-Object Folder -eq $oneDrive.Folder

            if ($oneDrive.Status -in 'NotSelected', 'NotLogged') { Add-Result 'INFO' 'OneDrive' "It was not updated by this build. $now" }
            elseif ($oneDrive.Status -eq 'Started') { Add-Result 'WARN' 'OneDrive' "The log does not say how the update ended. $now" }
            elseif ($oneDrive.Status -eq 'Skipped') { Add-Result 'WARN' 'OneDrive' "It was not updated. $($oneDrive.Reason) $now" }
            elseif ($oneDrive.Status -eq 'Failed') { Add-Result 'FAIL' 'OneDrive' "Updating it failed. $($oneDrive.Reason). $now" }
            elseif (-not $found) { Add-Result 'FAIL' 'OneDrive' "The installer is missing from $($oneDrive.Folder). $now" }
            elseif (-not $found.Version) { Add-Result 'NOT CHECKED' 'OneDrive' "The installer has no readable version. $now" }
            elseif (-not $oneDrive.Download) { Add-Result 'WARN' 'OneDrive' "It was copied by an older WIM Witch that did not compare versions, so it could be a downgrade. $now" }
            else {
                $expected = if ($oneDrive.Status -eq 'Copied') { $oneDrive.Download } else { $oneDrive.Before }
                $done = if ($oneDrive.Status -eq 'Copied') { "Updated from $($oneDrive.Before)" } else { "It was already current (the download was $($oneDrive.Download))" }
                if ($found.Version -eq $expected) { Add-Result 'PASS' 'OneDrive' "$done. $now" }
                else { Add-Result 'FAIL' 'OneDrive' "It should be version $expected. $now" }
            }
        }
        Invoke-Check 'Image health' {
            $health = "$((Repair-WindowsImage -Path $mount -CheckHealth).ImageHealthState)"
            if ($health -eq 'Healthy') { Add-Result 'PASS' 'Image health' 'No component corruption is flagged' }
            else { Add-Result 'FAIL' 'Image health' "DISM reports $health" }
        }
        #endregion
    }
    catch {
        Add-Result 'FAIL' 'Script' "The check stopped early. $($_.Exception.Message)"
    }
    [pscustomobject]@{ Results = $results; Inventory = $inventory; LogLines = $logLines }
}

function Get-ImageCheckSummary($Results) {
    $count = @{}
    foreach ($status in 'PASS', 'FAIL', 'WARN', 'NOT CHECKED') { $count[$status] = @($Results | Where-Object Status -eq $status).Count }
    $verdict = if ($count['FAIL']) { 'PROBLEMS FOUND' } elseif ($count['WARN'] + $count['NOT CHECKED']) { 'NO FAILURES, BUT SOME ITEMS NEED A LOOK' } else { 'ALL CHECKS PASSED' }
    [pscustomobject]@{
        Text   = "$verdict - $($count['PASS']) passed, $($count['FAIL']) failed, $($count['WARN']) warnings, $($count['NOT CHECKED']) not checked"
        Failed = $count['FAIL']
        Look   = $count['WARN'] + $count['NOT CHECKED']
        Lines  = @($Results | ForEach-Object { '{0,-12} {1,-17} {2}' -f $_.Status, $_.Area, $_.Message })
    }
}

function Test-WIMWitchImage([string]$WimPath, [string]$LogPath, [int]$Index = 1, [string]$MountRoot) {
    $ErrorActionPreference = 'Stop'
    $results = New-Object System.Collections.Generic.List[object]
    $inventory = @()
    $colors = @{ 'PASS' = 'Green'; 'FAIL' = 'Red'; 'WARN' = 'Yellow'; 'NOT CHECKED' = 'Yellow'; 'INFO' = 'Gray' }
    $show = { param($Result) Write-Host ('{0,-12} {1,-17} {2}' -f $Result.Status, $Result.Area, $Result.Message) -ForegroundColor $colors[$Result.Status] }

    function Add-Result([string]$Status, [string]$Area, [string]$Message) {
        $result = [pscustomobject]@{ Status = $Status; Area = $Area; Message = $Message }
        $results.Add($result)
        & $show $result
    }

    if (-not (Test-WWAdministrator)) { Write-Host 'Run this in PowerShell or ISE as administrator.' -ForegroundColor Red; return }
    if (-not [Environment]::Is64BitProcess) { Write-Host 'Run this in 64-bit PowerShell or ISE, not the (x86) version.' -ForegroundColor Red; return }

    if (-not $WimPath) {
        Add-Type -AssemblyName System.Windows.Forms
        $picker = New-Object System.Windows.Forms.OpenFileDialog
        $picker.Title = 'Select the WIM to check'
        $picker.Filter = 'WIM files (*.wim)|*.wim'
        if (Test-Path 'C:\wimwitch\CompletedWIMs') { $picker.InitialDirectory = 'C:\wimwitch\CompletedWIMs' }
        if ($picker.ShowDialog() -ne 'OK') { Write-Host 'No WIM selected.' -ForegroundColor Yellow; return }
        $WimPath = $picker.FileName
    }
    if (-not (Test-Path -LiteralPath $WimPath -PathType Leaf)) { Write-Host "WIM not found: $WimPath" -ForegroundColor Red; return }
    if ($LogPath -and -not (Test-Path -LiteralPath $LogPath -PathType Leaf)) { Write-Host "Log not found: $LogPath" -ForegroundColor Red; return }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $mount = Join-Path $MountRoot $stamp
    $image = $null
    $logLines = @()

    try {
        Import-Module Dism
        $image = Get-WindowsImage -ImagePath $WimPath -Index $Index
        $imageBuild = "$($image.Build).$($image.SPBuild)"
        Write-Host "`nChecking $WimPath"
        Write-Host "$($image.ImageName), build $imageBuild"
        Write-Host "Mounting it read-only in $mount. This can take several minutes...`n"
        New-Item -Path $mount -ItemType Directory -Force | Out-Null
        Mount-WindowsImage -ImagePath $WimPath -Index $Index -Path $mount -ReadOnly | Out-Null

        $logSource = if ($LogPath) { $LogPath } else { Join-Path $mount 'Windows\WIMWitch.log' }
        $check = Test-MountedImage -Mount $mount -LogSource $logSource -ImageBuild $imageBuild -OnResult $show
        $results.AddRange($check.Results)
        $inventory = $check.Inventory
        $logLines = $check.LogLines
    }
    catch {
        Add-Result 'FAIL' 'Script' "The check stopped early. $($_.Exception.Message)"
    }
    finally {
        if (Test-Path -LiteralPath $mount) {
            Write-Host "`nUnmounting the WIM without saving..."
            try {
                if (@(Get-WindowsImage -Mounted | Where-Object Path -eq $mount).Count) { Dismount-WindowsImage -Path $mount -Discard | Out-Null }
                # Not recursive on purpose: this must never delete files from a mounted image.
                Remove-Item -LiteralPath $mount
                if (-not @(Get-ChildItem -LiteralPath $MountRoot -Force).Count) { Remove-Item -LiteralPath $MountRoot }
            }
            catch {
                Add-Result 'WARN' 'Unmount' "$($_.Exception.Message) To finish, run: Dismount-WindowsImage -Path '$mount' -Discard"
            }
        }
    }

    $summary = Get-ImageCheckSummary -Results $results

    $report = @(
        "WIM Witch image check, $(Get-Date)"
        "WIM:   $WimPath (index $Index)"
        "Image: $($image.ImageName), build $($image.Build).$($image.SPBuild)"
        "PC:    $([Environment]::OSVersion.Version), $env:PROCESSOR_ARCHITECTURE"
        '', $summary.Text, ''
        $summary.Lines
        '', '===== IN THE IMAGE =====', $inventory
        '', '===== BUILD LOG =====', $logLines
    )
    $reportName = "$([IO.Path]::GetFileNameWithoutExtension($WimPath))-check-$stamp.txt"
    $reportPath = Join-Path (Split-Path -Path $WimPath -Parent) $reportName
    try { $report | Set-Content -LiteralPath $reportPath -Encoding UTF8 }
    catch {
        $reportPath = Join-Path ([Environment]::GetFolderPath('Desktop')) $reportName
        $report | Set-Content -LiteralPath $reportPath -Encoding UTF8
    }

    Write-Host "`n$($summary.Text)" -ForegroundColor $(if ($summary.Failed) { 'Red' } elseif ($summary.Look) { 'Yellow' } else { 'Green' })
    Write-Host "Report: $reportPath"
}

Test-WIMWitchImage -WimPath $WimPath -LogPath $LogPath -Index $Index -MountRoot $MountRoot
