BeforeAll {
    $script:sourcePath = Join-Path $PSScriptRoot '..\WIMWitch.ps1'
    $tokens = $null
    $errors = $null
    $script:ast = [System.Management.Automation.Language.Parser]::ParseFile($script:sourcePath, [ref]$tokens, [ref]$errors)
    if ($errors) { throw ($errors | Out-String) }
    $names = @('Get-LpFodMedia', 'Get-LpFodRepositoryVersion', 'Get-LpFodSource', 'Get-LpFodCapabilities',
        'Import-LpFodContent', 'Publish-LpFodRepository', 'Write-ImportStep', 'Get-InboxAppsMedia', 'Get-InboxAppsSource', 'Assert-LpFodFreeSpace', 'Write-LpFodDownloadProgress', 'Save-LpFodHttpFile', 'Save-LpFodIso', 'Invoke-LpFodIso',
        'Clear-LpFodImportSource', 'Select-ImportOtherItems', 'Get-ExistingImport', 'Confirm-ImportReplacement', 'Invoke-ImportOtherContent', 'Update-LpFodMediaControls', 'Invoke-LpFodMediaAction',
        'apply-LanguagePacks', 'apply-FODs', 'select-LPFODCriteria', 'select-FODs',
        'select-LanguagePacks', 'Update-DefaultLanguageList', 'apply-defaultlanguage', 'Test-LanguagePackInboxApps', 'Show-MissingInboxApps', 'Test-SourceWimSelected', 'Show-CustomizationWarning', 'import-LanguagePacks', 'import-FOD')
    foreach ($name in $names) {
        $definition = $script:ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true)
        if (-not $definition) { throw "Missing function: $name" }
        . ([scriptblock]::Create($definition.Extent.Text.Replace('$PSScriptRoot', '$script:WimRoot')))
    }
    function Update-Log { param($Data, $Class) }
    function get-windowstype { 'Windows 11' }
    function get-winvernum { '25H2' }
    Import-Module BitsTransfer -ErrorAction Stop
    Import-Module Dism -ErrorAction Stop
    $script:fixture = Join-Path $TestDrive 'fixture'
    New-Item -Path (Join-Path $script:fixture 'metadata') -ItemType Directory -Force | Out-Null
    'metadata' | Set-Content (Join-Path $script:fixture 'metadata\index')
    'LP' | Set-Content (Join-Path $script:fixture 'Microsoft-Windows-Client-Language-Pack_x64_fr-fr.cab')
    'neutral' | Set-Content (Join-Path $script:fixture 'Neutral-Package.cab')
    'satellite' | Set-Content (Join-Path $script:fixture 'Satellite-wow64-fr-fr.cab')
    $mum = Join-Path $TestDrive 'test.mum'
    @'
<assembly xmlns="urn:schemas-microsoft-com:asm.v3" displayName="Test capability">
  <assemblyIdentity name="Test-Package" version="10.0.26100.1" processorArchitecture="amd64" />
  <package><declareCapability>
    <capability><capabilityIdentity name="Language.Basic" language="fr-fr" version="1.0" /></capability>
    <capability><capabilityIdentity name="Test.Neutral" /></capability>
  </declareCapability></package>
</assembly>
'@ | Set-Content -LiteralPath $mum -Encoding UTF8
    $ddf = Join-Path $TestDrive 'test.ddf'
    @"
.Set Cabinet=on
.Set Compress=on
.Set CabinetNameTemplate=FoDMetadata_Client.cab
.Set DiskDirectoryTemplate=$script:fixture
.Set RptFileName=$TestDrive\test.rpt
.Set InfFileName=$TestDrive\test.inf
"$mum"
"@ | Set-Content -LiteralPath $ddf
    & "$env:SystemRoot\System32\makecab.exe" /F $ddf | Out-Null
    if ($LASTEXITCODE) { throw 'Cannot create test metadata CAB.' }
}

