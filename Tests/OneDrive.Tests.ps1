BeforeAll {
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot '..\WIMWitch.ps1'), [ref]$tokens, [ref]$errors)
    if ($errors) { throw ($errors | Out-String) }
    foreach ($name in 'Save-OneDriveInstaller', 'download-onedrive', 'Get-OneDriveInstallerVersion', 'copy-onedrive') {
        $definition = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true)
        if (-not $definition) { throw "Missing function: $name" }
        . ([scriptblock]::Create($definition.Extent.Text.Replace('$PSScriptRoot', '$script:WimRoot')))
    }
    function Update-Log { param($Data, $Class) }

    # Builds a small real program, so that the version comes from its file properties.
    function New-Installer($Path, $Version) {
        New-Item (Split-Path $Path) -ItemType Directory -Force | Out-Null
        if (-not $Version) { 'no version' | Set-Content -LiteralPath $Path; return }
        $source = "using System.Reflection; [assembly: AssemblyFileVersion(`"$Version`")] public class P { public static void Main() {} }"
        $compiler = New-Object Microsoft.CSharp.CSharpCodeProvider
        $options = New-Object System.CodeDom.Compiler.CompilerParameters
        $options.GenerateExecutable = $true
        $options.OutputAssembly = $Path
        $result = $compiler.CompileAssemblyFromSource($options, $source)
        if ($result.Errors.Count) { throw ($result.Errors | Out-String) }
    }
}

Describe 'OneDrive installer' {
    BeforeEach {
        $script:WimRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:mount = Join-Path $script:WimRoot 'Mount'
        $script:source = Join-Path $script:WimRoot 'updates\OneDrive\x64\OneDriveSetup.exe'
        $script:target = Join-Path $script:mount 'Windows\System32\OneDriveSetup.exe'
        $script:WPFMISMountTextBox = [pscustomobject]@{ Text = $script:mount }
        Mock Update-Log {}
        # Taking ownership needs administrator rights.
        Mock Set-Acl {}
    }

    It 'copies only a newer version; image=<Image>, download=<Download>' -ForEach @(
        @{ Image = '25.087.0506.0001'; Download = '26.213.1101.0009'; Copied = 1; Message = 'OneDrive installer successfully copied.' }
        @{ Image = '25.087.0506.0001'; Download = '22.151.0717.0001'; Copied = 0; Message = '*already the same or newer*' }
        @{ Image = '26.213.1101.0009'; Download = '26.213.1101.0009'; Copied = 0; Message = '*already the same or newer*' }
        @{ Image = '9.100.0.0'; Download = '10.1.0.0'; Copied = 1; Message = 'OneDrive installer successfully copied.' }
        @{ Image = $null; Download = '26.213.1101.0009'; Copied = 0; Message = "Couldn't compare the OneDrive versions*" }
        @{ Image = '25.087.0506.0001'; Download = $null; Copied = 0; Message = "Couldn't compare the OneDrive versions*" }
    ) {
        New-Installer $script:target $Image
        New-Installer $script:source $Download
        $before = (Get-FileHash $script:target).Hash
        copy-onedrive
        $expected = if ($Copied) { (Get-FileHash $script:source).Hash } else { $before }
        (Get-FileHash $script:target).Hash | Should -Be $expected
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Data -like $Message }
        Should -Invoke Update-Log -Times 0 -ParameterFilter { $Class -eq 'Error' }
        if (-not $Copied) { Should -Invoke Set-Acl -Times 0 }
    }

    It 'leaves the image alone with a warning when <Case>' -ForEach @(
        @{ Case = 'it has the 32-bit installer and only the 64-bit one was downloaded'; Folder = 'SysWOW64'; Downloaded = $true; Message = '*has not been downloaded*' }
        @{ Case = 'it has no installer'; Folder = $null; Downloaded = $true; Message = '*has no OneDrive installer*' }
        @{ Case = 'nothing was downloaded'; Folder = 'System32'; Downloaded = $false; Message = '*has not been downloaded*' }
    ) {
        if ($Folder) { New-Installer (Join-Path $script:mount "Windows\$Folder\OneDriveSetup.exe") '20.0.0.0' }
        if ($Downloaded) { New-Installer $script:source '26.213.1101.0009' }
        Mock Copy-Item {}
        copy-onedrive
        Should -Invoke Copy-Item -Times 0
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Warning' -and $Data -like $Message }
    }

    It 'updates a 32-bit image with the 32-bit download, only when it is newer; download=<Download>' -ForEach @(
        @{ Download = '22.151.0717.0001'; Copied = $true }
        @{ Download = '18.100.0.0'; Copied = $false }
    ) {
        $target = Join-Path $script:mount 'Windows\SysWOW64\OneDriveSetup.exe'
        New-Installer $target '18.143.0717.0002'
        New-Installer $script:source '26.213.1101.0009'
        New-Installer (Join-Path $script:WimRoot 'updates\OneDrive\OneDriveSetup.exe') $Download
        copy-onedrive
        $expected = if ($Copied) { $Download } else { '18.143.0717.0002' }
        (Get-Item $target).VersionInfo.FileVersion | Should -Be $expected
        Test-Path $script:target | Should -BeFalse
    }

    It 'downloads the 64-bit installer from the new address, and the 32-bit one only when asked; 32-bit=<Include>' -ForEach @(
        @{ Include = $false; Downloads = 1 }
        @{ Include = $true; Downloads = 2 }
    ) {
        Mock Invoke-WebRequest { [pscustomobject]@{ BaseResponse = [pscustomobject]@{ ResponseUri = [uri]'https://oneclient.sfx.ms/Win/Installers/26.213.1101.0009/amd64/OneDriveSetup.exe' } } } -ParameterFilter { $Method -eq 'Head' }
        Mock Invoke-WebRequest { [pscustomobject]@{ BaseResponse = [pscustomobject]@{ ResponseUri = [uri]'https://oneclient.sfx.ms/Win/Prod/22.151.0717.0001/OneDriveSetup.exe' } } } -ParameterFilter { $Method -eq 'Head' -and $Uri -like '*248256' }
        Mock Invoke-WebRequest { New-Installer $OutFile ([regex]::Match($Uri, '\d+\.\d+\.\d+\.\d+').Value) } -ParameterFilter { $OutFile }
        download-onedrive -Include32Bit:$Include
        (Get-Item $script:source).VersionInfo.FileVersion | Should -Be '26.213.1101.0009'
        Should -Invoke Invoke-WebRequest -Times $Downloads -Exactly -ParameterFilter { $OutFile }
        Test-Path (Join-Path $script:WimRoot 'updates\OneDrive\OneDriveSetup.exe') | Should -Be $Include
    }
}
