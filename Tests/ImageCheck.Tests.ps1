BeforeAll {
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot '..\tools\Test-WIMWitchImage.ps1'), [ref]$tokens, [ref]$errors)
    if ($errors) { throw ($errors | Out-String) }
    foreach ($name in 'Test-WWAdministrator', 'Test-MountedImage', 'Get-ImageCheckSummary', 'Test-WIMWitchImage') {
        $definition = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true)
        . ([scriptblock]::Create($definition.Extent.Text))
    }
    Import-Module Dism -ErrorAction Stop

    # Builds a small real program, so that the version comes from its file properties.
    function New-Installer($Path, $Version) {
        New-Item (Split-Path $Path) -ItemType Directory -Force | Out-Null
        $compiler = New-Object Microsoft.CSharp.CSharpCodeProvider
        $options = New-Object System.CodeDom.Compiler.CompilerParameters
        $options.GenerateExecutable = $true
        $options.OutputAssembly = $Path
        $result = $compiler.CompileAssemblyFromSource($options, "[assembly: System.Reflection.AssemblyFileVersion(`"$Version`")] public class P { public static void Main() {} }")
        if ($result.Errors.Count) { throw ($result.Errors | Out-String) }
    }

    # Runs the check and returns the report lines above the inventory.
    function Get-CheckResult {
        Test-WIMWitchImage -WimPath $script:wim -MountRoot (Join-Path $script:root 'mount')
        $report = @(Get-Content (Get-ChildItem $script:root -Filter '*-check-*.txt').FullName)
        $report[0..([array]::IndexOf($report, '===== IN THE IMAGE =====') - 1)]
    }
}

Describe 'Checking a built WIM' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item $script:root -ItemType Directory | Out-Null
        $script:wim = Join-Path $script:root 'test.wim'
        'wim' | Set-Content $script:wim

        $script:log = @(
            'Error|An error from an earlier build in the same session'
            'Information|Copying source WIM to the staging folder'
            'Information|Applying Language Packs...'
            'Information|Applying Microsoft-Windows-Client-Language-Pack_x64_es-mx.cab'
            'Information|Injection Successful'
            'Information|Language Pack injections complete'
            'Information|Setting the default language, regional formats and keyboard to es-mx'
            'Information|Default language set to es-mx'
            'Information|Applying Features On Demand...'
            'Information|Applying Language.Basic~~~es-mx~0.0.1.0'
            'Information|Injection Successful'
            'Information|Feature on Demand injections complete'
            'Information|Reinstalling Inbox Apps...'
            'Information|Reinstalling Microsoft.Paint 11.2601.440.0'
            'Information|JSON not selected. Skipping JSON Injection'
            'Information|Drivers were not selected for injection. Skipping.'
            'Information|Default Application Association not selected. Skipping...'
            'Information|Start Menu Layout injection not selected. Skipping...'
            'Information|Registry file injection not selected. Skipping...'
            'Information|Applying 2026-12 Cumulative Update for Windows 11, version 26H2 for x64-based Systems (KB5143899) (26300.10253)'
            'Information|Windows updates applied. Starting component cleanup before .Net and OneDrive.'
            'Information|Injecting .Net 3.5 binaries from C:\wimwitch\imports\DotNet\Windows 11\26H2'
            'Information|.Net 3.5 injection complete'
            'Information|Applying 2026-12 Cumulative Update for .NET Framework 3.5 and 4.8.1 for Windows 11, version 26H2 for x64 (KB5137299)'
            'Information|Starting AppX removal'
            'Information|Removing Microsoft.BingNews_4.1.0.0_neutral_~_8wekyb3d8bbwe'
        )
        $script:packages = @(
            [pscustomobject]@{ PackageName = 'Microsoft-Windows-Client-LanguagePack-Package~31bf3856ad364e35~amd64~es-MX~10.0.26100.1'; PackageState = 'Installed' }
            [pscustomobject]@{ PackageName = 'Package_for_RollupFix~31bf3856ad364e35~amd64~~26100.10253.1.5'; PackageState = 'Installed' }
            [pscustomobject]@{ PackageName = 'Package_for_DotNetRollup_481~31bf3856ad364e35~amd64~~10.0.9347.1'; PackageState = 'InstallPending' }
        )
        $script:capabilities = @([pscustomobject]@{ Name = 'Language.Basic~~~es-MX~0.0.1.0'; State = 'Installed' })
        $script:apps = @([pscustomobject]@{ PackageName = 'Microsoft.Paint_11.2601.440.0_neutral_~_8wekyb3d8bbwe' })
        $script:netState = 'EnablePending'
        $script:intl = 'Default system UI language : es-MX', 'System locale : es-MX', 'User locale for default user : es-MX'
        $script:mounted = $null
        $script:oneDrive = @{}

        Mock Write-Host {}
        Mock Test-WWAdministrator { $true }
        Mock Get-WindowsImage { [pscustomobject]@{ ImageName = 'Windows 11 Enterprise'; Build = 26300; SPBuild = 10253 } }
        Mock Get-WindowsImage { [pscustomobject]@{ Path = $script:mounted } } -ParameterFilter { $Mounted }
        Mock Mount-WindowsImage {
            $script:mounted = $Path
            New-Item (Join-Path $Path 'Windows') -ItemType Directory | Out-Null
            $script:log | ForEach-Object { $class, $text = $_ -split '\|', 2; "12/24/2026 00:10:00 $class  -  $text" } | Set-Content (Join-Path $Path 'Windows\WIMWitch.log')
            foreach ($folder in $script:oneDrive.Keys) { New-Installer (Join-Path $Path "Windows\$folder\OneDriveSetup.exe") $script:oneDrive[$folder] }
        }
        Mock Dismount-WindowsImage { Remove-Item (Join-Path $Path 'Windows') -Recurse }
        Mock Get-WindowsPackage { $script:packages }
        Mock Get-WindowsPackage { [pscustomobject]@{ Description = 'Fix for KB5137299'; SupportInformation = '' } } -ParameterFilter { $PackageName -like 'Package_for_DotNetRollup*' }
        Mock Get-WindowsPackage { [pscustomobject]@{ Description = ''; SupportInformation = '' } } -ParameterFilter { $PackageName -like 'Package_for_RollupFix*' }
        Mock Get-WindowsCapability { $script:capabilities }
        Mock Get-WindowsOptionalFeature { [pscustomobject]@{ State = $script:netState } }
        Mock Get-AppxProvisionedPackage { $script:apps }
        Mock Repair-WindowsImage { [pscustomobject]@{ ImageHealthState = 'Healthy' } }
        Mock dism.exe { $global:LASTEXITCODE = 0; $script:intl }
    }

    It 'passes a good image, mounts it read-only, and discards the mount' {
        $result = Get-CheckResult
        $result -match '^(FAIL|WARN|NOT CHECKED)' | Should -BeNullOrEmpty
        $result -match '^ALL CHECKS PASSED' | Should -HaveCount 1
        foreach ($area in 'Language pack', 'FoD', 'Inbox App', 'App removal', '\.NET 3\.5', 'Windows build', 'Component cleanup', 'Image health') {
            $result -match "^PASS\s+$area\s" | Should -HaveCount 1
        }
        $result -match '^PASS\s+Update\s' | Should -HaveCount 2
        $result -match '^PASS\s+Default language\s' | Should -HaveCount 3
        Should -Invoke Mount-WindowsImage -Times 1 -Exactly -ParameterFilter { $ReadOnly }
        Should -Invoke Dismount-WindowsImage -Times 1 -Exactly -ParameterFilter { $Discard }
        Test-Path (Join-Path $script:root 'mount') | Should -BeFalse
    }

    It 'reports <Case>' -ForEach @(
        @{ Case = 'a missing language pack'; Expected = '^FAIL\s+Language pack\s+es-mx is missing'; Break = { $script:packages = $script:packages[1, 2] } }
        @{ Case = 'a language pack that is only staged'; Expected = '^FAIL\s+Language pack\s+es-mx .* Staged'; Break = { $script:packages[0].PackageState = 'Staged' } }
        @{ Case = 'a missing FoD'; Expected = '^FAIL\s+FoD\s'; Break = { $script:capabilities[0].State = 'NotPresent' } }
        @{ Case = 'a missing cumulative update'; Expected = '^FAIL\s+Update\s.*KB5143899.* is missing'; Break = { $script:packages = $script:packages[0, 2] } }
        @{ Case = 'an app older than the log says'; Expected = '^FAIL\s+Inbox App\s+Microsoft.Paint is version 10'; Break = { $script:apps[0].PackageName = 'Microsoft.Paint_10.0.0.0_neutral_~_8wekyb3d8bbwe' } }
        @{ Case = 'an app that was not removed'; Expected = '^FAIL\s+App removal\s+Microsoft.BingNews is still'; Break = { $script:apps += [pscustomobject]@{ PackageName = 'Microsoft.BingNews_4.1.0.0_neutral_~_8wekyb3d8bbwe' } } }
        @{ Case = '.NET 3.5 being off even though the log says complete'; Expected = '^FAIL\s+\.NET 3\.5\s'; Break = { $script:netState = 'Disabled' } }
        @{ Case = 'an error in the build log'; Expected = '^FAIL\s+Build log\s+Something broke'; Break = { $script:log += 'Error|Something broke' } }
        @{ Case = 'the wrong default language'; Expected = '^FAIL\s+Default language\s+It should be es-mx'; Break = { $script:intl = $script:intl -replace 'es-MX', 'en-US' } }
        @{ Case = 'a locale that differs from the default language'; Expected = '^WARN\s+Default language\s+The user locale is en-US'; Break = { $script:intl[2] = 'User locale for default user : en-US' } }
        @{ Case = 'a default language that failed to set'; Expected = '^FAIL\s+Default language\s+Setting it to es-mx failed'; Break = { $script:log = $script:log -replace '^Information\|Default language set to es-mx', 'Error|Failed to set the default language to es-mx. DISM exit code 87.' } }
        @{ Case = 'language settings it cannot read'; Expected = '^NOT CHECKED\s+Default language\s+The display language was not found'; Break = { $script:intl = @('unexpected') } }
    ) {
        . $Break
        $result = Get-CheckResult
        $result -match $Expected | Should -HaveCount 1
        $result -match '^ALL CHECKS PASSED' | Should -BeNullOrEmpty
    }

    It 'does not fail a build without a chosen default language; log=<Log>' -ForEach @(
        @{ Log = 'before the feature existed'; Line = $null; Expected = 'This build has no default language step' }
        @{ Log = 'left unchanged'; Line = 'Information|Default language not selected. Leaving it unchanged...'; Expected = 'It was left unchanged' }
    ) {
        $script:log = @($script:log | Where-Object { $_ -notlike '*default language*' }) + @($Line | Where-Object { $_ })
        $script:intl = $script:intl -replace 'es-MX', 'en-US'
        $result = Get-CheckResult
        $result -match "^INFO\s+Default language\s+$Expected. The image has display language en-US" | Should -HaveCount 1
        $result -match '^ALL CHECKS PASSED' | Should -HaveCount 1
    }

    It 'checks OneDrive: <Case>' -ForEach @(
        @{ Case = 'updated'; Files = @{ System32 = '26.213.1101.0009' }; Expected = 'PASS\s+OneDrive\s+Updated from 25.87.506.1. System32 has version 26.213.1101.9'
            Lines = 'Information|Updating OneDrive x64 client', 'Information|OneDrive installer version in the image: 25.87.506.1. Downloaded version: 26.213.1101.9', 'Information|OneDrive installer successfully copied.' }
        @{ Case = 'copy logged, but the old file is still there'; Files = @{ System32 = '25.087.0506.0001' }; Expected = 'FAIL\s+OneDrive\s+It should be version 26.213.1101.9'
            Lines = 'Information|Updating OneDrive x64 client', 'Information|OneDrive installer version in the image: 25.87.506.1. Downloaded version: 26.213.1101.9', 'Information|OneDrive installer successfully copied.' }
        @{ Case = 'already current, 32-bit'; Files = @{ SysWOW64 = '22.151.0717.0001' }; Expected = 'PASS\s+OneDrive\s+It was already current'
            Lines = 'Information|Updating OneDrive x86 client', 'Information|OneDrive installer version in the image: 22.151.717.1. Downloaded version: 22.151.717.1', 'Information|The OneDrive installer in the image is already the same or newer. Skipping...' }
        @{ Case = 'the old 26H2 folder bug'; Files = @{ System32 = '25.087.0506.0001' }; Expected = 'FAIL\s+OneDrive\s+Updating it failed.*System32 has version 25.87.506.1'
            Lines = 'Information|Updating OneDrive x86 client', "Error|Couldn't set the ACL on the original file" }
        @{ Case = 'copied without a version check'; Files = @{ System32 = '22.151.0717.0001' }; Expected = 'WARN\s+OneDrive\s+.*could be a downgrade'
            Lines = 'Information|Updating OneDrive x64 client', 'Information|OneDrive installer successfully copied.' }
        @{ Case = 'nothing downloaded'; Files = @{ System32 = '25.087.0506.0001' }; Expected = 'WARN\s+OneDrive\s+It was not updated'
            Lines = 'Information|Updating OneDrive x64 client', 'Warning|The OneDrive installer has not been downloaded. Leaving the one in the image unchanged.' }
        @{ Case = 'not selected'; Files = @{ System32 = '25.087.0506.0001' }; Expected = 'INFO\s+OneDrive\s+It was not updated by this build. System32 has version 25.87.506.1'
            Lines = , 'Information|OneDrive agent update skipped as it was not selected' }
    ) {
        $script:oneDrive = $Files
        $script:log += $Lines
        $result = Get-CheckResult
        $result -match '\sOneDrive\s{2,}' | Should -HaveCount 1
        $result -match "^$Expected" | Should -HaveCount 1
    }

    It 'carries on when one check cannot run, and still discards the mount' {
        Mock dism.exe { $global:LASTEXITCODE = 50 }
        Mock Get-WindowsPackage { throw 'packages unavailable' }
        $result = Get-CheckResult
        $result -match '^NOT CHECKED\s+Packages\s+packages unavailable' | Should -HaveCount 1
        $result -match '^NOT CHECKED\s+Default language\s.*exit code 50' | Should -HaveCount 1
        $result -match '^PASS\s+Image health\s' | Should -HaveCount 1
        Should -Invoke Dismount-WindowsImage -Times 1 -Exactly -ParameterFilter { $Discard }
    }

    It 'does not count the results of the built-in check in the log as build errors' {
        $script:log += 'Information|Verifying the image against the build log. This can take several minutes...', 'Error|Image check: FAIL - FoD - missing'
        (Get-CheckResult) -match '^ALL CHECKS PASSED' | Should -HaveCount 1
    }

    Context 'Built into Make It So' {
        BeforeAll {
            $wwErrors = $null
            $wwTokens = $null
            $ww = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '..\WIMWitch.ps1'), [ref]$wwTokens, [ref]$wwErrors)
            if ($wwErrors) { throw ($wwErrors | Out-String) }
            function Get-FunctionText($Tree, $Name) {
                $definition = $Tree.Find({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $Name
                }, $true)
                if (-not $definition) { throw "Missing function: $Name" }
                $definition.Extent.Text
            }
            foreach ($name in 'Get-MountedImageBuild', 'invoke-imagecheck', 'Format-BuildTime', 'run-configfile', 'save-config', 'load-config') {
                # The tests already use $log for the log lines, so the path to the log needs another name.
                . ([scriptblock]::Create((Get-FunctionText $ww $name).Replace('$PSScriptRoot', '$script:root').Replace('-LogSource $Log ', '-LogSource $script:buildLog ')))
            }
            function Update-Log { param($Data, $Class) }
            function MakeItSo { param($appx) }
            function import-wiminfo { param($IndexNumber, [switch]$SkipUserConfirmation) }
            function reset-MISCheckBox {}
            function invoke-checkboxcleanup {}
            function Update-DefaultLanguageList { param($Selected) }
            function Test-ConfigInboxApps { param($Settings) }
            # Runs the built-in check against the log lines set up by the test.
            function Invoke-BuiltInCheck {
                $script:log | ForEach-Object { $class, $text = $_ -split '\|', 2; "12/24/2026 00:10:00 $class  -  $text" } | Set-Content $script:buildLog
                invoke-imagecheck
            }
        }
        BeforeEach {
            $mountFolder = Join-Path $script:root 'Mount'
            $script:completed = Join-Path $script:root 'Completed'
            New-Item (Join-Path $mountFolder 'Windows'), $script:completed -ItemType Directory -Force | Out-Null
            $script:buildLog = Join-Path $script:root 'WIMWitch.log'
            $script:demomode = $false
            $script:ImageCheckFailed = $false
            $script:intl += 'Image Version: 10.0.26300.10253'
            $script:WPFMISMountTextBox = [pscustomobject]@{ Text = $mountFolder }
            $script:WPFMISWimFolderTextBox = [pscustomobject]@{ Text = $script:completed }
            $script:WPFMISWimNameTextBox = [pscustomobject]@{ Text = 'done.wim' }
            $script:WPFSourceWIMImgDesTextBox = [pscustomobject]@{ Text = 'Windows 11 Enterprise' }
            $script:WPFMISCBPauseDismount = [pscustomobject]@{ IsChecked = $false }
            Mock Update-Log {}
        }

        It 'uses the same checks as the standalone script: <_>' -ForEach 'Test-MountedImage', 'Get-ImageCheckSummary' {
            (Get-FunctionText $ww $_) -ceq (Get-FunctionText $ast $_) | Should -BeTrue
        }

        It 'passes a good image and saves a report in the target folder without touching the mount' {
            Invoke-BuiltInCheck
            $script:ImageCheckFailed | Should -BeFalse
            Should -Invoke Update-Log -Times 0 -ParameterFilter { $Class -in 'Error', 'Warning' }
            $report = Get-Content (Get-ChildItem $script:completed -Filter 'done-check-*.txt').FullName
            $report -match '^ALL CHECKS PASSED' | Should -HaveCount 1
            $report -match '^PASS\s+Windows build\s+26300.10253' | Should -HaveCount 1
            $report -match '^Package\s.*es-MX' | Should -HaveCount 1
            Should -Invoke Mount-WindowsImage -Times 0
            Should -Invoke Dismount-WindowsImage -Times 0
        }

        It 'reports a failure without throwing, and mentions the pause only when it was used; paused=<Paused>' -ForEach @(
            @{ Paused = $false; Notes = 0 }
            @{ Paused = $true; Notes = 1 }
        ) {
            $script:WPFMISCBPauseDismount.IsChecked = $Paused
            $script:capabilities[0].State = 'NotPresent'
            Invoke-BuiltInCheck
            $script:ImageCheckFailed | Should -BeTrue
            Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Error' -and $Data -like 'Image check: FAIL - FoD - *' }
            Should -Invoke Update-Log -Times $Notes -Exactly -ParameterFilter { $Data -like '*Changes made during the pause*' }
            $report = Get-Content (Get-ChildItem $script:completed -Filter 'done-check-*.txt').FullName
            $report -match '^PROBLEMS FOUND' | Should -HaveCount 1
            $report -match 'Changes made during the pause' | Should -HaveCount $Notes
        }

        It 'checks the build number of the mounted image: <Line>' -ForEach @(
            @{ Line = 'Image Version: 10.0.26300.9457'; Expected = 'Image check: FAIL - Windows build*'; Failed = $true }
            @{ Line = 'unexpected'; Expected = 'Image check: NOT CHECKED - Windows build*'; Failed = $false }
        ) {
            $script:intl[-1] = $Line
            Invoke-BuiltInCheck
            Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Data -like $Expected }
            $script:ImageCheckFailed | Should -Be $Failed
        }

        It 'never stops the build when the check breaks or the report cannot be saved' {
            $script:WPFMISWimFolderTextBox.Text = Join-Path $script:root 'missing'
            { Invoke-BuiltInCheck } | Should -Not -Throw
            $script:ImageCheckFailed | Should -BeFalse
            Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Warning' -and $Data -like 'The image check report could not be saved*' }
            Mock Test-MountedImage { throw 'broken' }
            { Invoke-BuiltInCheck } | Should -Not -Throw
            $script:ImageCheckFailed | Should -BeTrue
        }

        It 'skips the check in demo mode, because the steps were not really done' {
            $script:demomode = $true
            Mock Test-MountedImage {}
            Invoke-BuiltInCheck
            Should -Invoke Test-MountedImage -Times 0
        }

        It 'lists only the command line configs that did not pass, separately from those not built' {
            $script:FailedConfigs = $null
            $script:ProblemConfigs = $null
            Mock load-config {}
            Mock MakeItSo { if ($script:failNext) { $script:ImageCheckFailed = $true } }
            foreach ($config in 'bad.xml', 'good.xml') {
                $script:failNext = $config -eq 'bad.xml'
                run-configfile -filename $config
            }
            $script:ProblemConfigs | Should -Be 'bad.xml'
            $script:FailedConfigs | Should -BeNullOrEmpty
        }

        It 'is ticked by default and for older configs, and keeps a saved choice' {
            Add-Type -AssemblyName PresentationFramework
            $token = $wwTokens | Where-Object { $_.Kind -eq 'HereStringExpandable' -and $_.Text -like '*<Window x:Class="WIM_Witch_Tabbed.MainWindow"*' } | Select-Object -First 1
            [xml]$xml = $token.Text.Substring(2, $token.Text.Length - 4).Trim() -replace 'mc:Ignorable="d"', '' -replace 'x:N', 'N' -replace '^<Win.*', '<Window'
            $window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xml))
            try {
                foreach ($node in $xml.SelectNodes('//*[@Name]')) { Set-Variable -Name "WPF$($node.Name)" -Scope Script -Value $window.FindName($node.Name) }
                $box = $window.FindName('MISCBVerifyImage')
                $box.IsChecked | Should -BeTrue
                $script:auto = $false
                New-Item (Join-Path $script:root 'Configs') -ItemType Directory | Out-Null
                $file = Join-Path $script:root 'Configs\test.xml'
                foreach ($choice in $false, $true) {
                    $box.IsChecked = $choice
                    save-config -filename 'test.xml'
                    $box.IsChecked = -not $choice
                    load-config -filename $file
                    $box.IsChecked | Should -Be $choice
                }
                $older = Import-Clixml $file
                $older.Remove('VerifyImage')
                $older | Export-Clixml $file
                $box.IsChecked = $false
                load-config -filename $file
                $box.IsChecked | Should -BeTrue
                Should -Invoke Update-Log -Times 0 -ParameterFilter { $Class -eq 'Error' }
            }
            finally { $window.Close() }
        }
    }
}