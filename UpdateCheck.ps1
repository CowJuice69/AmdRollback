# AmdRollback update notice. Dot-source this file; no network access happens
# until Get-AmdRollbackUpdate is called. Compatible with Windows PowerShell 5.1.

$AmdRollbackVersion = '0.2.0-beta.1'
$script:AmdRollbackApiUrl = 'https://api.github.com/repos/CowJuice69/AmdRollback/releases?per_page=20'
$script:AmdRollbackReleasePage = 'https://github.com/CowJuice69/AmdRollback/releases/tag/'
$script:AmdRollbackUpdateAgent = 'AmdRollback-update-check'
$script:AmdRollbackMaxBytes = 524288
$script:AmdRollbackTimeoutMs = 5000

function ConvertTo-AmdRollbackVersion {
    param([string]$Tag)
    if ([string]::IsNullOrEmpty($Tag) -or $Tag.Length -gt 128) { return $null }
    $pattern = '^v?(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-((?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?\z'
    $match = [regex]::Match($Tag, $pattern, [Text.RegularExpressions.RegexOptions]::CultureInvariant)
    if (-not $match.Success) { return $null }
    $numbers = @()
    foreach ($index in 1, 2, 3) {
        $digits = $match.Groups[$index].Value
        if ($digits.Length -gt 18) { return $null }
        $numbers += [long]::Parse($digits, [Globalization.CultureInfo]::InvariantCulture)
    }
    $pre = @()
    if ($match.Groups[4].Success) {
        foreach ($id in $match.Groups[4].Value.Split('.')) {
            if ($id -match '^[0-9]+$' -and $id.Length -gt 18) { return $null }
            $pre += $id
        }
    }
    return [pscustomobject]@{
        Major = $numbers[0]
        Minor = $numbers[1]
        Patch = $numbers[2]
        Pre = $pre
        IsPrerelease = ($pre.Count -gt 0)
    }
}

function Test-AmdRollbackNumeric {
    param([string]$Text)
    return ($Text.Length -gt 0 -and $Text -match '^[0-9]+$')
}

function Compare-AmdRollbackVersion {
    param($Left, $Right)
    if ($Left.Major -ne $Right.Major) { if ($Left.Major -lt $Right.Major) { return -1 } else { return 1 } }
    if ($Left.Minor -ne $Right.Minor) { if ($Left.Minor -lt $Right.Minor) { return -1 } else { return 1 } }
    if ($Left.Patch -ne $Right.Patch) { if ($Left.Patch -lt $Right.Patch) { return -1 } else { return 1 } }
    $leftPre = @($Left.Pre)
    $rightPre = @($Right.Pre)
    if ($leftPre.Count -eq 0 -and $rightPre.Count -eq 0) { return 0 }
    if ($leftPre.Count -eq 0) { return 1 }
    if ($rightPre.Count -eq 0) { return -1 }
    $shared = [Math]::Min($leftPre.Count, $rightPre.Count)
    for ($i = 0; $i -lt $shared; $i++) {
        $leftId = [string]$leftPre[$i]
        $rightId = [string]$rightPre[$i]
        if ($leftId -ceq $rightId) { continue }
        $leftNumeric = Test-AmdRollbackNumeric $leftId
        $rightNumeric = Test-AmdRollbackNumeric $rightId
        if ($leftNumeric -and $rightNumeric) {
            $leftValue = [long]::Parse($leftId, [Globalization.CultureInfo]::InvariantCulture)
            $rightValue = [long]::Parse($rightId, [Globalization.CultureInfo]::InvariantCulture)
            if ($leftValue -lt $rightValue) { return -1 }
            if ($leftValue -gt $rightValue) { return 1 }
            continue
        }
        if ($leftNumeric -ne $rightNumeric) { if ($leftNumeric) { return -1 } else { return 1 } }
        $order = [string]::CompareOrdinal($leftId, $rightId)
        if ($order -lt 0) { return -1 }
        if ($order -gt 0) { return 1 }
    }
    if ($leftPre.Count -lt $rightPre.Count) { return -1 }
    if ($leftPre.Count -gt $rightPre.Count) { return 1 }
    return 0
}

