BeforeAll {
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot '..\WIMWitch.ps1'), [ref]$tokens, [ref]$errors)
    if ($errors) { throw ($errors | Out-String) }
    foreach ($name in 'Import-PatchPaladin', 'Get-InstalledPatchPaladin', 'Set-PatchPaladinButton', 'Get-PatchPaladinCurrentVer', 'Update-PatchPaladin', 'check-patchpaladin', 'check-currentupdates', 'Write-PatchPaladinLog', 'download-patches', 'update-patchsource', 'MakeItSo', 'run-configfile', 'invoke-UpdateTabOptions') {
        $definition = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true)
        if (-not $definition) { throw "Missing function: $name" }
        . ([scriptblock]::Create($definition.Extent.Text.Replace('$PSScriptRoot', '$script:WimRoot').Replace("'C:\PatchPaladin\PatchPaladin\PatchPaladin.psd1'", '$script:LocalCopy')))
    }
    function Update-Log { param($Data, $Class) }
    function get-windowstype { 'Windows 11' }
    function get-winvernum { '26H2' }
    function download-onedrive { param([switch]$Include32Bit) }
    function New-TestModule($Folder, $Version, $Body = 'function Get-PaladinUpdate {}') {
        New-Item -Path $Folder -ItemType Directory -Force | Out-Null
        $Body | Set-Content (Join-Path $Folder 'PatchPaladin.psm1')
        New-ModuleManifest -Path (Join-Path $Folder 'PatchPaladin.psd1') -RootModule 'PatchPaladin.psm1' -ModuleVersion $Version -FunctionsToExport 'Get-PaladinUpdate'
    }
}

Describe 'Patch Paladin loading' {
    BeforeEach {
        $script:WimRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:LocalCopy = Join-Path $script:WimRoot 'local\PatchPaladin.psd1'
        $script:modulePath = $env:PSModulePath
        $env:PSModulePath = Join-Path $script:WimRoot 'modules'
        New-Item -Path $env:PSModulePath -ItemType Directory -Force | Out-Null
        Remove-Module PatchPaladin -Force -ErrorAction SilentlyContinue
        $script:WPFUpdatesPatchPaladinVersion = [pscustomobject]@{ Text = '' }
        Mock Update-Log {}
    }
    AfterEach {
        Remove-Module PatchPaladin -Force -ErrorAction SilentlyContinue
        $env:PSModulePath = $script:modulePath
    }

    It 'loads the local copy when no module is installed, and prefers the installed module when there is one' {
        New-TestModule (Split-Path $script:LocalCopy) '0.1.0'
        Import-PatchPaladin | Should -BeTrue
        (Get-Module PatchPaladin).Version | Should -Be '0.1.0'
        Remove-Module PatchPaladin -Force
        New-TestModule (Join-Path $env:PSModulePath 'PatchPaladin') '1.0.0'
        Import-PatchPaladin | Should -BeTrue
        (Get-Module PatchPaladin).Version | Should -Be '1.0.0'
    }

    It 'shows the version on the Update Catalog tab, including when it is missing, broken or already loaded' {
        Import-PatchPaladin | Should -BeFalse
        $script:WPFUpdatesPatchPaladinVersion.Text | Should -Be 'Not Installed'
        New-TestModule (Split-Path $script:LocalCopy) '0.1.0' 'throw "broken module"'
        Import-PatchPaladin | Should -BeFalse
        $script:WPFUpdatesPatchPaladinVersion.Text | Should -Be 'Load Error'
        New-TestModule (Split-Path $script:LocalCopy) '0.1.0'
        Import-PatchPaladin | Should -BeTrue
        $script:WPFUpdatesPatchPaladinVersion.Text | Should -Be '0.1.0'
        $script:WPFUpdatesPatchPaladinVersion.Text = ''
        Import-PatchPaladin | Should -BeTrue
        $script:WPFUpdatesPatchPaladinVersion.Text | Should -Be '0.1.0'
    }

    It 'keeps a copy that is already loaded' {
        New-TestModule (Split-Path $script:LocalCopy) '0.1.0'
        Import-Module $script:LocalCopy -Global
        New-TestModule (Join-Path $env:PSModulePath 'PatchPaladin') '1.0.0'
        Import-PatchPaladin | Should -BeTrue
        (Get-Module PatchPaladin).Version | Should -Be '0.1.0'
    }

    It 'reports a copy that fails to load' {
        New-TestModule (Split-Path $script:LocalCopy) '0.1.0' 'throw "broken module"'
        Import-PatchPaladin | Should -BeFalse
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Error' -and $Data -like '*could not be loaded*' }
    }

    It 'gives one clear error for a download instead of one per update type when it is missing' {
        $script:WPFUSCBSelectCatalogSource = [pscustomobject]@{ SelectedItem = 'Patch Paladin' }
        $script:WPFUpdatesW11Main = [pscustomobject]@{ IsChecked = $true }
        $script:WPFUpdatesW11_25H2 = [pscustomobject]@{ IsChecked = $true }
        $script:WPFUpdatesW11_26H2 = [pscustomobject]@{ IsChecked = $true }
        update-patchsource
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Error' }
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Error' -and $Data -like 'Patch Paladin was not found*' }
        Should -Invoke Update-Log -Times 0 -ParameterFilter { $Data -eq 'All downloads complete' }
    }

    It 'lets Make It So continue without it only when there is no Windows 11 LCU MSU to install' {
        check-patchpaladin | Should -BeTrue
        $folder = Join-Path $script:WimRoot 'updates\Windows 11\26H2\LCU\KB1'
        New-Item -Path $folder -ItemType Directory -Force | Out-Null
        'cab' | Set-Content (Join-Path $folder 'update.cab')
        check-patchpaladin | Should -BeTrue
        'msu' | Set-Content (Join-Path $folder 'update.msu')
        check-patchpaladin | Should -BeFalse
        New-TestModule (Split-Path $script:LocalCopy) '0.1.0'
        check-patchpaladin | Should -BeTrue
    }
}

