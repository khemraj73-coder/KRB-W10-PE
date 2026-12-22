BeforeDiscovery {
    $repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    $sources = @(Get-ChildItem -Path (Join-Path $repo 'src'), (Join-Path $repo 'scripts'), (Join-Path $repo 'tests') -Recurse -File |
            Where-Object { $_.Extension -in '.ps1', '.psm1', '.psd1' } |
            ForEach-Object { @{ Path = $_.FullName; Name = $_.FullName.Substring($repo.Length + 1) } })
    $hasAnalyzer = [bool] (Get-Module -ListAvailable PSScriptAnalyzer)
}

BeforeAll {
    $script:Repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
    function Get-Ast {
        param([string] $Path)
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref] $tokens, [ref] $errors)
        return [pscustomobject]@{ Ast = $ast; Errors = @($errors) }
    }
}

Describe 'PowerShell sources' {
    It 'parses without errors: <Name>' -ForEach $sources {
        $messages = @((Get-Ast $Path).Errors | ForEach-Object { 'line {0}: {1}' -f $_.Extent.StartLineNumber, $_.Message })
        $messages | Should -BeNullOrEmpty
    }

    It 'contains only ASCII (Windows PowerShell 5.1 reads files without BOM as ANSI): <Name>' -ForEach $sources {
        @([System.IO.File]::ReadAllBytes($Path) | Where-Object { $_ -gt 127 }).Count | Should -Be 0
    }

    It 'calls only existing Krb functions with existing parameters' {
        $files = @(Get-ChildItem -Path (Join-Path $script:Repo 'src'), (Join-Path $script:Repo 'scripts') -Recurse -File |
                Where-Object { $_.Extension -in '.ps1', '.psm1' })
        $definitions = @{}
        $exports = @{}
        $asts = @{}
        foreach ($file in $files) {
            $ast = (Get-Ast $file.FullName).Ast
            $asts[$file.FullName] = $ast
            foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
                $parameters = @()
                if ($f.Parameters) { $parameters = @($f.Parameters) }
                elseif ($f.Body.ParamBlock) { $parameters = @($f.Body.ParamBlock.Parameters) }
                if (-not $definitions.ContainsKey($f.Name)) { $definitions[$f.Name] = @() }
                $definitions[$f.Name] += [pscustomobject]@{ File = $file.FullName; Parameters = @($parameters | ForEach-Object { $_.Name.VariablePath.UserPath }) }
            }
            foreach ($c in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Export-ModuleMember' }, $true)) {
                $exports[$file.FullName] = @($c.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object Value)
            }
        }
        $common = [System.Management.Automation.PSCmdlet]::CommonParameters + [System.Management.Automation.PSCmdlet]::OptionalCommonParameters
        $problems = foreach ($path in $asts.Keys) {
            foreach ($command in $asts[$path].FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)) {
                $name = $command.GetCommandName()
                if (-not $name -or $name -notmatch '^[A-Za-z]+-Krb') { continue }
                $where = '{0}:{1}' -f (Split-Path -Leaf $path), $command.Extent.StartLineNumber
                if (-not $definitions.ContainsKey($name)) { "$where calls undefined $name"; continue }
                $definition = $definitions[$name] | Where-Object { $_.File -eq $path } | Select-Object -First 1
                if (-not $definition) {
                    $definition = $definitions[$name][0]
                    if ($definition.File -like '*.psm1' -and $exports[$definition.File] -notcontains $name) { "$where calls $name, which its module does not export" }
                }
                foreach ($element in $command.CommandElements) {
                    if ($element -isnot [System.Management.Automation.Language.CommandParameterAst]) { continue }
                    $p = $element.ParameterName
                    if ($common -contains $p) { continue }
                    if (-not @($definition.Parameters | Where-Object { $_.StartsWith($p, [StringComparison]::OrdinalIgnoreCase) }).Count) { "$where $name has no parameter -$p" }
                }
            }
        }
        $problems | Should -BeNullOrEmpty
    }
}

Describe 'PSScriptAnalyzer' -Skip:(-not $hasAnalyzer) {
    It 'reports no errors or warnings' {
        $settings = Join-Path $script:Repo 'PSScriptAnalyzerSettings.psd1'
        $issues = foreach ($folder in 'src', 'scripts') {
            Invoke-ScriptAnalyzer -Path (Join-Path $script:Repo $folder) -Recurse -Settings $settings
        }
        $text = @($issues | ForEach-Object { '{0}:{1} {2}: {3}' -f $_.ScriptName, $_.Line, $_.RuleName, $_.Message })
        $text | Should -BeNullOrEmpty
    }
}
