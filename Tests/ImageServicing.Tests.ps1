BeforeAll {
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot '..\WIMWitch.ps1'), [ref]$tokens, [ref]$errors)
    if ($errors) { throw ($errors | Out-String) }
    foreach ($name in 'invoke-imageservicing', 'check-name', 'import-iso', 'MakeItSo', 'Format-BuildTime') {
        $definition = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true)
        if (-not $definition) { throw "Missing function: $name" }
        . ([scriptblock]::Create($definition.Extent.Text.Replace('$PSScriptRoot', '$script:WimRoot')))
    }
    function Update-Log { param($Data, $Class) }
    function invoke-19041select {}
    function invoke-removeISOmount { param($inputObject) }
    function Apply-Updates { param($class) }
    function inject-dotnet {}
}

Describe 'Image servicing order' {
    BeforeEach {
        $script:order = [collections.generic.list[string]]::new()
        $script:exitCode = 0
        $script:demomode = $false
        $script:WPFMISMountTextBox = [pscustomobject]@{ Text = 'C:\TestMount' }
        $script:WPFUpdatesEnableCheckBox = [pscustomobject]@{ IsChecked = $true }
        $script:WPFUpdatesOptionalEnableCheckBox = [pscustomobject]@{ IsChecked = $true }
        $script:WPFMISDotNetCheckBox = [pscustomobject]@{ IsChecked = $true }
        Mock Update-Log {}
        Mock Apply-Updates { $script:order.Add($class) }
        Mock inject-dotnet { $script:order.Add('NetFx3') }
        Mock Start-Process { $script:order.Add('Cleanup'); [pscustomobject]@{ ExitCode = $script:exitCode } }
    }

    It 'cleans up after Windows updates and before .Net 3.5 and its updates' {
        invoke-imageservicing
        $script:order -join ',' | Should -Be 'SSU,LCU,AdobeSU,Optional,Cleanup,NetFx3,DotNet,DotNetCU'
    }

    It 'still injects .Net 3.5 when updates are not enabled' {
        $script:WPFUpdatesEnableCheckBox.IsChecked = $false
        invoke-imageservicing
        $script:order -join ',' | Should -Be 'NetFx3'
    }

    It 'warns and continues when the image already has pending operations' {
        $script:exitCode = -2146498554
        invoke-imageservicing
        $script:order[-1] | Should -Be 'DotNetCU'
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Warning' -and $Data -like '*0x800F0806*' }
    }

    It 'stops on any other cleanup failure' {
        $script:exitCode = 87
        { invoke-imageservicing } | Should -Throw '*exit code 87*'
        $script:order | Should -Not -Contain 'NetFx3'
    }
}

Describe 'Build time' {
    It 'shows <Seconds> seconds as <Expected>' -ForEach @(
        @{ Seconds = 2781.9; Expected = '0 hours, 46 minutes, 21 seconds' }
        @{ Seconds = 6000; Expected = '1 hours, 40 minutes, 0 seconds' }
        @{ Seconds = 90061; Expected = '25 hours, 1 minutes, 1 seconds' }
    ) {
        Format-BuildTime ([timespan]::FromSeconds($Seconds)) | Should -Be $Expected
    }
}