Describe 'Installing and updating Patch Paladin' {
    BeforeAll {
        function Find-Module { param($Name, $Repository, $ErrorAction) }
        function Get-PSRepository { param($Name, $ErrorAction) }
        function Install-Module { param($Name, $RequiredVersion, $Repository, $Scope, [switch]$Force, $ErrorAction) }
        function Show-CustomizationWarning { param($Text, $Title) }
    }
    BeforeEach {
        $script:WimRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:LocalCopy = Join-Path $script:WimRoot 'local\PatchPaladin.psd1'
        $script:modulePath = $env:PSModulePath
        $env:PSModulePath = Join-Path $script:WimRoot 'modules'
        New-Item -Path $env:PSModulePath -ItemType Directory -Force | Out-Null
        Remove-Module PatchPaladin -Force -ErrorAction SilentlyContinue
        $script:PatchPaladinCanUpdate = $null
        $script:WPFUpdatesPatchPaladinVersion = [pscustomobject]@{ Text = '' }
        $script:WPFUpdatesOSDBCurrentVerTextBox = [pscustomobject]@{ Text = '' }
        $script:WPFUpdateOSDBUpdateButton = [pscustomobject]@{ IsEnabled = $false }
        $script:WPFUSCBSelectCatalogSource = [pscustomobject]@{ SelectedItem = 'Patch Paladin' }
        $script:newModule = 'function Get-PaladinUpdate {}'
        Mock Update-Log {}
        Mock Find-Module { [pscustomobject]@{ Version = '1.2.0' } }
        Mock Get-PSRepository { [pscustomobject]@{ Name = 'PSGallery' } }
        Mock Install-Module { New-TestModule (Join-Path $env:PSModulePath "PatchPaladin\$RequiredVersion") $RequiredVersion $script:newModule }
        Mock Show-CustomizationWarning {}
    }
    AfterEach {
        Remove-Module PatchPaladin -Force -ErrorAction SilentlyContinue
        $env:PSModulePath = $script:modulePath
    }

    It 'turns the button on only when there is something to install; installed=<Installed>, source=<Source>' -ForEach @(
        @{ Installed = $null; Source = 'Patch Paladin'; On = $true }
        @{ Installed = '1.1.9'; Source = 'Patch Paladin'; On = $true }
        @{ Installed = '1.1.9'; Source = 'ConfigMgr'; On = $true }
        @{ Installed = '1.1.9'; Source = 'None'; On = $false }
        @{ Installed = '1.2.0'; Source = 'Patch Paladin'; On = $false }
        @{ Installed = '1.10.0'; Source = 'Patch Paladin'; On = $false }
    ) {
        if ($Installed) { New-TestModule (Join-Path $env:PSModulePath "PatchPaladin\$Installed") $Installed }
        $script:WPFUSCBSelectCatalogSource.SelectedItem = $Source
        Get-PatchPaladinCurrentVer | Should -Be '1.2.0'
        $script:WPFUpdatesOSDBCurrentVerTextBox.Text | Should -Be '1.2.0'
        $script:WPFUpdateOSDBUpdateButton.IsEnabled | Should -Be $On
    }

    It 'shows a failed check and leaves the button on to try again' {
        Mock Find-Module { throw 'offline' }
        Get-PatchPaladinCurrentVer | Should -BeNullOrEmpty
        $script:WPFUpdatesOSDBCurrentVerTextBox.Text | Should -Be 'Check Failed'
        $script:WPFUpdateOSDBUpdateButton.IsEnabled | Should -BeTrue
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Warning' -and $Data -like '*offline*' }
    }

    It 'installs for all users and switches to the new version without a restart; before=<Before>' -ForEach @(
        @{ Before = 'nothing' }
        @{ Before = 'the copied folder' }
        @{ Before = 'an older installed version' }
    ) {
        if ($Before -eq 'the copied folder') { New-TestModule (Split-Path $script:LocalCopy) '0.1.0' }
        if ($Before -eq 'an older installed version') { New-TestModule (Join-Path $env:PSModulePath 'PatchPaladin\1.0.0') '1.0.0' }
        Import-PatchPaladin | Out-Null
        Update-PatchPaladin -ShowPopup
        @(Get-Module PatchPaladin).Version | Should -Be '1.2.0'
        $script:WPFUpdatesPatchPaladinVersion.Text | Should -Be '1.2.0'
        $script:WPFUpdateOSDBUpdateButton.IsEnabled | Should -BeFalse
        Should -Invoke Install-Module -Times 1 -Exactly -ParameterFilter { $Scope -eq 'AllUsers' -and $Repository -eq 'PSGallery' -and $Force }
        Should -Invoke Show-CustomizationWarning -Times 0
    }

    It 'keeps the version in use when <Case>, and only shows a popup when used from the button' -ForEach @(
        @{ Case = 'the Gallery cannot be reached'; Break = { Mock Find-Module { throw 'offline' } } }
        @{ Case = 'the install fails'; Break = { Mock Install-Module { throw 'access denied' } } }
        @{ Case = 'the new version is broken'; Break = { $script:newModule = 'throw "broken module"' } }
    ) {
        New-TestModule (Split-Path $script:LocalCopy) '0.1.0'
        Import-PatchPaladin | Out-Null
        . $Break
        Update-PatchPaladin -ShowPopup
        (Get-Module PatchPaladin).Version | Should -Be '0.1.0'
        $script:WPFUpdatesPatchPaladinVersion.Text | Should -Be '0.1.0'
        Should -Invoke Show-CustomizationWarning -Times 1 -Exactly -ParameterFilter { $Text -like '*keep using version 0.1.0*' }
        if ($Case -ne 'the new version is broken') {
            Update-PatchPaladin
            Should -Invoke Show-CustomizationWarning -Times 1 -Exactly
            Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Error' -and $Data -like 'Patch Paladin was not installed or updated.*' }
        }
    }

    It 'explains why the Gallery check failed; registered=<Registered>' -ForEach @(
        @{ Registered = $true; Expected = '*organization blocks the Gallery*offline*'; Unexpected = '*Register-PSRepository*' }
        @{ Registered = $false; Expected = '*Register-PSRepository -Default*'; Unexpected = '*internet connection*' }
    ) {
        Mock Find-Module { throw 'offline' }
        if (-not $Registered) { Mock Get-PSRepository {} }
        Update-PatchPaladin -ShowPopup
        Should -Invoke Show-CustomizationWarning -Times 1 -Exactly -ParameterFilter { $Text -like $Expected -and $Text -notlike $Unexpected }
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Warning' -and $Data -like $Expected }
    }

    It 'suggests copying the module only when no copy is installed; installed=<Installed>' -ForEach @(
        @{ Installed = $false; Times = 1 }
        @{ Installed = $true; Times = 0 }
    ) {
        if ($Installed) { New-TestModule (Join-Path $env:PSModulePath 'PatchPaladin\1.0.0') '1.0.0' }
        Mock Install-Module { throw 'blocked' }
        Update-PatchPaladin -ShowPopup
        Should -Invoke Show-CustomizationWarning -Times $Times -Exactly -ParameterFilter { $Text -like '*copy it to C:\PatchPaladin*' }
    }

    It 'installs nothing when it is already current' {
        New-TestModule (Join-Path $env:PSModulePath 'PatchPaladin\1.2.0') '1.2.0'
        Update-PatchPaladin -ShowPopup
        Should -Invoke Install-Module -Times 0
        Should -Invoke Show-CustomizationWarning -Times 0
    }

    It 'only installs at startup with -UpdatePoShModules and -DownloadUpdates; update=<Update>, download=<Download>' -ForEach @(
        @{ Update = $true; Download = $true; Installs = 1 }
        @{ Update = $true; Download = $false; Installs = 0 }
        @{ Update = $false; Download = $true; Installs = 0 }
    ) {
        $startup = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.IfStatementAst] -and $node.Clauses[0].Item1.Extent.Text -like '$UpdatePoShModules -eq*'
        }, $true)
        $startup | Should -Not -BeNullOrEmpty
        $UpdatePoShModules = $Update
        $DownloadUpdates = $Download
        . ([scriptblock]::Create($startup.Extent.Text))
        Should -Invoke Find-Module -Times 1 -Exactly
        Should -Invoke Install-Module -Times $Installs -Exactly
    }
}

