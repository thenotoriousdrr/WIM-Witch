BeforeAll {
    $tokens = $null
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $PSScriptRoot '..\WIMWitch.ps1'), [ref]$tokens, [ref]$errors)
    if ($errors) { throw ($errors | Out-String) }
    foreach ($name in 'Select-Appx', 'remove-appx', 'Test-SourceWimSelected', 'Show-CustomizationWarning') {
        $definition = $ast.Find({
            param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true)
        . ([scriptblock]::Create($definition.Extent.Text))
    }
    Import-Module Dism -ErrorAction Stop
    function get-windowstype { 'Windows 11' }
    function Update-Log { param($Data, $Class) }
}

Describe 'Version-specific APPX selection' {
    It 'offers packages and records the chosen package for Windows 11 <Release>' -ForEach @(
        @{ Release = '23H2' }
        @{ Release = '24H2' }
        @{ Release = '25H2' }
        @{ Release = '26H2' }
    ) {
        $script:WPFSourceWimTBVersionNum = [pscustomobject]@{ Text = $Release }
        $script:WPFAppxTextBox = [pscustomobject]@{ Text = '' }
        $script:offered = [collections.generic.list[string]]::new()
        Mock Out-GridView {
            $script:offered.Add([string]$InputObject)
            if ($script:offered.Count -eq 1) { $InputObject }
        }
        Mock Update-Log {}
        $selected = @(Select-Appx)
        $script:offered.Count | Should -BeGreaterThan 0
        @($script:offered | Where-Object { $_ -like '*_*' }).Count | Should -Be 0
        $selected.Count | Should -Be 1
        $selected[0] | Should -Be $script:offered[0]
        $WPFAppxTextBox.Text | Should -Be $selected[0]
        Should -Invoke Update-Log -ParameterFilter { $Class -eq 'Information' -and $Data -eq $selected[0] }
    }

    It 'lists each selected app on its own line' {
        $script:WPFSourceWimTBVersionNum = [pscustomobject]@{ Text = '26H2' }
        $script:WPFAppxTextBox = [pscustomobject]@{ Text = '' }
        Mock Out-GridView { if ($InputObject -in 'Microsoft.BingNews', 'MSTeams') { $InputObject } }
        Mock Update-Log {}
        @(Select-Appx).Count | Should -Be 2
        $WPFAppxTextBox.Text | Should -Be "Microsoft.BingNews`r`nMSTeams"
    }

    It 'asks for a source WIM instead of reporting that no apps were selected' {
        $script:WPFSourceWimTBVersionNum = [pscustomobject]@{ Text = 'Version Number' }
        $script:WPFAppxTextBox = [pscustomobject]@{ Text = 'MSTeams' }
        Mock Out-GridView {}
        Mock Update-Log {}
        Mock Show-CustomizationWarning {}
        Select-Appx | Should -BeNullOrEmpty
        $WPFAppxTextBox.Text | Should -Be 'MSTeams'
        Should -Invoke Show-CustomizationWarning -Times 1 -Exactly -ParameterFilter { $Text -like '*Source WIM tab*' }
        Should -Invoke Out-GridView -Times 0
        Should -Invoke Update-Log -Times 0 -ParameterFilter { $Data -eq 'No apps were selected' }
    }

    It 'keeps the earlier selection when the picker is canceled, and replaces it when apps are chosen' {
        $click = $ast.Find({
            param($node)
            $node -is [Management.Automation.Language.InvokeMemberExpressionAst] -and
            $node.Expression.Extent.Text -eq '$WPFAppxButton' -and $node.Member.Value -eq 'Add_Click'
        }, $true).Arguments[0].ScriptBlock.GetScriptBlock()
        $previous = $global:SelectedAppx
        try {
            $script:WPFSourceWimTBVersionNum = [pscustomobject]@{ Text = '26H2' }
            $script:WPFAppxTextBox = [pscustomobject]@{ Text = 'MSTeams' }
            $global:SelectedAppx = 'MSTeams'
            Mock Update-Log {}
            Mock Out-GridView {}
            & $click
            $global:SelectedAppx | Should -Be 'MSTeams'
            $WPFAppxTextBox.Text | Should -Be 'MSTeams'
            Mock Out-GridView { if ($InputObject -eq 'Microsoft.BingNews') { $InputObject } }
            & $click
            $global:SelectedAppx | Should -Be 'Microsoft.BingNews'
            $WPFAppxTextBox.Text | Should -Be 'Microsoft.BingNews'
        }
        finally { $global:SelectedAppx = $previous }
    }
}

Describe 'APPX removal' {
    BeforeEach {
        $script:WPFMISMountTextBox = [pscustomobject]@{ Text = 'TestMount' }
        Mock Update-Log {}
        Mock Get-AppxProvisionedPackage {
            [pscustomobject]@{ PackageName = 'Contoso.Notes_9.9.0.0_neutral_~_8wekyb3d8bbwe' }
            [pscustomobject]@{ PackageName = 'Contoso.NotesPlus_1.0.0.0_neutral_~_8wekyb3d8bbwe' }
            [pscustomobject]@{ PackageName = 'Contoso.Mail_2.0.0.0_x64__8wekyb3d8bbwe' }
        }
    }

    It 'removes the version in the image, and only the exact app, given <Selection>' -ForEach @(
        @{ Selection = 'Contoso.Notes' }
        @{ Selection = 'Contoso.Notes_1.0.0.0_neutral_~_8wekyb3d8bbwe' }
    ) {
        Mock Remove-AppxProvisionedPackage {}
        remove-appx -array $Selection
        Should -Invoke Remove-AppxProvisionedPackage -Times 1 -Exactly
        Should -Invoke Remove-AppxProvisionedPackage -Times 1 -Exactly -ParameterFilter { $PackageName -eq 'Contoso.Notes_9.9.0.0_neutral_~_8wekyb3d8bbwe' }
    }

    It 'skips apps that are not in the image and continues after a failure' {
        Mock Remove-AppxProvisionedPackage { if ($PackageName -like 'Contoso.Notes_*') { throw 'Access denied' } }
        remove-appx -array 'Contoso.Missing', 'Contoso.Notes', 'Contoso.Mail'
        Should -Invoke Remove-AppxProvisionedPackage -Times 1 -Exactly -ParameterFilter { $PackageName -like 'Contoso.Mail_*' }
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Information' -and $Data -like 'Contoso.Missing is not present*' }
        Should -Invoke Update-Log -Times 1 -Exactly -ParameterFilter { $Class -eq 'Error' -and $Data -like 'Failed to remove Contoso.Notes_9.9*' }
    }
}