Describe 'Make It So from start to finish' {
    BeforeAll {
        function check-mountpath { param($path, $clean) }
        function remove-indexes {}
        function get-winvernum { '26H2' }
        function get-windowstype { 'Windows 11' }
        function apply-LanguagePacks {}
        function apply-FODs {}
        function apply-defaultlanguage {}
        function apply-InboxApps { param($AppsToRemove) }
        function check-inboxappsexist { $true }
        function invoke-imagecheck {}
        function pause-makeitso {}
    }
    BeforeEach {
        $script:WimRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($folder in 'Staging', 'logging', 'Mount\Windows', 'Completed') { New-Item (Join-Path $script:WimRoot $folder) -ItemType Directory -Force | Out-Null }
        'wim' | Set-Content (Join-Path $script:WimRoot 'source.wim')
        $script:auto = $false
        $script:SkipFreeSpaceCheck = $true
        $script:WPFMISMountTextBox = [pscustomobject]@{ Text = Join-Path $script:WimRoot 'Mount' }
        $script:WPFMISWimFolderTextBox = [pscustomobject]@{ Text = Join-Path $script:WimRoot 'Completed' }
        $script:WPFMISWimNameTextBox = [pscustomobject]@{ Text = 'done.wim' }
        $script:WPFSourceWIMSelectWIMTextBox = [pscustomobject]@{ Text = Join-Path $script:WimRoot 'source.wim' }
        $script:WPFCMCBImageType = [pscustomobject]@{ SelectedItem = 'Disabled' }
        $script:WPFMISDotNetCheckBox = [pscustomobject]@{ IsChecked = $false }
        $script:WPFUpdatesEnableCheckBox = [pscustomobject]@{ IsChecked = $false }
        Mock Update-Log { Add-Content (Join-Path $script:WimRoot 'logging\WIMWitch.log') $Data }
        Mock invoke-imageservicing {}
        Mock Mount-WindowsImage {}
        Mock Dismount-WindowsImage {}
        Mock Export-WindowsImage {}
        Mock Get-WindowsImage { [pscustomobject]@{ Version = '10.0.26300.1' } }
        foreach ($box in 'WPFCustomCBLangPacks', 'WPFCustomCBFOD', 'WPFCustomCBInboxApps') { Set-Variable -Name $box -Scope Script -Value ([pscustomobject]@{ IsChecked = $false }) }
    }

    It 'sets the default language after the language packs and FoDs, only when language packs are added; packs=<Packs>, FoDs=<Fods>' -ForEach @(
        @{ Packs = $true; Fods = $true; Expected = 'LP,FOD,Default,Apps' }
        @{ Packs = $true; Fods = $false; Expected = 'LP,Default,Apps' }
        @{ Packs = $false; Fods = $true; Expected = 'FOD,Apps' }
    ) {
        $script:order = [collections.generic.list[string]]::new()
        $script:WPFCustomCBLangPacks.IsChecked = $Packs
        $script:WPFCustomCBFOD.IsChecked = $Fods
        $script:WPFCustomCBInboxApps.IsChecked = $true
        Mock apply-LanguagePacks { $script:order.Add('LP') }
        Mock apply-FODs { $script:order.Add('FOD') }
        Mock apply-defaultlanguage { $script:order.Add('Default') }
        Mock apply-InboxApps { $script:order.Add('Apps') }
        MakeItSo
        $script:order -join ',' | Should -Be $Expected
    }

    It 'checks the image after the pause and before saving it; ticked=<Ticked>, pause=<Pause>' -ForEach @(
        @{ Ticked = $true; Pause = 'Yes'; Expected = 'Pause,Check,Save' }
        @{ Ticked = $false; Pause = 'Yes'; Expected = 'Pause,Save' }
        @{ Ticked = $true; Pause = 'No'; Expected = 'Pause,Discard' }
    ) {
        $script:order = [collections.generic.list[string]]::new()
        $script:answer = $Pause
        $script:WPFMISCBPauseDismount = [pscustomobject]@{ IsChecked = $true }
        $script:WPFMISCBVerifyImage = [pscustomobject]@{ IsChecked = $Ticked }
        Mock pause-makeitso { $script:order.Add('Pause'); $script:answer }
        Mock invoke-imagecheck { $script:order.Add('Check'); Update-Log -Data 'image check result' }
        Mock Dismount-WindowsImage { $script:order.Add($(if ($Save) { 'Save' } else { 'Discard' })) }
        try { MakeItSo } finally { $script:WPFMISCBPauseDismount = $null; $script:WPFMISCBVerifyImage = $null }
        $script:order -join ',' | Should -Be $Expected
        if ($Expected -like '*Check*') { Get-Content (Join-Path $script:WimRoot 'Mount\Windows\WIMWitch.log') | Should -Contain 'image check result' }
    }

    It 'warns before the long save, and logs how long it took once it is done' {
        Mock Dismount-WindowsImage { Add-Content (Join-Path $script:WimRoot 'logging\WIMWitch.log') '<save>' }
        MakeItSo
        $saved = @(Get-Content (Join-Path $script:WimRoot 'Completed\done.wim.log'))
        $save = $saved.IndexOf('<save>')
        $saved[$save - 2] | Should -Be 'Dismounting WIM file, committing changes'
        $saved[$save - 1] | Should -BeLike '*can take over an hour*'
        $saved[$save + 1] | Should -Be 'WIM dismounted'
        $saved[$save + 2] | Should -Match '^Dismount time: 0 hours, 0 minutes, \d+ seconds$'
    }

    It 'does not log a dismount time when the save fails' {
        Mock Dismount-WindowsImage { throw 'save failed' }
        MakeItSo
        Get-Content (Join-Path $script:WimRoot 'logging\WIMWitch.log') | Where-Object { $_ -like 'Dismount time*' } | Should -BeNullOrEmpty
    }

    It 'includes the total build time in the log saved with the finished WIM' {
        MakeItSo
        $saved = Get-Content (Join-Path $script:WimRoot 'Completed\done.wim.log')
        $saved -match '^Total build time: 0 hours, 0 minutes, \d+ seconds$' | Should -HaveCount 1
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Data -eq "Job's done." }
    }
}