Describe 'Patch Paladin download logging' {
    BeforeAll {
        function Get-PaladinUpdate { param($UpdateOS, $UpdateBuild, $UpdateGroup, $ErrorAction) }
        function check-superceded { param($action, $OS, $Build) }
        function Save-PaladinUpdate {
            [CmdletBinding()]
            param([Parameter(ValueFromPipeline)]$InputObject, $DownloadPath)
            process {
                Write-Host "Downloading $InputObject.msu"
                if ($InputObject -eq $script:warnGroup) { Write-Warning "$InputObject hash mismatch" }
                if ($InputObject -eq $script:failGroup) { Write-Error "$InputObject failed" }
                "$InputObject.msu"
            }
        }
    }
    BeforeEach {
        $script:failGroup = $null
        $script:warnGroup = $null
        $script:WimRoot = $TestDrive
        $script:WPFUpdatesCBEnableOptional = [pscustomobject]@{ IsChecked = $true }
        $script:WPFUpdatesCBEnableDynamic = [pscustomobject]@{ IsChecked = $true }
        Mock Update-Log {}
        Mock Import-PatchPaladin { $true }
        Mock Get-PaladinUpdate { $UpdateGroup }
    }

    It 'logs the file name for every update type and still returns only the saved files' {
        $groups = 'SSU', 'AdobeSU', 'LCU', 'DotNet', 'DotNetCU', 'Optional', 'SetupDU'
        $result = download-patches -build '26H2' -OS 'Windows 11'
        $result | Should -Be ($groups | ForEach-Object { "$_.msu" })
        foreach ($group in $groups) {
            Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Data -eq "Downloading $group.msu" -and $Class -eq 'Information' }
        }
    }

    It 'logs warnings from the lookup and the download without treating them as updates or files' {
        Mock Get-PaladinUpdate { Write-Warning "$UpdateGroup lookup warning"; $UpdateGroup }
        $script:warnGroup = 'LCU'
        $result = download-patches -build '26H2' -OS 'Windows 11'
        $result | Should -Be 'SSU.msu', 'AdobeSU.msu', 'LCU.msu', 'DotNet.msu', 'DotNetCU.msu', 'Optional.msu', 'SetupDU.msu'
        Should -Invoke Update-Log -Times 7 -Exactly -ParameterFilter { $Data -like '* lookup warning' -and $Class -eq 'Warning' }
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Data -eq 'LCU hash mismatch' -and $Class -eq 'Warning' }
    }

    It 'logs the file name before a failure, and still reports the failure' {
        $script:failGroup = 'LCU'
        { download-patches -build '26H2' -OS 'Windows 11' } | Should -Throw '*One or more downloads failed*'
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Data -eq 'Downloading LCU.msu' }
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Data -eq 'LCU failed' -and $Class -eq 'Error' }
    }
}

