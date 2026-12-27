BeforeAll {
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot '..\WIMWitch.ps1'), [ref]$tokens, [ref]$errors)
    if ($errors) { throw ($errors | Out-String) }
    foreach ($name in 'Get-DownloadRelease', 'Show-DownloadStatus', 'Get-DownloadCatalog', 'ConvertFrom-DownloadCatalog', 'Get-SelectedDownload', 'Update-DownloadStatus',
        'Set-ImportSource', 'Save-DownloadFile', 'Save-DownloadMedia', 'import-download', 'start-import', 'Publish-LpFodRepository', 'Assert-LpFodFreeSpace') {
        $definition = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true)
        if (-not $definition) { throw "Missing function: $name" }
        . ([scriptblock]::Create($definition.Extent.Text.Replace('$PSScriptRoot', '$script:WimRoot')))
    }
    Import-Module Dism -ErrorAction Stop
    function Update-Log { param($Data, $Class) }
    function Write-ImportStep { param($Text, $Class) }
    function Show-CustomizationWarning { param($Text, $Title) }
    function import-iso {}

    function New-CatalogEntry($Edition, $Kind, $Build = '26300.10251', $Language = 'English (United States)', $Code = 'en-us', $Architecture = 'x64') {
        "<File><FileName>$Build.261209-2346.26h2_ge_release_svc_refresh_$($Kind)_$($Architecture)FRE_$Code.esd</FileName><LanguageCode>$Code</LanguageCode><Language>$Language</Language><Edition>$Edition</Edition><Architecture>$Architecture</Architecture><Size>4</Size><Sha256>abc</Sha256><FilePath>http://test/$Kind-$Code.esd</FilePath></File>"
    }
    function Get-TestHash($Text) { [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::ASCII.GetBytes($Text))) -replace '-' }
    $script:catalog = [xml]("<MCT><Files>" + (New-CatalogEntry 'Enterprise' 'CLIENTBUSINESS_VOL') + (New-CatalogEntry 'Core' 'CLIENTCONSUMER_RET') + (New-CatalogEntry 'Professional' 'CLIENTCONSUMER_RET') +
        (New-CatalogEntry 'Enterprise' 'CLIENTBUSINESS_VOL' '26300.10251' 'French (France)' 'fr-fr') + (New-CatalogEntry 'Enterprise' 'CLIENTBUSINESS_VOL' '26300.10251' 'German' 'de-de' 'ARM64') + "</Files></MCT>")
}