Describe 'Messages written to the log' {
    BeforeEach { Mock Update-Log {} }

    It 'logs the target WIM that will be overwritten' {
        $script:WPFMISWimFolderTextBox = [pscustomobject]@{ Text = "$TestDrive" }
        $script:WPFMISWimNameTextBox = [pscustomobject]@{ Text = 'existing.wim' }
        'wim' | Set-Content (Join-Path $TestDrive 'existing.wim')
        check-name -conflict overwrite | Should -BeNullOrEmpty
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Warning' -and $Data -eq "$TestDrive\existing.wim already exists and will be overwritten" }
    }

    It 'logs the outcome of the Windows 10 version prompt; choice=<Choice>' -ForEach @(
        @{ Choice = '20H2'; Message = 'Windows 10 version 2009 selected'; Completed = 1 }
        @{ Choice = $null; Message = 'Windows 10 version selection was canceled. Stopping the import...'; Completed = 0 }
    ) {
        $iso = Join-Path $TestDrive 'iso'
        New-Item -Path (Join-Path $iso 'sources') -ItemType Directory -Force | Out-Null
        'wim' | Set-Content (Join-Path $iso 'sources\install.wim')
        $script:isoRoot = $iso
        $script:choice = $Choice
        $script:WPFImportNewNameTextBox = [pscustomobject]@{ Text = '' }
        $script:WPFImportISOTextBox = [pscustomobject]@{ Text = 'test.iso' }
        foreach ($box in 'WPFImportWIMCheckBox', 'WPFImportDotNetCheckBox', 'WPFImportISOCheckBox') {
            Set-Variable -Name $box -Scope Script -Value ([pscustomobject]@{ IsChecked = $false })
        }
        Mock Mount-DiskImage { [pscustomobject]@{ DevicePath = $script:isoRoot } }
        Mock Get-WindowsImage { [pscustomobject]@{ Version = '10.0.19041.1'; ImageName = 'Windows 10 Pro' } }
        Mock invoke-19041select { $global:Win10VerDet = $script:choice }
        import-iso
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Data -eq $Message }
        Should -Invoke Update-Log -Times $Completed -Exactly -ParameterFilter { $Data -eq 'Importing complete' }
    }
}

Describe 'Importing .Net binaries from an ISO' {
    It 'dismounts the ISO once whether or not the import works; failure=<Failure>' -ForEach @(
        @{ Failure = 'none'; Message = 'Importing complete'; Completed = 1 }
        @{ Failure = 'folder'; Message = "Couldn't create new folder in DotNet imports folder"; Completed = 0 }
        @{ Failure = 'copy'; Message = "Couldn't copy the .Net binaries"; Completed = 0 }
    ) {
        $script:WimRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:isoRoot = Join-Path $script:WimRoot 'iso'
        New-Item -Path (Join-Path $script:isoRoot 'sources\sxs') -ItemType Directory -Force | Out-Null
        'wim' | Set-Content (Join-Path $script:isoRoot 'sources\install.wim')
        'cab' | Set-Content (Join-Path $script:isoRoot 'sources\sxs\microsoft-windows-netfx3.cab')
        $script:WPFImportNewNameTextBox = [pscustomobject]@{ Text = '' }
        $script:WPFImportISOTextBox = [pscustomobject]@{ Text = 'test.iso' }
        $script:WPFImportWIMCheckBox = [pscustomobject]@{ IsChecked = $false }
        $script:WPFImportDotNetCheckBox = [pscustomobject]@{ IsChecked = $true }
        $script:WPFImportISOCheckBox = [pscustomobject]@{ IsChecked = $false }
        Mock Update-Log {}
        Mock invoke-removeISOmount {}
        Mock Mount-DiskImage { [pscustomobject]@{ DevicePath = $script:isoRoot } }
        Mock Get-WindowsImage { [pscustomobject]@{ Version = '10.0.26300.1'; ImageName = 'Windows 11 Enterprise' } }
        if ($Failure -eq 'folder') { Mock New-Item { throw 'access denied' } }
        if ($Failure -eq 'copy') { Mock Copy-Item { throw 'disk full' } }
        import-iso
        Should -Invoke invoke-removeISOmount -Times 1 -Exactly -ParameterFilter { $inputObject.DevicePath -eq $script:isoRoot }
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Data -eq $Message }
        Should -Invoke Update-Log -Times $Completed -Exactly -ParameterFilter { $Data -eq 'Importing complete' }
        Test-Path (Join-Path $script:WimRoot 'Imports\DotNet\Windows 11\26H2\microsoft-windows-netfx3.cab') | Should -Be ($Failure -eq 'none')
    }
}