Describe 'Command line downloads with -DownloadUpdates' {
    BeforeAll {
        $script:accepted = ($ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'Win11Version' }).Attributes |
            Where-Object { $_.TypeName.Name -eq 'ValidateSet' } | ForEach-Object { $_.PositionalArguments.Value }
        $block = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.IfStatementAst] -and $node.Clauses[0].Item1.Extent.Text -eq '$DownloadUpdates -eq $true'
        }, $true)
        if (-not $block) { throw 'Missing the DownloadUpdates block' }
        $script:downloadBlock = [scriptblock]::Create($block.Extent.Text)
        function invoke-MEMCMUpdateSupersedence { param($prod, $Ver) }
        function invoke-MEMCMUpdatecatalog { param($prod, $Ver) }
    }
    BeforeEach {
        $DownloadUpdates = $true
        $UpdatePoShModules = $Server2016 = $Server2019 = $Server2022 = $false
        $Win10Version = $Win11Version = 'none'
        $script:WPFUSCBSelectCatalogSource = [pscustomobject]@{ SelectedIndex = 1 }
        $script:downloads = [collections.generic.list[string]]::new()
        Mock download-patches { $script:downloads.Add("$OS $build") }
        Mock invoke-MEMCMUpdateSupersedence {}
        Mock invoke-MEMCMUpdatecatalog { $script:downloads.Add("CM $prod $Ver") }
        Mock download-onedrive {}
    }

    It 'downloads the chosen Windows 11 version without -Win10Version, for every accepted version' {
        $script:accepted | Should -Contain '26H2'
        foreach ($Win11Version in $script:accepted | Where-Object { $_ -ne 'all' }) {
            $script:downloads.Clear()
            . $script:downloadBlock
            $script:downloads | Should -Be "Windows 11 $Win11Version"
        }
    }

    It 'downloads <Expected> and OneDrive <OneDrive> time(s); Win10=<Win10>, Win11=<Win11>, source=<Source>' -ForEach @(
        @{ Win10 = 'none'; Win11 = 'all'; Source = 1; OneDrive = 1; Expected = 'Windows 11 24H2', 'Windows 11 25H2', 'Windows 11 26H2' }
        @{ Win10 = 'none'; Win11 = 'all'; Source = 2; OneDrive = 1; Expected = 'CM Windows 11 24H2', 'CM Windows 11 25H2', 'CM Windows 11 26H2' }
        @{ Win10 = '1809'; Win11 = '26H2'; Source = 1; OneDrive = 1; Expected = 'Windows 10 1809', 'Windows 11 26H2' }
        @{ Win10 = '1809'; Win11 = 'none'; Source = 1; OneDrive = 1; Expected = @('Windows 10 1809') }
        @{ Win10 = 'none'; Win11 = 'none'; Source = 1; OneDrive = 0; Expected = @() }
    ) {
        $Win10Version = $Win10
        $Win11Version = $Win11
        $script:WPFUSCBSelectCatalogSource.SelectedIndex = $Source
        . $script:downloadBlock
        $script:downloads -join ',' | Should -Be ($Expected -join ',')
        Should -Invoke download-onedrive -Times $OneDrive -Exactly
        Should -Invoke download-onedrive -Times $OneDrive -Exactly -ParameterFilter { [bool]$Include32Bit -eq ($Win10 -eq '1809') }
    }
}

