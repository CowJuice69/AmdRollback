# Offline tests for UpdateCheck.ps1 plus PowerShell parser checks.
# Run: powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\Test-UpdateCheck.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
. (Join-Path $root 'UpdateCheck.ps1')

$script:passed = 0
$script:failed = 0

function Assert-True {
    param([bool]$Condition, [string]$Name)
    if ($Condition) { $script:passed++; Write-Host "ok - $Name" }
    else { $script:failed++; Write-Host "FAIL - $Name" }
}

function Read-Fixture([string]$Name) {
    return [IO.File]::ReadAllText((Join-Path (Join-Path $here 'fixtures') $Name))
}

function V([string]$Tag) { return (ConvertTo-AmdRollbackVersion $Tag) }
function Cmp([string]$Left, [string]$Right) { return (Compare-AmdRollbackVersion (V $Left) (V $Right)) }

# --- version parsing and ordering ---------------------------------------------
Assert-True ($null -ne (V 'v0.1.0') -and $null -ne (V '1.2.3')) 'parses v-prefixed and bare versions'
Assert-True ($null -ne (V 'v1.2.3-beta.1+build.5')) 'parses prerelease and build metadata'
Assert-True ($null -ne (V 'v1.2.3-beta.1+build.5').IsPrerelease) 'prerelease flag is set'
Assert-True (-not (V 'v1.2.3+build.5').IsPrerelease) 'build metadata is not a prerelease'
foreach ($bad in @('', '1.2', 'v1', 'v01.2.3', 'v1.2.3-', 'v1.2.3-beta..1', 'v1.2.3-beta.01', 'v1.2.3+bad!', "v1.2.3`n", 'V1.2.3', 'v1.2.3/../../x', ('v' + ('9' * 200) + '.0.0'), ('v1.2.3-' + ('9' * 19)))) {
    Assert-True ($null -eq (V $bad)) ('rejects invalid tag [' + $bad.Substring(0, [Math]::Min(18, $bad.Length)) + ']')
}
Assert-True ((Cmp 'v1.10.0' 'v1.9.0') -gt 0) '1.10.0 > 1.9.0'
Assert-True ((Cmp 'v0.1.0' 'v0.1.0-beta.1') -gt 0) '0.1.0 > 0.1.0-beta.1'
Assert-True ((Cmp 'v0.2.0-rc.1' 'v0.2.0-beta.11') -gt 0) 'rc.1 > beta.11'
Assert-True ((Cmp 'v0.2.0-beta.11' 'v0.2.0-beta.2') -gt 0) 'beta.11 > beta.2'
Assert-True ((Cmp 'v0.2.0-beta.2' 'v0.2.0-beta') -gt 0) 'beta.2 > beta'
Assert-True ((Cmp 'v0.2.0-beta' 'v0.2.0-alpha.1') -gt 0) 'beta > alpha.1'
Assert-True ((Cmp 'v0.2.0-alpha.1' 'v0.2.0-alpha') -gt 0) 'alpha.1 > alpha'
Assert-True ((Cmp 'v0.2.0-alpha' 'v0.2.0-1') -gt 0) 'alpha > numeric identifier'
Assert-True ((Cmp 'v1.2.3+build.5' 'v1.2.3') -eq 0) 'build metadata is ignored for ordering'

# --- release selection from local fixtures ------------------------------------
$update = Select-AmdRollbackUpdate (Read-Fixture 'releases.json') '0.2.0'
Assert-True ($null -ne $update) 'selects update from fixture'
Assert-True ($update.Tag -eq 'v0.10.0' -and $update.Label -eq 'v0.10.0' -and -not $update.Prerelease) 'highest version wins, not first item'
Assert-True ($update.Url -eq 'https://github.com/CowJuice69/AmdRollback/releases/tag/v0.10.0') 'link is constant plus validated tag'
Assert-True ($update.Url -notmatch '127\.0\.0\.1|evil\.invalid') 'response html_url is never used'
Assert-True ($null -eq (Select-AmdRollbackUpdate (Read-Fixture 'releases.json') '0.10.0')) 'up to date returns null'
Assert-True ($null -eq (Select-AmdRollbackUpdate (Read-Fixture 'releases.json') '0.11.0')) 'older latest returns null'

