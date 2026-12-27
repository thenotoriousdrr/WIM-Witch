BeforeAll {
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot '..\WIMWitch.ps1'), [ref]$tokens, [ref]$errors)
    if ($errors) { throw ($errors | Out-String) }
    foreach ($name in 'Get-InboxAppsMedia', 'Get-InboxAppsSource', 'Read-InboxAppManifest', 'Get-InboxAppPackage', 'Resolve-InboxAppDependency',
        'Import-InboxAppsContent', 'Publish-LpFodRepository', 'Write-ImportStep', 'Get-LpFodMedia', 'Get-ExistingImport', 'check-inboxappsexist', 'MakeItSo', 'Test-ConfigInboxApps', 'Show-MissingInboxApps', 'Show-CustomizationWarning', 'run-configfile', 'Assert-LpFodFreeSpace', 'apply-InboxApps') {
        $definition = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true)
        if (-not $definition) { throw "Missing function: $name" }
        . ([scriptblock]::Create($definition.Extent.Text.Replace('$PSScriptRoot', '$script:WimRoot')))
    }
    function Update-Log { param($Data, $Class) }
    function get-windowstype { 'Windows 11' }
    function get-winvernum { '26H2' }
    function check-mountpath { param($path, $clean) }
    function load-config { param($filename) }
    function invoke-checkboxcleanup {}
    Import-Module Dism -ErrorAction Stop
    Add-Type -AssemblyName System.IO.Compression

    function New-Zip($EntryName, [byte[]]$Content) {
        $memory = [IO.MemoryStream]::new()
        $zip = [IO.Compression.ZipArchive]::new($memory, [IO.Compression.ZipArchiveMode]::Create, $true)
        $stream = $zip.CreateEntry($EntryName).Open()
        $stream.Write($Content, 0, $Content.Length)
        $stream.Dispose()
        $zip.Dispose()
        , $memory.ToArray()
    }
    function New-AppBytes($Name, $Version, $Architecture, $DependsOn) {
        $dependency = if ($DependsOn) { "<Dependencies><PackageDependency Name=`"$DependsOn`" MinVersion=`"14.0.0.0`" /></Dependencies>" }
        $framework = if ($Name -eq 'Microsoft.VCLibs') { '<Properties><Framework>true</Framework></Properties>' }
        $xml = "<Package xmlns=`"urn:test`"><Identity Name=`"$Name`" Version=`"$Version`" ProcessorArchitecture=`"$Architecture`" />$framework$dependency</Package>"
        , (New-Zip 'AppxManifest.xml' ([Text.Encoding]::UTF8.GetBytes($xml)))
    }
    function Add-App($File, $Name, $Version, $Architecture = 'x64', $DependsOn, [switch]$License) {
        [IO.File]::WriteAllBytes((Join-Path $script:media $File), (New-AppBytes $Name $Version $Architecture $DependsOn))
        if ($License) { 'license' | Set-Content ([IO.Path]::ChangeExtension((Join-Path $script:media $File), '.xml')) }
    }
    # Nested packages are stored uncompressed and located by offset, as in real bundles.
    function Add-Bundle($File, $Name, $Version, $Inner) {
        $entries = ''
        $payload = [IO.MemoryStream]::new()
        foreach ($item in $Inner) {
            $bytes = New-AppBytes $Name $Version $item.Architecture $item.DependsOn
            $stub = if ($item.Stub) { ' b4:IsStub="true"' }
            $entries += "<Package Type=`"application`" Architecture=`"$($item.Architecture)`" Offset=`"$($payload.Length)`" Size=`"$($bytes.Length)`"$stub />"
            $payload.Write($bytes, 0, $bytes.Length)
        }
        $xml = "<Bundle xmlns=`"urn:test`" xmlns:b4=`"urn:b4`"><Identity Name=`"$Name`" Version=`"$Version`" /><Packages>$entries</Packages></Bundle>"
        $archive = New-Zip 'AppxMetadata/AppxBundleManifest.xml' ([Text.Encoding]::UTF8.GetBytes($xml))
        # Shift the zip's directory and local-header offsets past the payload written in front of it.
        $directory = [BitConverter]::ToUInt32($archive, $archive.Length - 6)
        [BitConverter]::GetBytes([uint32]($directory + $payload.Length)).CopyTo($archive, $archive.Length - 6)
        [BitConverter]::GetBytes([uint32]$payload.Length).CopyTo($archive, $directory + 42)
        $payload.Write($archive, 0, $archive.Length)
        [IO.File]::WriteAllBytes((Join-Path $script:media $File), $payload.ToArray())
        'license' | Set-Content ([IO.Path]::ChangeExtension((Join-Path $script:media $File), '.xml'))
    }
    function New-Installed($PackageName, $Regions) { [pscustomobject]@{ PackageName = $PackageName; Regions = $Regions } }
}

Describe 'Windows 11 Inbox Apps' {
    BeforeEach {
        $script:WimRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:media = Join-Path $script:WimRoot 'iso\packages'
        New-Item -Path $script:media -ItemType Directory -Force | Out-Null
        $script:WPFMISMountTextBox = [pscustomobject]@{ Text = 'TestMount' }
        $script:demomode = $false
        Add-App 'Microsoft.SecHealthUI_8wekyb3d8bbwe.x64.appx' 'Microsoft.SecHealthUI' '1000.26100.9457.0' -License
        Add-App 'Microsoft.VCLibs.x64.14.00.appx' 'Microsoft.VCLibs' '14.0.5.0'
        Add-App 'Microsoft.VCLibs.arm64.14.00.appx' 'Microsoft.VCLibs' '14.0.5.0' 'arm64'
        Add-Bundle 'Contoso.App_8wekyb3d8bbwe.msixbundle' 'Contoso.App' '2.0.0.0' @(
            @{ Architecture = 'arm64'; DependsOn = 'Arm.Only' }
            @{ Architecture = 'x64'; DependsOn = 'Stub.Only'; Stub = $true }
            @{ Architecture = 'x64'; DependsOn = 'Microsoft.VCLibs' }
        )
        $script:repository = Join-Path $script:WimRoot 'imports\InboxApps\Windows 11\24H2'
        Mock Update-Log {}
        Mock Add-AppxProvisionedPackage {}
    }

    It 'imports from the ISO root into the shared release folder without ARM files' {
        Import-InboxAppsContent -Winver '26H2' -Source (Split-Path $script:media)
        (Get-ChildItem $script:repository).Name | Should -Contain 'Contoso.App_8wekyb3d8bbwe.msixbundle'
        (Get-ChildItem $script:repository).Name | Should -Contain 'Contoso.App_8wekyb3d8bbwe.xml'
        (Get-ChildItem $script:repository).Name | Should -Not -Contain 'Microsoft.VCLibs.arm64.14.00.appx'
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Data -eq "Copying files to $($script:repository)" }
    }

    It 'rejects media for a different Windows release before creating a repository' {
        { Import-InboxAppsContent -Winver '23H2' -Source $script:media } | Should -Throw '*does not match*'
        Test-Path (Join-Path $script:WimRoot 'imports') | Should -BeFalse
    }

    It 'reinstalls the same version using the full x64 package, its dependency, license and existing regions' {
        Import-InboxAppsContent -Winver '26H2' -Source $script:media
        Mock Get-AppxProvisionedPackage { New-Installed 'Contoso.App_2.0.0.0_neutral_~_8wekyb3d8bbwe' 'US;CA;' }
        apply-InboxApps
        Should -Invoke Add-AppxProvisionedPackage -Times 1 -Exactly -ParameterFilter {
            $PackagePath -eq (Join-Path $script:repository 'Contoso.App_8wekyb3d8bbwe.msixbundle') -and
            "$DependencyPackagePath" -eq (Join-Path $script:repository 'Microsoft.VCLibs.x64.14.00.appx') -and
            "$LicensePath" -eq (Join-Path $script:repository 'Contoso.App_8wekyb3d8bbwe.xml') -and
            $Regions -eq 'US;CA' -and -not $SkipLicense
        }
    }

    It 'leaves alone frameworks and apps chosen for removal, newer than the media, or absent from it' {
        Import-InboxAppsContent -Winver '26H2' -Source $script:media
        Mock Get-AppxProvisionedPackage {
            New-Installed 'Microsoft.VCLibs_14.0.5.0_x64__8wekyb3d8bbwe'
            New-Installed 'Contoso.App_1.0.0.0_neutral_~_8wekyb3d8bbwe'
            New-Installed 'Microsoft.SecHealthUI_1000.26100.9999.0_x64__8wekyb3d8bbwe'
            New-Installed 'Microsoft.HEVCVideoExtension_2.4.45.0_neutral_~_8wekyb3d8bbwe'
        }
        apply-InboxApps -AppsToRemove 'Other.App_1.0.0.0_x64__abc Contoso.App_1.0.0.0_neutral_~_8wekyb3d8bbwe'
        Should -Invoke Add-AppxProvisionedPackage -Times 0
        Should -Invoke Update-Log -ParameterFilter {         $Data -like '*0 reinstalled, 4 skipped, 0 failed*' }
            }

            It 'accepts a dependency already in the image only when it is new enough: <Version>' -ForEach @(
                @{ Version = '14.0.9.0'; Calls = 1 }
                @{ Version = '13.0.0.0'; Calls = 0 }
            ) {
                Remove-Item (Join-Path $script:media 'Microsoft.VCLibs.x64.14.00.appx')
                Import-InboxAppsContent -Winver '26H2' -Source $script:media
                $script:WPFMISMountTextBox.Text = Join-Path $script:WimRoot 'mount'
                New-Item (Join-Path $script:WimRoot "mount\Program Files\WindowsApps\Microsoft.VCLibs_$($Version)_x64__8wekyb3d8bbwe") -ItemType Directory -Force | Out-Null
                Mock Get-AppxProvisionedPackage { New-Installed 'Contoso.App_2.0.0.0_neutral_~_8wekyb3d8bbwe' }
                apply-InboxApps
                Should -Invoke Add-AppxProvisionedPackage -Times $Calls -Exactly
    }

    It 'prefers the version already in the image when the media has two packages with one name' {
        Add-App 'Contoso.Mail_8wekyb3d8bbwe.msix' 'Contoso.Mail' '1.0.0.0' 'neutral'
        Add-App 'Contoso.Mail_x64.msix' 'Contoso.Mail' '1.2025.0.0'
        Import-InboxAppsContent -Winver '26H2' -Source $script:media
        Mock Get-AppxProvisionedPackage { New-Installed 'Contoso.Mail_1.0.0.0_neutral__8wekyb3d8bbwe' }
        apply-InboxApps
        Should -Invoke Add-AppxProvisionedPackage -Times 1 -Exactly -ParameterFilter {
            $PackagePath -like '*Contoso.Mail_8wekyb3d8bbwe.msix' -and $SkipLicense -and $Regions -eq 'all'
        }
    }

    It 'reports a missing dependency and continues with the remaining apps' {
        Remove-Item (Join-Path $script:media 'Microsoft.VCLibs.x64.14.00.appx')
        Import-InboxAppsContent -Winver '26H2' -Source $script:media
        Mock Get-AppxProvisionedPackage {
            New-Installed 'Contoso.App_2.0.0.0_neutral_~_8wekyb3d8bbwe'
            New-Installed 'Microsoft.SecHealthUI_1000.26100.9457.0_x64__8wekyb3d8bbwe'
        }
        apply-InboxApps
        Should -Invoke Update-Log -ParameterFilter { $Class -eq 'Error' -and $Data -like 'Missing dependency Microsoft.VCLibs*' }
        Should -Invoke Add-AppxProvisionedPackage -Times 1 -Exactly -ParameterFilter { $PackagePath -like '*SecHealthUI*' }
    }

    It 'stops Make It So before copying the WIM only when selected Inbox Apps are missing; selected=<Selected>, imported=<Imported>' -ForEach @(
        @{ Selected = $true; Imported = $false; Copies = 0 }
        @{ Selected = $true; Imported = $true; Copies = 1 }
        @{ Selected = $false; Imported = $false; Copies = 1 }
    ) {
        if ($Imported) { Import-InboxAppsContent -Winver '26H2' -Source $script:media }
        New-Item (Join-Path $script:WimRoot 'Staging') -ItemType Directory -Force | Out-Null
        $script:auto = $true
        $script:SkipFreeSpaceCheck = $true
        $script:WPFMISWimNameTextBox = [pscustomobject]@{ Text = 'test.wim' }
        $script:WPFSourceWIMSelectWIMTextBox = [pscustomobject]@{ Text = 'source.wim' }
        $script:WPFCMCBImageType = [pscustomobject]@{ SelectedItem = 'Disabled' }
        $script:WPFJSONEnableCheckBox = [pscustomobject]@{ IsChecked = $false }
        $script:WPFMISDotNetCheckBox = [pscustomobject]@{ IsChecked = $false }
        $script:WPFUpdatesEnableCheckBox = [pscustomobject]@{ IsChecked = $false }
        $script:WPFCustomCBInboxApps = [pscustomobject]@{ IsChecked = $Selected }
        # Failing the copy ends the build at the first step after the pre-flight checks.
        Mock Copy-Item { throw 'Reached the copy' }
        MakeItSo
        Should -Invoke Copy-Item -Times $Copies -Exactly -ParameterFilter { $Path -eq 'source.wim' }
        Should -Invoke Update-Log -Times (1 - $Copies) -Exactly -ParameterFilter { $Class -eq 'Error' -and $Data -like '*not imported yet*' }
    }

    It 'checks a loaded config: <Case>' -ForEach @(
        @{ Case = 'setting on, apps missing'; Settings = @{ LPsEnabled = $true; InboxAppsEnabled = $true }; Imported = $false; Ticked = $true; Fails = $true }
        @{ Case = 'setting on, apps imported'; Settings = @{ LPsEnabled = $true; InboxAppsEnabled = $true }; Imported = $true; Ticked = $true; Fails = $false }
        @{ Case = 'older config with language packs, apps missing'; Settings = @{ LPsEnabled = $true }; Imported = $false; Ticked = $true; Fails = $true }
        @{ Case = 'older config with language packs, apps imported'; Settings = @{ LPsEnabled = $true }; Imported = $true; Ticked = $true; Fails = $false }
        @{ Case = 'older config without language packs'; Settings = @{ LPsEnabled = $false }; Imported = $false; Ticked = $false; Fails = $false }
        @{ Case = 'setting deliberately cleared'; Settings = @{ LPsEnabled = $true; InboxAppsEnabled = $false }; Imported = $false; Ticked = $false; Fails = $false }
    ) {
        if ($Imported) { Import-InboxAppsContent -Winver '26H2' -Source $script:media }
        Mock Show-CustomizationWarning {}
        foreach ($mode in $true, $false) {
            $script:auto = $mode
            $script:WPFCustomCBInboxApps = [pscustomobject]@{ IsChecked = [bool]$Settings.InboxAppsEnabled }
            if ($mode -and $Fails) { { Test-ConfigInboxApps -Settings $Settings } | Should -Throw '*not imported yet*' }
            else { Test-ConfigInboxApps -Settings $Settings }
            $script:WPFCustomCBInboxApps.IsChecked | Should -Be $Ticked
        }
        Should -Invoke Show-CustomizationWarning -Times ([int]$Fails) -Exactly
    }

    It 'does not build from a config file that cannot be read, and never reports it as loaded; content=<Content>' -ForEach @(
        @{ Content = $null }
        @{ Content = 'not a config' }
    ) {
        $definition = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'load-config'
        }, $true)
        . ([scriptblock]::Create($definition.Extent.Text))
        $script:FailedConfigs = $null
        $file = Join-Path $script:WimRoot 'broken.xml'
        if ($Content) { $Content | Set-Content $file }
        Mock MakeItSo {}
        $script:auto = $true
        run-configfile -filename $file
        Should -Invoke MakeItSo -Times 0
        $script:FailedConfigs | Should -Be $file
        $script:auto = $false
        { load-config -filename $file } | Should -Not -Throw
        Should -Invoke Update-Log -Times 0 -ParameterFilter { $Data -like '*loaded successfully*' }
        Should -Invoke Update-Log -Times 2 -Exactly -ParameterFilter { $Class -eq 'Error' -and $Data -like 'Could not import from*' }
    }

    It 'does not build a config that fails its check, and still builds the next one' {
        $script:FailedConfigs = $null
        Mock load-config { if ($filename -eq 'bad.xml') { throw 'Inbox Apps missing' } }
        Mock MakeItSo {}
        run-configfile -filename 'bad.xml'
        Should -Invoke MakeItSo -Times 0
        run-configfile -filename 'good.xml'
        Should -Invoke MakeItSo -Times 1 -Exactly
        $script:FailedConfigs | Should -Be 'bad.xml'
    }

    It 'reports an error instead of servicing the image when nothing has been imported' {
        Mock Get-AppxProvisionedPackage { throw 'Must not query the image' }
        apply-InboxApps
        Should -Invoke Get-AppxProvisionedPackage -Times 0
        Should -Invoke Update-Log -ParameterFilter { $Class -eq 'Error' -and $Data -like '*have not been imported*' }
    }
}