Describe 'Windows 11 downloads' {
    BeforeEach {
        $script:WimRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item (Join-Path $script:WimRoot 'Staging') -ItemType Directory -Force | Out-Null
        $script:DownloadMedia = $null
        Mock Update-Log {}
        Mock Show-DownloadStatus {}
        Mock Show-CustomizationWarning {}
        Mock Assert-LpFodFreeSpace {}
        Mock Start-Sleep {}
    }

    It 'lists x64 editions, taking Pro and Education from the business file and Home from the consumer file' {
        $media = @(ConvertFrom-DownloadCatalog -Catalog $script:catalog)
        ($media | Where-Object Language -eq 'English (United States)' | ForEach-Object { "$($_.Edition):$($_.EditionId):$(([uri]$_.Uri).AbsolutePath)" }) -join ' ' |
            Should -Be 'Enterprise:Enterprise:/CLIENTBUSINESS_VOL-en-us.esd Education:Education:/CLIENTBUSINESS_VOL-en-us.esd Pro:Professional:/CLIENTBUSINESS_VOL-en-us.esd Home:Core:/CLIENTCONSUMER_RET-en-us.esd'
        ($media | Where-Object Language -eq 'French (France)').Edition | Should -Not -Contain 'Home'
        $media.Language | Should -Not -Contain 'German'
        $media[0].Build | Should -Be '26300.10251'
        $media[0].Release | Should -Be '26H2'
    }

    It 'rejects a catalog that is not from Microsoft or was changed; <Case>' -ForEach @(
        @{ Case = 'signature'; Status = 'NotSigned'; Subject = 'O=Microsoft Corporation'; Good = $true }
        @{ Case = 'signer'; Status = 'Valid'; Subject = 'O=Someone Else'; Good = $true }
        @{ Case = 'hash'; Status = 'Valid'; Subject = 'O=Microsoft Corporation'; Good = $false }
    ) {
        $script:digest = if ($Good) { [Convert]::ToBase64String([Security.Cryptography.SHA256]::Create().ComputeHash([byte[]](1, 2, 3))) } else { 'wrong' }
        $script:signature = [pscustomobject]@{ Status = $Status; SignerCertificate = [pscustomobject]@{ Subject = "CN=Test, $Subject, C=US" } }
        Mock Invoke-RestMethod { [pscustomobject]@{ FileLocations = @([pscustomobject]@{ FileName = 'products.cab'; Url = 'http://test/products.cab'; Digest = $script:digest }) } }
        Mock Invoke-WebRequest { [IO.File]::WriteAllBytes($OutFile, [byte[]](1, 2, 3)) }
        Mock Get-AuthenticodeSignature { $script:signature }
        { Get-DownloadCatalog } | Should -Throw "*list of downloads*"
    }

    Context 'Downloading the file' {
        BeforeEach {
            $script:cache = Join-Path $script:WimRoot 'imports\ISO'
            New-Item $script:cache -ItemType Directory -Force | Out-Null
            $script:item = [pscustomobject]@{ FileName = '26300.2.1_CLIENTBUSINESS_VOL_x64FRE_en-us.esd'; Uri = 'http://test/a.esd'; Sha256 = Get-TestHash 'good'; Length = 4 }
            $script:file = Join-Path $script:cache $script:item.FileName
            Mock Save-DownloadFile { [IO.File]::WriteAllText($Destination, 'good') }
        }

        It 'reuses a verified download, and replaces a damaged one' {
            [IO.File]::WriteAllText($script:file, 'good')
            Save-DownloadMedia -Media $script:item | Should -Be $script:file
            Should -Invoke Save-DownloadFile -Times 0
            [IO.File]::WriteAllText($script:file, 'bad!')
            Save-DownloadMedia -Media $script:item | Should -Be $script:file
            [IO.File]::ReadAllText($script:file) | Should -Be 'good'
        }

        It 'deletes older builds of the same file only' {
            $keep = '26300.1.1_CLIENTCONSUMER_RET_x64FRE_en-us.esd', '26300.1.1_CLIENTBUSINESS_VOL_x64FRE_fr-fr.esd', 'languages.iso'
            foreach ($name in $keep + '26300.1.1_CLIENTBUSINESS_VOL_x64FRE_en-us.esd') { 'x' | Set-Content (Join-Path $script:cache $name) }
            Save-DownloadMedia -Media $script:item | Out-Null
            (Get-ChildItem $script:cache).Name | Sort-Object | Should -Be ($keep + $script:item.FileName | Sort-Object)
        }

        It 'never keeps a file with the wrong hash' {
            Mock Save-DownloadFile { [IO.File]::WriteAllText($Destination, 'evil') }
            { Save-DownloadMedia -Media $script:item } | Should -Throw "*doesn't match*"
            Get-ChildItem $script:cache | Should -BeNullOrEmpty
        }

        It 'tries an interrupted download again, and keeps the partial file if it still fails' {
            Mock Save-DownloadFile { [IO.File]::WriteAllText($Destination, 'go'); throw 'connection lost' }
            { Save-DownloadMedia -Media $script:item } | Should -Throw '*continue from where it stopped*'
            Should -Invoke Save-DownloadFile -Times 3 -Exactly
            Test-Path "$($script:file).partial" | Should -BeTrue
        }
    }

    Context 'Importing' {
        BeforeEach {
            foreach ($box in 'WPFImportWIMCheckBox', 'WPFImportDotNetCheckBox', 'WPFImportISOCheckBox') { Set-Variable $box -Scope Script -Value ([pscustomobject]@{ IsChecked = $true }) }
            $script:WPFImportNewNameTextBox = [pscustomobject]@{ Text = 'new' }
            $script:media = [pscustomobject]@{ Language = 'English (United States)'; Edition = 'Pro'; EditionId = 'Professional'; Release = '26H2'; Build = '26300.2' }
            $script:exports = [collections.generic.list[string]]::new()
            Mock Get-SelectedDownload { $script:media }
            Mock Save-DownloadMedia { 'C:\test.esd' }
            Mock Get-WindowsImage { 1..8 | ForEach-Object { [pscustomobject]@{ ImageIndex = $_ } } }
            Mock Get-WindowsImage { [pscustomobject]@{ EditionId = @{ 6 = 'Enterprise'; 8 = 'Professional' }[[int]$Index] } } -ParameterFilter { $Index }
            Mock Export-WindowsImage { $script:exports.Add("$SourceIndex>$(Split-Path $DestinationImagePath -Leaf)$(if ($Setbootable) { ':boot' })"); 'image' | Set-Content $DestinationImagePath }
            Mock Expand-WindowsImage {
                foreach ($name in 'setup.exe', 'boot\etfsboot.com', 'sources\setup.dll', 'sources\sxs\microsoft-windows-netfx3.cab') {
                    New-Item (Join-Path $ApplyPath $name) -ItemType File -Force | Out-Null
                }
            }
        }

        It 'imports only the chosen edition, and puts everything where an ISO import does' {
            import-download
            $script:exports -join ' ' | Should -Be '8>install.wim 2>boot.wim 3>boot.wim:boot'
            foreach ($name in 'Imports\WIM\new.wim', 'Imports\DotNet\Windows 11\26H2\microsoft-windows-netfx3.cab', 'imports\iso\Windows 11\26H2\setup.exe',
                'imports\iso\Windows 11\26H2\boot\etfsboot.com', 'imports\iso\Windows 11\26H2\sources\boot.wim') {
                Join-Path $script:WimRoot $name | Should -Exist
            }
            Join-Path $script:WimRoot 'Staging\Download' | Should -Not -Exist
            Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Data -eq 'Importing complete' }
            Should -Invoke Update-Log -Times 0 -ParameterFilter { $Class -eq 'Error' }
        }

        It 'does only what is ticked; <Ticked>' -ForEach @(
            @{ Ticked = 'WPFImportWIMCheckBox'; Exports = '8>install.wim'; Expands = 0; Path = 'Imports\WIM\new.wim' }
            @{ Ticked = 'WPFImportDotNetCheckBox'; Exports = ''; Expands = 1; Path = 'Imports\DotNet\Windows 11\26H2\microsoft-windows-netfx3.cab' }
        ) {
            foreach ($name in 'WPFImportWIMCheckBox', 'WPFImportDotNetCheckBox', 'WPFImportISOCheckBox') { (Get-Variable $name -Scope Script).Value.IsChecked = $name -eq $Ticked }
            import-download
            $script:exports -join ' ' | Should -Be $Exports
            Should -Invoke Expand-WindowsImage -Times $Expands -Exactly
            @(Get-ChildItem (Join-Path $script:WimRoot 'imports') -Recurse -File).FullName | Should -Be (Join-Path $script:WimRoot $Path)
        }

        It 'stops before downloading when <Case>' -ForEach @(
            @{ Case = 'the WIM has no name'; Setup = { $script:WPFImportNewNameTextBox.Text = 'Name for the imported WIM' } }
            @{ Case = 'the WIM name is taken'; Setup = { New-Item (Join-Path $script:WimRoot 'Imports\WIM\new.wim') -Force | Out-Null } }
            @{ Case = 'the build is not supported yet'; Setup = { $script:media.Release = $null } }
            @{ Case = 'nothing is selected'; Setup = { $script:media = $null } }
        ) {
            . $Setup
            import-download
            Should -Invoke Save-DownloadMedia -Times 0
            Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Error' }
        }

        It 'logs a failure, cleans up, and leaves no partly imported WIM' {
            Mock Export-WindowsImage { 'half' | Set-Content $DestinationImagePath; throw 'disk full' }
            { import-download } | Should -Not -Throw
            Join-Path $script:WimRoot 'Imports\WIM\new.wim' | Should -Not -Exist
            Join-Path $script:WimRoot 'Staging\Download' | Should -Not -Exist
            Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Error' -and $Data -like '*disk full*' }
            Should -Invoke Update-Log -Times 0 -ParameterFilter { $Data -eq 'Importing complete' }
        }
    }

    It 'switches sources on the real tab, looks up the downloads once, and sends Import to the right place' {
        Add-Type -AssemblyName PresentationFramework
        $token = $tokens | Where-Object { $_.Kind -eq 'HereStringExpandable' -and $_.Text -like '*<Window x:Class="WIM_Witch_Tabbed.MainWindow"*' } | Select-Object -First 1
        [xml]$xml = $token.Text.Substring(2, $token.Text.Length - 4).Trim() -replace 'mc:Ignorable="d"', '' -replace 'x:N', 'N' -replace '^<Win.*', '<Window'
        $window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xml))
        try {
            foreach ($node in $xml.SelectNodes('//*[starts-with(@Name, "Import")]')) { Set-Variable -Name "WPF$($node.Name)" -Scope Script -Value $window.FindName($node.Name) }
            Mock Show-DownloadStatus { $WPFImportDownloadStatus.Text = $Text }
            Mock Get-DownloadCatalog { throw 'offline' }
            Mock import-iso {}
            Mock import-download {}
            $WPFImportRBISO.IsChecked | Should -BeTrue
            start-import
            Should -Invoke import-iso -Times 1 -Exactly

            $WPFImportRBDownload.IsChecked = $true
            $WPFImportRBISO.IsChecked | Should -BeFalse
            Set-ImportSource
            $WPFImportCBDownloadLanguage.IsEnabled | Should -BeFalse
            Should -Invoke Show-CustomizationWarning -Times 1 -Exactly -ParameterFilter { $Text -like '*offline*' }

            Mock Get-DownloadCatalog { $script:catalog }
            Set-ImportSource
            $WPFImportImportSelectButton.IsEnabled | Should -BeFalse
            $WPFImportCBDownloadLanguage.IsEnabled | Should -BeTrue
            $WPFImportCBDownloadLanguage.SelectedItem | Should -Be 'English (United States)'
            $WPFImportCBDownloadEdition.SelectedItem | Should -Be 'Enterprise'
            $WPFImportDownloadStatus.Text | Should -BeLike 'Windows 11 26H2, build 26300.10251, *'
            start-import
            Should -Invoke import-download -Times 1 -Exactly

            $WPFImportRBISO.IsChecked = $true
            Set-ImportSource
            $WPFImportImportSelectButton.IsEnabled | Should -BeTrue
            $WPFImportCBDownloadEdition.IsEnabled | Should -BeFalse
            $WPFImportDownloadStatus.Text | Should -BeNullOrEmpty
            $WPFImportRBDownload.IsChecked = $true
            Set-ImportSource
            Should -Invoke Get-DownloadCatalog -Times 2 -Exactly
            $WPFImportCBDownloadEdition.Items.Count | Should -Be 4
        }
        finally { $window.Close() }
    }
}