Describe 'Windows 11 LP and FoD media workflow' {
    BeforeEach {
        $script:WimRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -Path $script:WimRoot -ItemType Directory | Out-Null
        $script:source = Join-Path $script:WimRoot 'media\LanguagesAndOptionalFeatures'
        New-Item -Path (Split-Path $script:source) -ItemType Directory -Force | Out-Null
        Copy-Item -LiteralPath $script:fixture -Destination $script:source -Recurse
        $script:WPFMISMountTextBox = [pscustomobject]@{ Text = 'TestMount' }
        $script:WPFSourceWimTBVersionNum = [pscustomobject]@{ Text = '25H2' }
        $script:WPFCustomLBLangPacks = [pscustomobject]@{ Items = [collections.arraylist]::new() }
        $script:WPFCustomCBDefaultLanguage = [pscustomobject]@{ Items = [collections.arraylist]::new(); SelectedItem = $null }
        $script:WPFCustomLBFOD = [pscustomobject]@{ Items = [collections.arraylist]::new() }
        $script:WPFImportOtherLBList = [pscustomobject]@{ Items = [collections.arraylist]::new() }
        $script:WPFImportOtherTBPath = [pscustomobject]@{ Text = $script:source + '\' }
        $script:WPFImportOtherCBType = [pscustomobject]@{ SelectedItem = 'Feature On Demand' }
        $script:WPFImportOtherCBWinOS = [pscustomobject]@{ SelectedItem = 'Windows 11' }
        $script:WPFImportOtherCBWinVer = [pscustomobject]@{ SelectedItem = '25H2' }
        $script:LpFodImportIso = $null
        $script:ImportError = $null
        foreach ($name in 'ImportOtherBDownloadUse', 'ImportOtherBLocalISO', 'ImportOtherBSelectPath', 'ImportOtherBImport') {
            Set-Variable -Name "WPF$name" -Scope Script -Value ([pscustomobject]@{ IsEnabled = $true })
        }
        foreach ($combo in @($WPFImportOtherCBType, $WPFImportOtherCBWinOS, $WPFImportOtherCBWinVer)) {
            $combo | Add-Member -NotePropertyName IsEnabled -NotePropertyValue $true
        }
        $script:WPFImportOtherMediaStatus = $null
        $script:demomode = $false
        Mock Update-Log {}
    }

    It 'shares media and repositories for <Version> without merging 26H1' -ForEach @(
        @{ Version = '22H2'; Shared = '22H2' }
        @{ Version = '23H2'; Shared = '22H2' }
        @{ Version = '24H2'; Shared = '24H2' }
        @{ Version = '25H2'; Shared = '24H2' }
        @{ Version = '26H2'; Shared = '24H2' }
    ) {
        (Get-LpFodMedia $Version).Version | Should -Be $Shared
        Get-LpFodRepositoryVersion $Version | Should -Be $Shared
        Get-LpFodRepositoryVersion '26H1' | Should -Be '26H1'
        { Get-LpFodMedia '26H1' } | Should -Throw '*No verified*'
        if ($Version -eq '26H2') { Should -Invoke Update-Log -ParameterFilter { $Class -eq 'Information' -and $Data -eq '26H2 uses 24H2/25H2 LP/FoD media.' } }
    }

    It 'reads capability identities from a real CAB instead of package filenames' {
        $capabilities = @(Get-LpFodCapabilities -Source (Split-Path $script:source))
        $capabilities.Count | Should -Be 2
        $capabilities.Name | Should -Contain 'Language.Basic~~~fr-fr~0.0.1.0'
        $capabilities.Name | Should -Contain 'Test.Neutral~~~~0.0.0.0'
        $capabilities.Build | Select-Object -Unique | Should -Be 26100
    }

    It 'imports the complete repository including WOW64 satellites and metadata into the shared version' {
        Import-LpFodContent -Winver '25H2' -Source (Split-Path $script:source) -Type 'Feature On Demand'
        $destination = Join-Path $script:WimRoot 'imports\FODs\Windows 11\24H2'
        foreach ($file in 'FoDMetadata_Client.cab', 'metadata\index', 'Satellite-wow64-fr-fr.cab', 'Neutral-Package.cab') {
            Test-Path -LiteralPath (Join-Path $destination $file) | Should -BeTrue
        }
        Test-Path (Join-Path $script:WimRoot 'imports\FODs\Windows 11\25H2') | Should -BeFalse
    }

    It 'preserves an existing repository when the staged copy fails' {
        $destination = Join-Path $script:WimRoot 'imports\FODs\Windows 11\24H2'
        New-Item -Path $destination -ItemType Directory -Force | Out-Null
        'keep' | Set-Content (Join-Path $destination 'existing')
        Mock Copy-Item { throw 'Copy failed' }
        { Import-LpFodContent -Winver '24H2' -Source $script:source -Type 'Feature On Demand' } | Should -Throw '*Copy failed*'
        Get-Content (Join-Path $destination 'existing') | Should -Be 'keep'
        @(Get-ChildItem (Split-Path $destination) -Filter '*.import-*').Count | Should -Be 0
    }

    It 'rejects mismatched media for <Version> before creating an import repository' -ForEach @(
        @{ Version = '23H2' }
        @{ Version = '26H1' }
        @{ Version = '21H2' }
    ) {
        { Import-LpFodContent -Winver $Version -Source $script:source -Type 'Feature On Demand' } | Should -Throw '*does not match*'
        Test-Path (Join-Path $script:WimRoot 'imports\FODs') | Should -BeFalse
    }

    It 'rejects incomplete metadata and corrupt CABs explicitly' {
        Remove-Item -LiteralPath (Join-Path $script:source 'metadata') -Recurse
        { Get-LpFodSource $script:source } | Should -Throw '*Incomplete*'
        New-Item -Path (Join-Path $script:source 'metadata') -ItemType Directory | Out-Null
        'corrupt' | Set-Content (Join-Path $script:source 'FoDMetadata_Client.cab')
        { Get-LpFodCapabilities $script:source } | Should -Throw '*FoD*'
    }

    It 'keeps LP selection and application filename-based while using the shared repository' {
        $name = 'Microsoft-Windows-Client-Language-Pack_x64_fr-fr.cab'
        Import-LpFodContent -Winver '25H2' -Source $script:source -Type 'Language Pack' -Items $name
        $script:WPFCustomLBLangPacks.Items.Add($name) | Out-Null
        Mock Add-WindowsPackage {}
        apply-LanguagePacks
        Should -Invoke Add-WindowsPackage -Times 1 -Exactly -ParameterFilter {
            $PackagePath -eq (Join-Path $script:WimRoot 'imports\Lang\Windows 11\24H2\LanguagePacks\Microsoft-Windows-Client-Language-Pack_x64_fr-fr.cab')
        }
        { Import-LpFodContent -Winver '25H2' -Source $script:source -Type 'Language Pack' -Items '..\bad.cab' } | Should -Throw '*Invalid*'
    }

    It 'retains manual LP-only folder imports with an explicit compatibility warning' {
        $capabilities = @([pscustomobject]@{ Build = 22000; Architecture = 'arm64' })
        $folder = Join-Path $script:WimRoot 'standalone'
        New-Item -Path $folder -ItemType Directory | Out-Null
        $name = 'Microsoft-Windows-Client-Language-Pack_x64_fr-fr.cab'
        Copy-Item -LiteralPath (Join-Path $script:source $name) -Destination $folder
        Import-LpFodContent -Winver '25H2' -Source $folder -Type 'Language Pack' -Items $name
        Should -Invoke Update-Log -ParameterFilter { $Class -eq 'Warning' -and $Data -like '*cannot be prevalidated*' }
    }

    It 'selects capability identities and applies them with the complete repository and no Windows Update fallback' {
        Import-LpFodContent -Winver '25H2' -Source $script:source -Type 'Feature On Demand'
        Mock Out-GridView { if ($InputObject.Name -like 'Language.Basic*') { $InputObject } }
        Mock Update-Log { if ($Class -eq 'Error') { throw $Data } }
        select-LPFODCriteria -Type 'FOD'
        $script:WPFCustomLBFOD.Items.Count | Should -Be 1
        Mock Get-WindowsCapability { [pscustomobject]@{ Name = $Name } }
        Mock Add-WindowsCapability {}
        apply-FODs
        Should -Invoke Add-WindowsCapability -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'Language.Basic~~~fr-fr~0.0.1.0' -and $LimitAccess -and
            $Source -eq (Join-Path $script:WimRoot 'imports\FODs\Windows 11\24H2\')
        }
    }

    It 'rejects saved CAB-name FoD selections instead of passing them to DISM' {
        $script:WPFCustomLBFOD.Items.Add('old-package.cab') | Out-Null
        Mock Add-WindowsCapability {}
        apply-FODs
        Should -Invoke Add-WindowsCapability -Times 0
        Should -Invoke Update-Log -ParameterFilter { $Class -eq 'Error' -and $Data -like '*not a capability identity*' }
    }

    It 'reports whether whole-ISO content is imported for every release that shares it' {
        (Get-ExistingImport).Status | Should -BeLike '*not imported yet*'
        Import-LpFodContent -Winver '24H2' -Source $script:source -Type 'Feature On Demand'
        $script:WPFImportOtherCBWinVer.SelectedItem = '26H2'
        (Get-ExistingImport).Complete | Should -BeTrue
        (Get-ExistingImport).Status | Should -BeLike '*already imported*24H2, 25H2 and 26H2*'
        $script:WPFImportOtherCBWinVer.SelectedItem = '23H2'
        (Get-ExistingImport).Complete | Should -BeFalse
        $script:WPFImportOtherCBWinVer.SelectedItem = '25H2'
        Remove-Item (Join-Path $script:WimRoot 'imports\FODs\Windows 11\24H2\metadata') -Recurse
        (Get-ExistingImport).Complete | Should -BeFalse
        (Get-ExistingImport).Status | Should -BeLike '*incomplete*'
        $script:WPFImportOtherCBType.SelectedItem = 'Language Pack'
        Get-ExistingImport | Should -BeNullOrEmpty
    }

    It 'after selecting language packs, ticks the Inbox Apps box and warns if they are not imported; imported=<Imported>, picked=<Picked>' -ForEach @(
        @{ Imported = $false; Picked = $true; Warnings = 1 }
        @{ Imported = $true; Picked = $true; Warnings = 0 }
        @{ Imported = $false; Picked = $false; Warnings = 0 }
        @{ Imported = $true; Picked = $false; Warnings = 0 }
    ) {
        $script:WPFCustomCBInboxApps = [pscustomobject]@{ IsChecked = $false }
        Import-LpFodContent -Winver '25H2' -Source $script:source -Type 'Language Pack' -Items 'Microsoft-Windows-Client-Language-Pack_x64_fr-fr.cab'
        # The import tab points at another release, which must not affect the check.
        $script:WPFImportOtherCBWinVer.SelectedItem = '23H2'
        if ($Imported) {
            $folder = Join-Path $script:WimRoot 'imports\InboxApps\Windows 11\24H2'
            New-Item -Path $folder -ItemType Directory -Force | Out-Null
            'app' | Set-Content (Join-Path $folder 'Microsoft.SecHealthUI_8wekyb3d8bbwe.x64.appx')
        }
        Mock Out-GridView { if ($Picked) { $InputObject } }
        Mock Show-CustomizationWarning {}
        select-LPFODCriteria -Type 'LP'
        $script:WPFCustomLBLangPacks.Items.Count | Should -Be ([int]$Picked)
        Should -Invoke Show-CustomizationWarning -Times $Warnings -Exactly -ParameterFilter { $Text -like '*24H2, 25H2 or 26H2*' }
        Should -Invoke Show-CustomizationWarning -Times $Warnings -Exactly
        $script:WPFCustomCBInboxApps.IsChecked | Should -Be $Picked
    }

    It 'reports the download attempt before anything else happens, and only for the download button; action=<Action>' -ForEach @(
        @{ Action = 'DownloadUse'; Expected = 'Attempting to download the Inbox Apps ISO|prompt' }
        @{ Action = 'Local'; Expected = 'prompt' }
    ) {
        $script:order = [collections.generic.list[string]]::new()
        $script:WPFImportOtherCBType.SelectedItem = 'Inbox Apps'
        Mock Update-Log { $script:order.Add($Data) }
        Mock Confirm-ImportReplacement { $script:order.Add('prompt'); $false }
        Mock Update-LpFodMediaControls {}
        Invoke-LpFodMediaAction -Action $Action
        $script:order -join '|' | Should -Be $Expected
    }

    It 'shows only download progress and errors on screen, and logs every step' {
        Add-Type -AssemblyName PresentationFramework
        $script:WPFImportOtherMediaStatus = [Windows.Controls.TextBlock]::new()
        Write-ImportStep 'Attempting to download the Inbox Apps ISO'
        $script:WPFImportOtherMediaStatus.Text | Should -BeNullOrEmpty
        Write-LpFodDownloadProgress -Bytes 50 -Length 100
        $script:WPFImportOtherMediaStatus.Text | Should -Be 'Downloading ISO: 50%'
        Update-LpFodMediaControls
        $script:WPFImportOtherMediaStatus.Text | Should -Be 'Feature On Demand files not imported yet.'
        Write-ImportStep 'Importation failed: test' -Class Error
        Update-LpFodMediaControls
        $script:WPFImportOtherMediaStatus.Text | Should -Be 'Importation failed: test'
        Should -Invoke Update-Log -Times 2 -Exactly
    }

    It 'shows the source path with a single trailing backslash' {
        $script:WPFImportOtherTBPath.Text = $script:source + '\'
        Select-ImportOtherItems
        $script:WPFImportOtherTBPath.Text | Should -Be ($script:source + '\')
    }

    It 'asks for a source WIM instead of reporting missing imports when none is selected; type=<Type>, version=<Version>' -ForEach @(
        @{ Type = 'LP'; Version = 'Version Number' }
        @{ Type = 'LXP'; Version = 'Version Number' }
        @{ Type = 'FOD'; Version = 'Version Number' }
        @{ Type = 'LP'; Version = '' }
    ) {
        $script:WPFSourceWimTBVersionNum.Text = $Version
        Mock Show-CustomizationWarning {}
        select-LPFODCriteria -Type $Type
        Should -Invoke Show-CustomizationWarning -Times 1 -Exactly -ParameterFilter { $Text -like '*Source WIM tab*' }
        Should -Invoke Update-Log -Times 0 -ParameterFilter { $Data -like 'Source not found*' }
    }

    It 'offers the selected language packs as the default language, and resets when that pack is removed' {
        $script:WPFCustomLBLangPacks.Items.AddRange(@('Microsoft-Windows-Client-Language-Pack_x64_fr-fr.cab', 'Microsoft-Windows-Client-Language-Pack_x64_sr-latn-rs.cab'))
        Update-DefaultLanguageList
        $script:WPFCustomCBDefaultLanguage.Items -join ',' | Should -Be 'Leave unchanged,fr-fr,sr-latn-rs'
        $script:WPFCustomCBDefaultLanguage.SelectedItem | Should -Be 'Leave unchanged'
        Update-DefaultLanguageList -Selected 'fr-fr'
        $script:WPFCustomLBLangPacks.Items.RemoveAt(1)
        Update-DefaultLanguageList
        $script:WPFCustomCBDefaultLanguage.SelectedItem | Should -Be 'fr-fr'
        $script:WPFCustomLBLangPacks.Items.Clear()
        Update-DefaultLanguageList
        $script:WPFCustomCBDefaultLanguage.SelectedItem | Should -Be 'Leave unchanged'
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Warning' -and $Data -like '*fr-fr is no longer*' }
    }

    It 'applies the chosen default language and reports a DISM failure; choice=<Choice>, exit code=<ExitCode>' -ForEach @(
        @{ Choice = 'fr-fr'; ExitCode = 0; Calls = 1; Failures = 0 }
        @{ Choice = 'fr-fr'; ExitCode = 87; Calls = 1; Failures = 1 }
        @{ Choice = 'Leave unchanged'; ExitCode = 0; Calls = 0; Failures = 0 }
        @{ Choice = $null; ExitCode = 0; Calls = 0; Failures = 0 }
    ) {
        $script:WPFCustomCBDefaultLanguage.SelectedItem = $Choice
        Mock Start-Process { [pscustomobject]@{ ExitCode = $ExitCode } }
        apply-defaultlanguage
        Should -Invoke Start-Process -Times $Calls -Exactly -ParameterFilter { "$ArgumentList" -eq '/English /Image:"TestMount" /Set-AllIntl:fr-fr' }
        Should -Invoke Update-Log -Times $Failures -Exactly -ParameterFilter { $Class -eq 'Error' }
    }

    It 'still reports missing imports when a source WIM is selected' {
        Mock Show-CustomizationWarning {}
        select-LPFODCriteria -Type 'LP'
        Should -Invoke Show-CustomizationWarning -Times 0
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Error' -and $Data -like 'Source not found*language packs*' }
    }

    It 'does nothing when replacing an existing import is declined' {
        Mock Confirm-ImportReplacement { $false }
        Mock Save-LpFodIso {}
        Mock import-FOD {}
        Mock Update-LpFodMediaControls {}
        $script:WPFImportOtherLBList.Items.Add('Complete FoD repository') | Out-Null
        Invoke-LpFodMediaAction -Action 'DownloadUse'
        Invoke-ImportOtherContent
        Should -Invoke Save-LpFodIso -Times 0
        Should -Invoke import-FOD -Times 0
        Should -Invoke Update-Log -Times 0 -ParameterFilter { $Data -eq 'Importation complete' }
        $script:WPFImportOtherBImport.IsEnabled | Should -BeTrue
    }

    It 'asks about replacing files at Import unless a chosen ISO was already confirmed; pending=<Pending>' -ForEach @(
        @{ Pending = $true; Asks = 0 }
        @{ Pending = $false; Asks = 1 }
    ) {
        Mock Confirm-ImportReplacement { $true }
        Mock import-FOD {}
        if ($Pending) { $script:LpFodImportIso = [pscustomobject]@{ Path = 'test.iso'; Owned = $false } }
        $script:WPFImportOtherLBList.Items.Add('Complete FoD repository') | Out-Null
        Invoke-ImportOtherContent
        Should -Invoke Confirm-ImportReplacement -Times $Asks -Exactly
        Should -Invoke import-FOD -Times 1 -Exactly
    }

    It 'dismounts only ISO media it mounted, including after an import failure' -ForEach @(
        @{ Attached = $false; Expected = 1 }
        @{ Attached = $true; Expected = 0 }
    ) {
        Mock Get-DiskImage { [pscustomobject]@{ Attached = $Attached; DevicePath = '\\.\CDROM9' } }
        Mock Mount-DiskImage {}
        Mock Get-LpFodSource { $script:source }
        Mock Dismount-DiskImage {}
        { Invoke-LpFodIso -Path 'test.iso' -Action { throw 'Import failed' } } | Should -Throw '*Import failed*'
        Should -Invoke Mount-DiskImage -Times $Expected -Exactly
        Should -Invoke Mount-DiskImage -Times $Expected -Exactly -ParameterFilter { $NoDriveLetter }
        Should -Invoke Get-LpFodSource -Times 1 -Exactly -ParameterFilter { $Source -eq '\\.\CDROM9\' }
        Should -Invoke Dismount-DiskImage -Times $Expected -Exactly
    }

    It 'uses a matching cached ISO without contacting the network and rejects later corruption' {
        $file = Join-Path $script:WimRoot 'imports\ISO\test.iso'
        New-Item -Path (Split-Path $file) -ItemType Directory -Force | Out-Null
        'iso' | Set-Content $file
        $script:media = [pscustomobject]@{ Version = '24H2'; FileName = 'test.iso'; Uri = 'https://example.invalid/test.iso'; Length = (Get-Item $file).Length; Sha256 = $null }
        @{ Uri = $script:media.Uri; Sha256 = (Get-FileHash $file).Hash } | ConvertTo-Json | Set-Content ($file + '.json')
        Mock Get-LpFodMedia { $script:media }
        Mock Invoke-WebRequest { throw 'Must not contact the network' }
        Save-LpFodIso '25H2' | Should -Be $file
        'bad' | Set-Content $file
        { Save-LpFodIso '25H2' } | Should -Throw '*validation failed*'
        Should -Invoke Invoke-WebRequest -Times 0
    }

    It 'keeps selected LPs pending until Import and releases only owned mounts; attached=<Attached>, fails=<ImportFails>' -ForEach @(
        @{ Attached = $false; ImportFails = $false; Dismounts = 1 }
        @{ Attached = $true; ImportFails = $false; Dismounts = 0 }
        @{ Attached = $false; ImportFails = $true; Dismounts = 1 }
        @{ Attached = $true; ImportFails = $true; Dismounts = 0 }
    ) {
        $script:WPFImportOtherCBType.SelectedItem = 'Language Pack'
        Mock Save-LpFodIso { 'test.iso' }
        Mock Get-DiskImage { [pscustomobject]@{ Attached = $Attached; DevicePath = '\\.\CDROM9' } }
        Mock Mount-DiskImage {}
        Mock Get-LpFodSource { $script:source }
        Mock Out-GridView { $InputObject }
        Mock Dismount-DiskImage {}
        Mock Update-LpFodMediaControls {}
        Mock import-LanguagePacks { if ($ImportFails) { throw 'Import failed' } }
        $script:order = [collections.generic.list[string]]::new()
        Mock Update-Log { $script:order.Add($Data) }
        Invoke-LpFodMediaAction -Action 'DownloadUse'
        $script:WPFImportOtherLBList.Items.Count | Should -Be 1
        $script:WPFImportOtherLBList.Items[0] | Should -Be 'Microsoft-Windows-Client-Language-Pack_x64_fr-fr.cab'
        $script:WPFImportOtherTBPath.Text | Should -Be ($script:source + '\')
        $script:LpFodImportIso.Path | Should -Be 'test.iso'
        Should -Invoke import-LanguagePacks -Times 0
        Should -Invoke Dismount-DiskImage -Times 0
        if ($ImportFails) { { Invoke-ImportOtherContent } | Should -Throw '*Import failed*' }
        else { Invoke-ImportOtherContent }
        Should -Invoke import-LanguagePacks -Times 1 -Exactly -ParameterFilter {
            $Winver -eq '25H2' -and $LPSourceFolder -eq ($script:source + '\')
        }
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Data -like 'Starting importation of the Language Pack files*' }
        $expected = if ($Attached) { @('ISO was already mounted') } else { 'Mounting ISO test.iso', 'ISO Mounted', 'Dismounting ISO' }
        if (-not $ImportFails) { $expected = @($expected) + 'Importation complete' }
        $expected = @('Attempting to download the Language Pack ISO') + $expected
        $steps = $script:order | Where-Object { $_ -notlike 'Starting importation*' }
        $steps -join '|' | Should -Be ($expected -join '|')
        Should -Invoke Dismount-DiskImage -Times $Dismounts -Exactly
        $script:LpFodImportIso | Should -BeNullOrEmpty
        $script:WPFImportOtherTBPath.Text | Should -BeNullOrEmpty
        $script:WPFImportOtherLBList.Items.Count | Should -Be 0
    }

    It 'releases its ISO when LP selection is canceled rather than retaining an empty pending import' {
        Mock Save-LpFodIso { 'test.iso' }
        Mock Get-DiskImage { [pscustomobject]@{ Attached = $false; DevicePath = '\\.\CDROM9' } }
        Mock Mount-DiskImage {}
        Mock Get-LpFodSource { $script:source }
        Mock Select-ImportOtherItems {}
        Mock Dismount-DiskImage {}
        Mock Update-LpFodMediaControls {}
        Invoke-LpFodMediaAction -Action 'DownloadUse'
        Should -Invoke Dismount-DiskImage -Times 1 -Exactly
        $script:LpFodImportIso | Should -BeNullOrEmpty
        $script:WPFImportOtherTBPath.Text | Should -BeNullOrEmpty
    }

    It 'clears stale selections but retains ownership when releasing a pending source fails' {
        $script:LpFodImportIso = [pscustomobject]@{ Path = 'test.iso'; Owned = $true }
        $script:WPFImportOtherLBList.Items.Add('selected.cab') | Out-Null
        Mock Dismount-DiskImage { throw 'Dismount failed' }
        { Clear-LpFodImportSource } | Should -Throw '*Dismount failed*'
        $script:LpFodImportIso.Path | Should -Be 'test.iso'
        $script:WPFImportOtherTBPath.Text | Should -BeNullOrEmpty
        $script:WPFImportOtherLBList.Items.Count | Should -Be 0
    }

    It 'releases pending owned media when closing, and cancels closing if dismount fails' {
        $closing = $script:ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
            $node.Expression.Extent.Text -eq '$Form' -and $node.Member.Value -eq 'add_Closing'
        }, $true).Arguments[0].ScriptBlock.GetScriptBlock()
        $script:LpFodImportIso = [pscustomobject]@{ Path = 'test.iso'; Owned = $true }
        Mock Dismount-DiskImage { throw 'Dismount failed' }
        $eventArgs = [pscustomobject]@{ Cancel = $false }
        & $closing $null $eventArgs
        $eventArgs.Cancel | Should -BeTrue
        $script:LpFodImportIso.Path | Should -Be 'test.iso'
        Mock Dismount-DiskImage {}
        $eventArgs.Cancel = $false
        & $closing $null $eventArgs
        $eventArgs.Cancel | Should -BeFalse
        $script:LpFodImportIso | Should -BeNullOrEmpty
    }

    It 'resumes a suspended download and promotes only a completed, validated ISO' {
        $script:media = [pscustomobject]@{ Version = '24H2'; FileName = 'test.iso'; Uri = 'https://example.invalid/test.iso'; Length = 4L; Sha256 = $null }
        $script:partial = Join-Path $script:WimRoot 'imports\ISO\test.iso.partial'
        $script:job = [pscustomobject]@{
            DisplayName = 'WIM Witch LPFoD 24H2'; JobState = 'Suspended'; JobId = [guid]::NewGuid()
            BytesTransferred = 0L; FileList = @([pscustomobject]@{ LocalName = $script:partial; RemoteName = $script:media.Uri })
        }
        Mock Get-LpFodMedia { $script:media }
        Mock Invoke-WebRequest { @{ Headers = @{ 'Content-Length' = '4' } } }
        Mock Get-BitsTransfer { $script:job }
        Mock Resume-BitsTransfer { $script:job.JobState = 'Transferred' } -RemoveParameterType BitsJob
        Mock Complete-BitsTransfer { [IO.File]::WriteAllBytes($script:partial, [byte[]](1,2,3,4)) } -RemoveParameterType BitsJob
        Mock Start-BitsTransfer { throw 'Should resume, not restart' }
        $result = Save-LpFodIso '25H2'
        Test-Path $result | Should -BeTrue
        Test-Path ($result + '.json') | Should -BeTrue
        Test-Path $script:partial | Should -BeFalse
        Should -Invoke Resume-BitsTransfer -Times 1 -Exactly
        Should -Invoke Start-BitsTransfer -Times 0
    }

    It 'does not promote a truncated completed download' {
        $script:media = [pscustomobject]@{ Version = '24H2'; FileName = 'test.iso'; Uri = 'https://example.invalid/test.iso'; Length = 10L; Sha256 = $null }
        Mock Get-LpFodMedia { $script:media }
        Mock Invoke-WebRequest { @{ Headers = @{ 'Content-Length' = '10' } } }
        Mock Get-BitsTransfer {}
        Mock Start-BitsTransfer { [pscustomobject]@{ JobState = 'Transferred' } }
        Mock Complete-BitsTransfer { [IO.File]::WriteAllBytes((Join-Path $script:WimRoot 'imports\ISO\test.iso.partial'), [byte[]](1,2)) } -RemoveParameterType BitsJob
        { Save-LpFodIso '24H2' } | Should -Throw '*incomplete*'
        Test-Path (Join-Path $script:WimRoot 'imports\ISO\test.iso') | Should -BeFalse
    }

    It 'checks free space before starting a download' {
        Mock Invoke-WebRequest { @{ Headers = @{ 'Content-Length' = '6251841536' } } }
        Mock Assert-LpFodFreeSpace { throw 'Insufficient free space' }
        Mock Start-BitsTransfer {}
        { Save-LpFodIso '24H2' } | Should -Throw '*Insufficient free space*'
        Should -Invoke Start-BitsTransfer -Times 0
    }

    It 'uses HTTP for the BITS network-logon error and validates the file before publishing' {
        $script:media = [pscustomobject]@{ Version = '24H2'; FileName = 'test.iso'; Uri = 'https://example.invalid/test.iso'; Length = 4L; Sha256 = $null }
        Mock Get-LpFodMedia { $script:media }
        Mock Invoke-WebRequest { @{ Headers = @{ 'Content-Length' = '4' } } }
        Mock Get-BitsTransfer {}
        Mock Start-BitsTransfer { throw [Runtime.InteropServices.COMException]::new('Network logon unavailable', -2147023651) }
        Mock Save-LpFodHttpFile { [IO.File]::WriteAllBytes($Destination, [byte[]](1,2,3,4)) }
        $result = Save-LpFodIso '25H2'
        Test-Path $result | Should -BeTrue
        Test-Path ($result + '.json') | Should -BeTrue
        Should -Invoke Save-LpFodHttpFile -Times 1 -Exactly -ParameterFilter {
            $Destination -eq (Join-Path $script:WimRoot 'imports\ISO\test.iso.http.partial')
        }
        Should -Invoke Update-Log -ParameterFilter { $Class -eq 'Warning' -and $Data -like '*0x800704DD*' }
    }

    It 'does not hide unrelated BITS failures with an HTTP fallback' {
        Mock Invoke-WebRequest { @{ Headers = @{ 'Content-Length' = '6251841536' } } }
        Mock Get-BitsTransfer { throw 'Access denied' }
        Mock Save-LpFodHttpFile {}
        { Save-LpFodIso '24H2' } | Should -Throw '*Access denied*'
        Should -Invoke Save-LpFodHttpFile -Times 0
    }

    It 'gates actual WPF download controls by mapping and excludes the 26H1 update checkbox' {
        Add-Type -AssemblyName PresentationFramework
        $token = $tokens | Where-Object { $_.Kind -eq 'HereStringExpandable' -and $_.Text -like '*<Window x:Class="WIM_Witch_Tabbed.MainWindow"*' } | Select-Object -First 1
        $xmlText = $token.Text.Substring(2, $token.Text.Length - 4).Trim()
        [xml]$xml = $xmlText -replace 'mc:Ignorable="d"', '' -replace 'x:N', 'N' -replace '^<Win.*', '<Window'
        $reader = New-Object System.Xml.XmlNodeReader $xml
        $window = [Windows.Markup.XamlReader]::Load($reader)
        try {
            $window.FindName('ImportOtherBDownload') | Should -BeNullOrEmpty
            $window.FindName('UpdatesW11_26h1') | Should -BeNullOrEmpty
            $window.FindName('UpdatesW11_26h2') | Should -Not -BeNullOrEmpty
            foreach ($name in 'ImportOtherCBType', 'ImportOtherCBWinOS', 'ImportOtherCBWinVer',
                'ImportOtherBDownloadUse', 'ImportOtherBLocalISO', 'ImportOtherMediaStatus') {
                Set-Variable -Name "WPF$name" -Scope Script -Value $window.FindName($name)
            }
            $WPFImportOtherCBType.Items.Add('Feature On Demand') | Out-Null
            $WPFImportOtherCBType.Items.Add('Local Experience Pack') | Out-Null
            $WPFImportOtherCBWinOS.Items.Add('Windows 11') | Out-Null
            $WPFImportOtherCBWinVer.Items.Add('21H2') | Out-Null
            $WPFImportOtherCBWinVer.Items.Add('26H2') | Out-Null
            $WPFImportOtherMediaStatus.Text | Should -BeNullOrEmpty
            $WPFImportOtherCBType.SelectedIndex = 0
            Update-LpFodMediaControls
            $WPFImportOtherMediaStatus.Text | Should -BeNullOrEmpty
            $WPFImportOtherCBWinOS.SelectedIndex = 0
            Update-LpFodMediaControls
            $WPFImportOtherMediaStatus.Text | Should -BeNullOrEmpty
            $WPFImportOtherCBWinVer.SelectedIndex = 0
            Update-LpFodMediaControls
            $WPFImportOtherMediaStatus.Text | Should -Not -BeNullOrEmpty
            $WPFImportOtherBDownloadUse.IsEnabled | Should -BeFalse
            $WPFImportOtherBLocalISO.IsEnabled | Should -BeTrue
            $WPFImportOtherCBWinVer.SelectedIndex = 1
            Update-LpFodMediaControls
            $WPFImportOtherBDownloadUse.IsEnabled | Should -BeTrue
            $WPFImportOtherMediaStatus.Text | Should -Be 'Feature On Demand files not imported yet.'
            $WPFImportOtherCBType.SelectedIndex = 1
            Update-LpFodMediaControls
            $WPFImportOtherBDownloadUse.IsEnabled | Should -BeFalse
            $WPFImportOtherBLocalISO.IsEnabled | Should -BeFalse
            $window.FindName('CustomCBInboxApps') | Should -Not -BeNullOrEmpty
            $WPFImportOtherCBType.Items.Add('Inbox Apps') | Out-Null
            $WPFImportOtherCBType.SelectedIndex = 2
            Update-LpFodMediaControls
            $WPFImportOtherBDownloadUse.IsEnabled | Should -BeTrue
            $WPFImportOtherMediaStatus.Text | Should -Be 'Inbox Apps files not imported yet.'
            $WPFImportOtherCBType.Items.Add('Language Pack') | Out-Null
            $WPFImportOtherCBType.SelectedIndex = 3
            Update-LpFodMediaControls
            $WPFImportOtherBDownloadUse.IsEnabled | Should -BeTrue
            $WPFImportOtherMediaStatus.Text | Should -BeNullOrEmpty
        }
        finally {
            $window.Close()
            $reader.Close()
        }
    }
}