# Pure selection from JSON text. Returns $null when up to date, or on any
# malformed input, wrong type, oversized input or failed check.
function Select-AmdRollbackUpdate {
    param([string]$Json, [string]$CurrentVersion = '')
    if ($null -eq $Json) { return $null }
    if ($Json.Length -gt $script:AmdRollbackMaxBytes) { return $null }
    if (-not $CurrentVersion) { $CurrentVersion = $AmdRollbackVersion }
    $current = ConvertTo-AmdRollbackVersion $CurrentVersion
    if ($null -eq $current) { return $null }
    try { $items = ConvertFrom-Json -InputObject $Json -ErrorAction Stop }
    catch { return $null }
    if ($null -eq $items -or -not ($items -is [System.Array])) { return $null }
    $best = $null
    $bestVersion = $null
    foreach ($item in $items) {
        if ($null -eq $item -or -not ($item -is [System.Management.Automation.PSCustomObject])) { return $null }
        $draftProp = $item.PSObject.Properties['draft']
        $preProp = $item.PSObject.Properties['prerelease']
        $tagProp = $item.PSObject.Properties['tag_name']
        if ($null -eq $tagProp) { return $null }
        if ($null -ne $draftProp -and -not ($draftProp.Value -is [bool])) { return $null }
        if ($null -ne $preProp -and -not ($preProp.Value -is [bool])) { return $null }
        if (-not ($tagProp.Value -is [string])) { return $null }
        $draft = ($null -ne $draftProp -and $draftProp.Value)
        $flagged = ($null -ne $preProp -and $preProp.Value)
        if ($draft) { continue }
        $tag = [string]$tagProp.Value
        $version = ConvertTo-AmdRollbackVersion $tag
        if ($null -eq $version) { continue }
        $isPrerelease = $version.IsPrerelease -or $flagged
        $candidate = [pscustomobject]@{
            Tag = $tag
            Version = $version
            Prerelease = $isPrerelease
            Label = $(if ($isPrerelease) { "$tag (pre-release)" } else { $tag })
            Url = $script:AmdRollbackReleasePage + $tag
        }
        if ($null -eq $best) { $best = $candidate; $bestVersion = $version; continue }
        $order = Compare-AmdRollbackVersion $version $bestVersion
        if ($order -gt 0 -or ($order -eq 0 -and $best.Prerelease -and -not $candidate.Prerelease)) {
            $best = $candidate
            $bestVersion = $version
        }
    }
    if ($null -eq $best) { return $null }
    if ((Compare-AmdRollbackVersion $bestVersion $current) -le 0) { return $null }
    return $best
}

function Get-AmdRollbackReleaseJson {
    $oldProtocol = [Net.ServicePointManager]::SecurityProtocol
    try { [Net.ServicePointManager]::SecurityProtocol = $oldProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
    $response = $null
    try {
        $request = [Net.HttpWebRequest]::Create($script:AmdRollbackApiUrl)
        $request.Method = 'GET'
        $request.UserAgent = $script:AmdRollbackUpdateAgent
        $request.Accept = 'application/vnd.github+json'
        $request.AllowAutoRedirect = $false
        $request.Timeout = $script:AmdRollbackTimeoutMs
        $request.ReadWriteTimeout = $script:AmdRollbackTimeoutMs
        try { $response = $request.GetResponse() }
        catch [Net.WebException] {
            if ($_.Exception.Response) {
                $code = [int]$_.Exception.Response.StatusCode
                $_.Exception.Response.Close()
                throw "GitHub returned HTTP $code"
            }
            throw $_.Exception.Message
        }
        $status = [int]$response.StatusCode
        if ($status -ne 200) { throw "GitHub returned HTTP $status" }
        $stream = $response.GetResponseStream()
        $memory = New-Object IO.MemoryStream
        $buffer = New-Object byte[] 8192
        $total = 0
        $watch = [Diagnostics.Stopwatch]::StartNew()
        try {
            while ($true) {
                if ($watch.ElapsedMilliseconds -gt $script:AmdRollbackTimeoutMs) { throw 'The request timed out after 5 seconds' }
                $read = $stream.Read($buffer, 0, $buffer.Length)
                if ($read -le 0) { break }
                $total += $read
                if ($total -gt $script:AmdRollbackMaxBytes) { throw 'The response is larger than 524288 bytes' }
                $memory.Write($buffer, 0, $read)
            }
            return [Text.Encoding]::UTF8.GetString($memory.ToArray())
        } finally {
            $stream.Dispose()
            $memory.Dispose()
            $watch.Stop()
        }
    } catch {
        throw ("Update check failed: " + $_.Exception.Message)
    } finally {
        if ($response) { $response.Close() }
        try { [Net.ServicePointManager]::SecurityProtocol = $oldProtocol } catch { }
    }
}

# Network entry point: returns the newer release object, or $null when up to
# date. Throws an explained error on network/HTTP/size problems.
function Get-AmdRollbackUpdate {
    param([string]$CurrentVersion = '')
    if (-not $CurrentVersion) { $CurrentVersion = $AmdRollbackVersion }
    $json = Get-AmdRollbackReleaseJson
    return (Select-AmdRollbackUpdate -Json $json -CurrentVersion $CurrentVersion)
}