$pre = Select-AmdRollbackUpdate (Read-Fixture 'releases-prerelease.json') '0.2.0'
Assert-True ($pre.Tag -eq 'v0.3.0-beta.11') 'highest prerelease wins numerically'
Assert-True ($pre.Label -eq 'v0.3.0-beta.11 (pre-release)' -and $pre.Prerelease) 'prerelease is labelled'
$flagged = Select-AmdRollbackUpdate (Read-Fixture 'releases-flagged-prerelease.json') '0.2.0'
Assert-True ($flagged.Label -eq 'v0.3.0 (pre-release)' -and $flagged.Prerelease) 'GitHub prerelease flag labels a release tag'
Assert-True ($null -eq (Select-AmdRollbackUpdate (Read-Fixture 'releases-same-prerelease.json') '0.2.0')) 'same-version prerelease is not offered to stable'
$stable = Select-AmdRollbackUpdate (Read-Fixture 'releases-newer-stable.json') '0.2.0-beta.1'
Assert-True ($null -ne $stable -and $stable.Tag -eq 'v0.2.0' -and -not $stable.Prerelease) 'newer stable is offered to prerelease user'
$optional = Select-AmdRollbackUpdate '[{"tag_name":"v0.3.0"}]' '0.2.0'
Assert-True ($null -ne $optional -and $optional.Tag -eq 'v0.3.0') 'missing draft/prerelease fields default to false'
$extra = Select-AmdRollbackUpdate '[{"tag_name":"v0.3.0","draft":false,"prerelease":false,"extra":{"nested":1}}]' '0.2.0'
Assert-True ($null -ne $extra -and $extra.Tag -eq 'v0.3.0') 'unrelated extra fields are ignored'

# --- garbage, wrong types and huge input --------------------------------------
foreach ($name in @('garbage.json', 'not-array.json', 'wrong-draft.json', 'wrong-tag.json', 'wrong-prerelease.json', 'wrong-element.json')) {
    Assert-True ($null -eq (Select-AmdRollbackUpdate (Read-Fixture $name) '0.2.0')) ('rejects ' + $name)
}
Assert-True ($null -eq (Select-AmdRollbackUpdate '' '0.2.0')) 'rejects empty input'
Assert-True ($null -eq (Select-AmdRollbackUpdate '[]' '0.2.0')) 'rejects empty release list'
Assert-True ($null -eq (Select-AmdRollbackUpdate 'null' '0.2.0')) 'rejects JSON null root'
Assert-True ($null -eq (Select-AmdRollbackUpdate '[{"tag_name":"v0.3.0","draft":null}]' '0.2.0')) 'rejects null draft'
$huge = '[' + (' ' * 524288) + ']'
Assert-True ($huge.Length -gt 524288 -and $null -eq (Select-AmdRollbackUpdate $huge '0.2.0')) 'rejects input larger than 512 KiB'
Assert-True ($null -eq (Select-AmdRollbackUpdate '[{"tag_name":"v0.3.0"}]' 'not-a-version')) 'rejects invalid current version'

# --- PowerShell parser syntax check for every script --------------------------
$scripts = @(Get-ChildItem -LiteralPath $root -Filter '*.ps1' -File) + @(Get-ChildItem -LiteralPath $here -Filter '*.ps1' -File)
foreach ($file in $scripts) {
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
    Assert-True ($errors.Count -eq 0) ('parser: ' + $file.Name)
    foreach ($parseError in $errors) {
        Write-Host ('  ' + $parseError.Message + ' (line ' + $parseError.Extent.StartLineNumber + ')')
    }
}

Write-Host ("Passed: {0}; Failed: {1}" -f $script:passed, $script:failed)
if ($script:failed -gt 0) { exit 1 }
exit 0