Describe 'Check for updates when running with Patch Paladin' {
    BeforeAll {
        function Get-PaladinUpdate { param($UpdateOS, $UpdateBuild, $UpdateGroup, $ErrorAction) }
        function check-mountpath { param($path, $clean) }
        function load-config { param($filename) }
    }
    BeforeEach {
        $script:WimRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -Path (Join-Path $script:WimRoot 'Staging') -ItemType Directory -Force | Out-Null
        $script:auto = $true
        $script:SkipFreeSpaceCheck = $true
        $script:FailedConfigs = $null
        $script:UpdateCheckFailed = $false
        $script:WPFMISOneDriveCheckBox = [pscustomobject]@{ IsChecked = $true }
        $script:WPFMISMountTextBox = [pscustomobject]@{ Text = 'TestMount' }
        $script:WPFMISWimNameTextBox = [pscustomobject]@{ Text = 'test.wim' }
        $script:WPFSourceWIMSelectWIMTextBox = [pscustomobject]@{ Text = 'source.wim' }
        $script:WPFCMCBImageType = [pscustomobject]@{ SelectedItem = 'Disabled' }
        $script:WPFUSCBSelectCatalogSource = [pscustomobject]@{ SelectedItem = 'Patch Paladin' }
        $script:WPFMISCBCheckForUpdates = [pscustomobject]@{ IsChecked = $true; IsEnabled = $false }
        foreach ($box in 'WPFJSONEnableCheckBox', 'WPFMISDotNetCheckBox', 'WPFUpdatesEnableCheckBox', 'WPFCustomCBInboxApps') {
            Set-Variable -Name $box -Scope Script -Value ([pscustomobject]@{ IsChecked = $false })
        }
        Mock Update-Log {}
        Mock Import-PatchPaladin { $true }
        Mock Get-PaladinUpdate { [pscustomobject]@{ KBNumber = '1' } }
        # The real function passes the saved files down the pipeline.
        Mock download-patches { 'saved file' }
        Mock download-onedrive {}
    }

    It 'returns only true after downloading for the source WIM version' {
        $result = check-currentupdates
        $result | Should -BeOfType [bool]
        $result | Should -BeTrue
        Should -Invoke download-patches -Times 1 -Exactly -ParameterFilter { $OS -eq 'Windows 11' -and $build -eq '26H2' }
        Should -Invoke download-onedrive -Times 1 -Exactly
    }

    It 'downloads the 32-bit OneDrive installer only for Windows 10 1809; <OS> <Build>' -ForEach @(
        @{ OS = 'Windows 10'; Build = 1809; Include = $true }
        @{ OS = 'Windows 10'; Build = '22H2'; Include = $false }
        @{ OS = 'Windows 11'; Build = '26H2'; Include = $false }
    ) {
        $script:os = $OS
        $script:build = $Build
        Mock get-windowstype { $script:os }
        Mock get-winvernum { $script:build }
        check-currentupdates | Should -BeTrue
        Should -Invoke download-onedrive -Times 1 -Exactly -ParameterFilter { [bool]$Include32Bit -eq $Include }
    }

    It 'follows the 1809 check boxes on the Update Catalog tab; source=<Source>, Windows 10=<Main>, 1809=<Ticked1809>' -ForEach @(
        @{ Source = 'Patch Paladin'; Main = $true; Ticked1809 = $true; Include = $true }
        @{ Source = 'Patch Paladin'; Main = $false; Ticked1809 = $true; Include = $false }
        @{ Source = 'ConfigMgr'; Main = $true; Ticked1809 = $true; Include = $true }
        @{ Source = 'ConfigMgr'; Main = $true; Ticked1809 = $false; Include = $false }
    ) {
        function invoke-MEMCMUpdateSupersedence { param($prod, $Ver) }
        function invoke-MEMCMUpdatecatalog { param($prod, $Ver) }
        $script:WPFUSCBSelectCatalogSource.SelectedItem = $Source
        $script:WPFUpdatesW10Main = [pscustomobject]@{ IsChecked = $Main }
        $script:WPFUpdatesW10_1809 = [pscustomobject]@{ IsChecked = $Ticked1809 }
        $script:WPFUpdatesW11Main = [pscustomobject]@{ IsChecked = $false }
        update-patchsource
        Should -Invoke download-onedrive -Times 1 -Exactly
        Should -Invoke download-onedrive -Times 1 -Exactly -ParameterFilter { [bool]$Include32Bit -eq $Include }
    }

    It 'skips OneDrive when the build does not update it' {
        $script:WPFMISOneDriveCheckBox.IsChecked = $false
        check-currentupdates | Should -BeTrue
        Should -Invoke download-onedrive -Times 0
    }

    It 'fails when <Case>' -ForEach @(
        @{ Case = 'Patch Paladin is missing'; Break = { Mock Import-PatchPaladin { $false } } }
        @{ Case = 'the version is not recognized'; Break = { Mock get-winvernum {} } }
        @{ Case = 'the lookup fails'; Break = { Mock Get-PaladinUpdate { throw 'offline' } } }
        @{ Case = 'no cumulative update is found'; Break = { Mock Get-PaladinUpdate {} } }
        @{ Case = 'the lookup only returns a warning'; Break = { Mock Get-PaladinUpdate { Write-Warning 'No supported product' } } }
        @{ Case = 'a download fails'; Break = { Mock download-patches { throw 'download failed' } } }
        @{ Case = 'the OneDrive download fails'; Break = { Mock download-onedrive { throw 'download failed' } } }
    ) {
        . $Break
        check-currentupdates | Should -BeFalse
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Error' -and $Data -like 'The update check failed, so the build was stopped.*' }
    }

    It 'stops Make It So before copying the WIM only when a selected Patch Paladin check fails; source=<Source>, ticked=<Ticked>, passes=<Passes>' -ForEach @(
        @{ Source = 'Patch Paladin'; Ticked = $true; Passes = $false; Checks = 1; Copies = 0 }
        @{ Source = 'Patch Paladin'; Ticked = $true; Passes = $true; Checks = 1; Copies = 1 }
        @{ Source = 'Patch Paladin'; Ticked = $false; Passes = $false; Checks = 0; Copies = 1 }
        @{ Source = 'ConfigMgr'; Ticked = $true; Passes = $false; Checks = 0; Copies = 1 }
    ) {
        $script:WPFUSCBSelectCatalogSource.SelectedItem = $Source
        $script:WPFMISCBCheckForUpdates.IsChecked = $Ticked
        $script:passes = $Passes
        Mock check-currentupdates { $script:passes }
        # Failing the copy ends the build at the first step after the pre-flight checks.
        Mock Copy-Item { throw 'Reached the copy' }
        MakeItSo
        Should -Invoke check-currentupdates -Times $Checks -Exactly
        Should -Invoke Copy-Item -Times $Copies -Exactly -ParameterFilter { $Path -eq 'source.wim' }
    }

    It 'reports a command line config as not built, and still builds the next one' {
        Mock load-config {}
        Mock MakeItSo { if ($script:failNext) { $script:UpdateCheckFailed = $true } }
        $script:failNext = $true
        run-configfile -filename 'bad.xml'
        $script:failNext = $false
        run-configfile -filename 'good.xml'
        $script:FailedConfigs | Should -Be 'bad.xml'
        Should -Invoke MakeItSo -Times 2 -Exactly
    }

    It 'turns the check box on for Patch Paladin and keeps the current choice' {
        foreach ($control in 'UpdateOSDBUpdateButton', 'UpdatesDownloadNewButton', 'UpdatesW10Main', 'UpdatesS2019', 'UpdatesS2016', 'UpdatesW11_21H2') {
            Set-Variable -Name "WPF$control" -Scope Script -Value ([pscustomobject]@{ IsEnabled = $false })
        }
        invoke-UpdateTabOptions
        $script:WPFMISCBCheckForUpdates.IsEnabled | Should -BeTrue
        $script:WPFMISCBCheckForUpdates.IsChecked | Should -BeTrue
    }
}
