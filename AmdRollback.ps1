<#
  AmdRollback - rolls the AMD Adrenalin driver back to an earlier version.
  The GPU, versions and links are looked up at run time, on this PC and on AMD's website.

  .\AmdRollback.ps1                    go back to the previous version
  .\AmdRollback.ps1 -List              show the versions available for your GPU
  .\AmdRollback.ps1 -Version X.Y.Z     install a specific version
  .\AmdRollback.ps1 -DryRun            show what it would do, without changing anything
  .\AmdRollback.ps1 -DownloadOnly      only download and verify the installer
  .\AmdRollback.ps1 -CheckUpdate       check GitHub for a newer version, then exit
  Other options: -Gpu "model name" (only if detection fails), -Yes (don't ask),
                 -Restart (restart when done), -NoRestorePoint
#>
[CmdletBinding()]
param(
    [ValidatePattern('^(\d{2}\.\d{1,2}\.\d{1,2})?$')][string]$Version = '',
    [ValidatePattern('^[A-Za-z0-9 .+()/-]*$')][string]$Gpu = '',
    [string]$JsonTo = '',     # used by the window (AmdRollback-UI.ps1)
    [string]$StatusTo = '',   # used by the window: progress goes here; "<file>.cancel" stops a download
    [switch]$List,
    [switch]$DryRun,
    [switch]$DownloadOnly,
    [switch]$Yes,
    [switch]$Restart,
    [switch]$NoRestorePoint,
    [switch]$CheckUpdate
)

$ErrorActionPreference = 'Stop'

# Explicit update notice: prints the result and exits before elevation, driver
# detection, logging or any rollback code.
if ($CheckUpdate) {
    try {
        . (Join-Path $PSScriptRoot 'UpdateCheck.ps1')
        $update = Get-AmdRollbackUpdate
        if ($null -ne $update) {
            Write-Host "New version available: $($update.Label)"
            Write-Host "Release page: $($update.Url)"
            Write-Host 'Nothing was downloaded or installed; update by hand when convenient.'
        } else {
            Write-Host "AmdRollback $AmdRollbackVersion is up to date (no newer release found)."
        }
        exit 0
    } catch {
        Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
}

$sys32 = [Environment]::SystemDirectory   # not $env:SystemRoot, which a user process can change
$curl = Join-Path $sys32 'curl.exe'
$tar = Join-Path $sys32 'tar.exe'
$pnputil = Join-Path $sys32 'pnputil.exe'
$installerDir = Join-Path $PSScriptRoot 'installers'
$catalogUrl = 'https://www.amd.com/en/support/download/drivers.html'
$ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0 Safari/537.36'

function Set-Status([string]$text, [int]$percent = -1) {
    if (-not $StatusTo) { return }
    try { [IO.File]::WriteAllText($StatusTo, "$percent|$text") } catch { }   # the window may be reading it
}
function Write-Step($t) { Write-Host "`n==> $t" -ForegroundColor Cyan; Set-Status $t }
function Write-Note($t) { Write-Host "WARNING: $t" -ForegroundColor Yellow }

# --- this PC ------------------------------------------------------------------
function Get-AmdGpus {
    foreach ($g in Get-CimInstance Win32_VideoController | Where-Object { $_.PNPDeviceID -match 'VEN_1002' }) {
        $dev = Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Enum\$($g.PNPDeviceID)" -ErrorAction SilentlyContinue
        $drv = $null
        if ($dev.Driver) {
            $drv = Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$($dev.Driver)" -ErrorAction SilentlyContinue
        }
        [pscustomobject]@{
            Name     = $g.Name
            Id       = $g.PNPDeviceID
            Driver   = $g.DriverVersion
            Version  = [string]$drv.RadeonSoftwareVersion
            Inf      = [string]$drv.InfPath
            Hardware = @(@($dev.HardwareID) + @($dev.CompatibleIDs) | Where-Object { $_ -match 'DEV_[0-9A-F]{4}' })
        }
    }
}

function Get-InstallHistory {
    # Windows logs the installer path (which includes the version) on every install.
    $logs = @(Get-ChildItem "$env:SystemRoot\INF\setupapi.dev*.log" -ErrorAction SilentlyContinue | ForEach-Object FullName)
    $logs += "$env:ProgramFiles\AMD\CIM\Log\SetupCD.txt"
    foreach ($log in $logs) {
        if (-not (Test-Path -LiteralPath $log)) { continue }
        Select-String -LiteralPath $log -Pattern 'AMDInstallManager\\(\d{2}\.\d{1,2}\.\d{1,2})\\' -ErrorAction SilentlyContinue |
            ForEach-Object { $_.Matches[0].Groups[1].Value }
    }
}

# --- AMD's website ------------------------------------------------------------
function Get-Html([string]$url) {
    $r = (& $curl -sSL --compressed --retry 3 --max-time 90 -A $ua -H 'Accept-Language: en-US' -w "`nHTTP=%{http_code}" $url) -join "`n"
    if ($r -notmatch 'HTTP=200$') { throw "AMD's website did not respond as expected: $url" }
    return $r
}

function ConvertTo-Key([string]$name) {
    # "AMD Radeon(TM) RX 7600" -> "radeonrx7600"; "AMD Ryzen 5 5600G with Radeon Graphics" -> "ryzen55600g"
    $n = $name.ToLowerInvariant() -replace '\((tm|r)\)', ' ' -replace '\+', 'plus'
    $n = $n -replace '\s(with|w/)\s.*$', '' -replace '\b\d+-core\b.*$', ''
    $n = $n -replace '\b(amd|series|graphics|processor)\b', ' '
    return ($n -replace '[^a-z0-9]', '')
}

function Get-Catalog {
    $html = [Net.WebUtility]::HtmlDecode((Get-Html $catalogUrl))
    $pattern = '"url":"(?<u>https://www\.amd\.com/[^"]+/drivers\.html/[^"]+)","title":"(?<t>[^"]+)"'
    $items = foreach ($m in [regex]::Matches($html, $pattern)) {
        [pscustomobject]@{
            Url   = $m.Groups['u'].Value
            Title = ($m.Groups['t'].Value -replace '[\u2122\u00AE]', '').Trim()
            Key   = ConvertTo-Key $m.Groups['t'].Value
        }
    }
    if (-not $items) { throw "Could not read the product list from AMD's website. Try again later." }
    return $items
}

function Find-Product($catalog, [string]$name) {
    $key = ConvertTo-Key $name
    if ($key -notmatch '\d|vega|vii') { return }   # generic names, such as "AMD Radeon Graphics"
    $exact = $catalog | Where-Object { $_.Key -eq $key -or $_.Key -eq "radeon$key" } | Select-Object -First 1
    if ($exact) { return $exact }
    # Example: Windows only says "Radeon RX Vega", but the site lists Vega 56 and Vega 64.
    return $catalog | Where-Object { $_.Key.StartsWith($key) } | Select-Object -First 1
}

function Get-Installers([string]$productUrl) {
    # Returns the versions AMD publishes for this product and this Windows.
    $os = if ([Environment]::OSVersion.Version.Build -ge 22000) { 'Windows 11' } else { 'Windows 10' }
    $previous = $productUrl -replace '/drivers\.html/', '/previous-drivers.html/'
    $found = @{}
    foreach ($url in $productUrl, $previous) {
        $sections = (Get-Html $url) -split '(?=<h2 class="accordion-header">)'
        foreach ($s in $sections | Where-Object { ($_ -split '</h2>')[0] -match "$os\b.*64" }) {
            foreach ($block in $s -split '(?=<article\b)') {
                foreach ($m in [regex]::Matches($block, '(?i)https://drivers\.amd\.com/[^"''\s<>]*adrenalin-edition-(\d{2}\.\d{1,2}\.\d{1,2})-[^"''\s<>/]*\.exe')) {
                    $v = $m.Groups[1].Value
                    # "minimalsetup" is only a downloader and always installs the latest version.
                    if ($m.Value -match 'minimalsetup|_web\.exe' -or $found[$v]) { continue }
                    $found[$v] = [pscustomobject]@{
                        Version = $v
                        Url     = $m.Value
                        Date    = [regex]::Match($block, 'Release Date</strong>\s*<p>\s*(\d{4}-\d{2}-\d{2})').Groups[1].Value
                        Size    = [regex]::Match($block, 'File Size</strong>\s*<p>\s*([^<]+?)\s*</p>').Groups[1].Value
                        Type    = if ($m.Value -match '/whql-') { 'WHQL' } else { 'Optional' }
                    }
                }
            }
        }
    }
    $found.Values | Sort-Object { [version]$_.Version } -Descending
}

# --- installer ----------------------------------------------------------------
function Test-Signature([string]$file) {
    $a = Get-AuthenticodeSignature -LiteralPath $file
    return ($a.Status -eq 'Valid' -and $a.SignerCertificate.Subject -match 'O="?Advanced Micro Devices')
}

function Test-InfSupports([string]$inf, $device) {
    foreach ($id in $device.Hardware) {
        if (Select-String -LiteralPath $inf -Pattern ([regex]::Escape($id) + '\s*(,|;|$)') -Quiet) { return $true }
    }
    return $false
}

function Test-Compatible([string]$file, $device) {
    # Looks for the GPU's ID in the installer's INF files. $true/$false, or $null if unreadable.
    $tmp = Join-Path $installerDir ('inf-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force $tmp | Out-Null
    $ErrorActionPreference = 'Continue'
    try {
        $infs = @(& $tar -tf $file 2>$null | Where-Object { $_ -match '(?i)^Packages/Drivers/Display/[^/]+/[^/]+\.inf$' })
        if (-not $infs) { return $null }
        & $tar -xf $file -C $tmp $infs 2>$null
        $extracted = @(Get-ChildItem -LiteralPath $tmp -Recurse -Filter *.inf)
        if (-not $extracted) { return $null }
        foreach ($inf in $extracted) { if (Test-InfSupports $inf.FullName $device) { return $true } }
        return $false
    } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

function Save-Download([string]$url, [string]$file, [string]$label) {
    $total = 0
    $head = (& $curl -sIL --max-time 30 -A $ua -e $catalogUrl $url) -join "`n"
    if ($head -match '(?i)content-length:\s*(\d{6,})') { $total = [long]$Matches[1] }
    $a = @('-fL', '-C', '-', '--retry', '5', '--progress-bar', '-A', "`"$ua`"", '-e', $catalogUrl, '-o', "`"$file`"", $url)
    $p = Start-Process -FilePath $curl -ArgumentList $a -NoNewWindow -PassThru
    $null = $p.Handle   # without this, ExitCode may be empty
    while (-not $p.WaitForExit(500)) {
        if ($StatusTo -and (Test-Path -LiteralPath "$StatusTo.cancel")) {
            $p.Kill()
            $p.WaitForExit()
            throw 'Canceled. The next download continues from where this one stopped.'
        }
        if ($total -and (Test-Path -LiteralPath $file)) {
            $done = (Get-Item -LiteralPath $file).Length
            Set-Status ("Downloading {0}: {1:N0} of {2:N0} MB" -f $label, ($done / 1MB), ($total / 1MB)) ([math]::Min(100, 100 * $done / $total))
        }
    }
    return $p.ExitCode
}

function Get-Installer($item, $device) {
    New-Item -ItemType Directory -Force $installerDir | Out-Null
    $target = Join-Path $installerDir (Split-Path $item.Url -Leaf)
    $partial = "$target.part"

    # Reuse an installer that was already downloaded, if it is valid and fits this GPU.
    foreach ($f in Get-ChildItem -LiteralPath $installerDir -Filter "*adrenalin-edition-$($item.Version)-*.exe") {
        Write-Host "Checking existing file: $($f.Name)"
        if ((Test-Signature $f.FullName) -and (Test-Compatible $f.FullName $device)) { return $f.FullName }
    }

    Write-Host "Downloading $($item.Url)"
    $exit = Save-Download $item.Url $partial "Adrenalin $($item.Version)"
    if ($exit -ne 0) {
        throw "The download failed (curl $exit). Run it again to resume. If it keeps failing, delete: $partial"
    }
    Set-Status 'Verifying the installer'
    # Signatures are only checked on .exe files, so rename first.
    Move-Item -LiteralPath $partial -Destination $target -Force
    if (-not (Test-Signature $target)) {
        Remove-Item -LiteralPath $target
        throw 'The downloaded file does not have a valid AMD signature and was deleted.'
    }
    $ok = Test-Compatible $target $device
    if ($ok -eq $false) { throw "This installer does not support your GPU ($($device.Name)). Nothing was installed." }
    if ($null -eq $ok -and $Gpu) { throw 'Could not confirm that this driver fits your GPU. Nothing was installed.' }
    if ($null -eq $ok) { Write-Note "Could not confirm GPU support inside the installer; AMD's website lists it for this GPU." }
    return $target
}

function Wait-AmdInstaller {
    # Setup may hand over to another process; only continue once they have all finished.
    $deadline = (Get-Date).AddMinutes(20)
    $idle = 0
    do {
        Start-Sleep -Seconds 3
        $running = Get-Process -Name 'ATISetup' -ErrorAction SilentlyContinue
        $idle = if ($running) { 0 } else { $idle + 1 }
    } while ($idle -lt 3 -and (Get-Date) -lt $deadline)
    if ($running) { throw "AMD's installer did not finish within 20 minutes. Do not turn off the PC while it is working." }
}

function Find-StagedPackage([string]$v, $device) {
    # Looks in the DriverStore for a display package of this version that supports the GPU.
    foreach ($d in Get-ChildItem "$sys32\DriverStore\FileRepository" -Directory -Filter '*.inf_amd64_*' | Where-Object { $_.Name -match '^[a-z]\d{6,}\.inf_' }) {
        $inf = Join-Path $d.FullName ($d.Name -replace '\.inf_amd64_.*$', '.inf')
        if (-not (Test-Path -LiteralPath $inf)) { continue }
        if (-not (Select-String -LiteralPath $inf -SimpleMatch -Pattern "`"$v`"" -Quiet)) { continue }
        if (Test-InfSupports $inf $device) { return $d }
    }
}

# --- main flow ----------------------------------------------------------------
function Resolve-Device {
    $devices = @(Get-AmdGpus)
    if (-not $devices) { throw 'No AMD GPU was found in this PC.' }
    $catalog = @(Get-Catalog | Where-Object { $_.Url -match '/drivers\.html/(graphics|processors)/' })
    if ($Gpu) {
        $product = Find-Product $catalog $Gpu
        if (-not $product) { throw "'$Gpu' was not found in AMD's product list." }
        $d = $devices | Sort-Object { -not $_.Version } | Select-Object -First 1
        return [pscustomobject]@{ Device = $d; Url = $product.Url; Title = $product.Title }
    }
    foreach ($d in $devices) {
        $product = Find-Product $catalog $d.Name
        if ($product) { return [pscustomobject]@{ Device = $d; Url = $product.Url; Title = $product.Title } }
    }
    # Integrated graphics have generic names; look them up by processor instead.
    $cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name
    $product = Find-Product $catalog $cpu
    if ($product) { return [pscustomobject]@{ Device = $devices[0]; Url = $product.Url; Title = $product.Title } }
    $script:choices = @($catalog | Sort-Object Title -Unique | Select-Object Title, Key)
    throw "Could not recognize the GPU '$($devices[0].Name)'. Give the GPU or processor model, for example: -Gpu ""RX 7600"""
}

function Select-Target($available, [string]$current, $history) {
    if ($Version) {
        $t = $available | Where-Object { $_.Version -eq $Version } | Select-Object -First 1
        if (-not $t) { throw "AMD does not offer Adrenalin $Version for this GPU. Use -List to see the options." }
        return $t
    }
    if (-not $current) { throw 'Could not tell which Adrenalin version is installed. Pick one with -Version (see the options with -List).' }
    $older = @($available | Where-Object { [version]$_.Version -lt [version]$current })
    if (-not $older) { throw "AMD has no versions older than $current for this GPU." }
    # Prefer the last one this PC has used; otherwise the one released just before.
    $used = $older | Where-Object { $history -contains $_.Version } | Select-Object -First 1
    if ($used) { return $used }
    return $older[0]
}

function Invoke-Rollback {
    foreach ($f in $curl, $tar) { if (-not (Test-Path $f)) { throw "$f is missing. Windows 10 (1803) or later is required." } }

    Write-Step 'Identifying the GPU'
    $r = Resolve-Device
    $device = $r.Device
    $current = $device.Version
    $label = if ($current) { "Adrenalin $current" } else { 'unknown Adrenalin version' }
    Write-Host "$($device.Name): $label (driver $($device.Driver))"
    Write-Host "AMD page: $($r.Title) - $($r.Url)"

    $available = @(Get-Installers $r.Url)
    if (-not $available) { throw "AMD's page has no Adrenalin installers for this GPU and this Windows." }
    $history = @(Get-InstallHistory | Sort-Object { [version]$_ } -Unique)

    if ($JsonTo) {
        $suggested = try { (Select-Target $available $current $history).Version } catch { '' }
        $data = [pscustomobject]@{
            Gpu = $device.Name; Version = $current; Driver = $device.Driver; Suggested = $suggested
            Versions = @($available | Select-Object Version, Date, Size, Type, @{ n = 'Used'; e = { $history -contains $_.Version } })
        }
        [IO.File]::WriteAllText($JsonTo, ($data | ConvertTo-Json -Depth 4))
        return
    }

    if ($List) {
        Write-Step 'Available versions'
        foreach ($a in $available) {
            $note = if ($a.Version -eq $current) { '  <- installed' } elseif ($history -contains $a.Version) { '  (used before on this PC)' } else { '' }
            Write-Host "$($a.Version)$note"
        }
        return
    }

    $item = Select-Target $available $current $history
    $target = $item.Version
    if ($target -eq $current) { Write-Host "Adrenalin $target is already installed. Nothing to do." -ForegroundColor Green; return }
    Write-Host "Plan: $label -> Adrenalin $target" -ForegroundColor Green
    Write-Host "Installer: $($item.Url)"
    if ($DryRun) { Write-Host 'Dry run: nothing was changed.'; return }

    Write-Step 'Getting the installer'
    $exe = Get-Installer $item $device
    Write-Host "Verified: $exe" -ForegroundColor Green
    if ($DownloadOnly) { return }

    if (Get-Process -Name 'ATISetup' -ErrorAction SilentlyContinue) {
        throw 'An AMD installer is already running. Wait for it to finish and try again.'
    }
    if (-not $Yes) {
        Write-Host "`nThe screen will flicker or go black for a moment. Save your work and close games and videos."
        if ((Read-Host "Install Adrenalin $target now? (y/n)") -notmatch '^\s*y') { Write-Host 'Canceled.'; return }
    }

    if (-not $NoRestorePoint) {
        Write-Step 'Creating a restore point'
        $problems = $null
        try {
            Checkpoint-Computer -Description "Before AmdRollback ($current)" -RestorePointType MODIFY_SETTINGS -WarningVariable problems -WarningAction SilentlyContinue
        } catch { $problems = $_.Exception.Message }
        if ($problems) { Write-Note "Restore point not created: $problems" }
    }

    Write-Step "Installing Adrenalin $target (this takes a few minutes)"
    # Not -Wait: it also waits for child processes, and AMD Software stays open after the install.
    # Check again: the file sat in a normal folder during the question and the restore point.
    if (-not (Test-Signature $exe)) { throw "The installer changed after it was verified. Nothing was installed. Delete it and try again: $exe" }
    $p = Start-Process -FilePath $exe -ArgumentList '-INSTALL' -PassThru
    $null = $p.Handle
    $p.WaitForExit()
    Wait-AmdInstaller
    Write-Host "The installer finished with code $($p.ExitCode)."

    $now = Get-AmdGpus | Where-Object { $_.Id -eq $device.Id }
    if ($now -and $now.Version -ne $target) {
        # Windows may prefer the newer driver. Only remove it if the older one is already in the DriverStore.
        if ($now.Inf -match '^oem\d+\.inf$' -and (Find-StagedPackage $target $device)) {
            Write-Step "Windows kept driver $($now.Driver); removing that package ($($now.Inf))"
            & $pnputil /delete-driver $now.Inf /uninstall /force | Out-Host
            & $pnputil /scan-devices | Out-Host
            Start-Sleep -Seconds 15
            $now = Get-AmdGpus | Where-Object { $_.Id -eq $device.Id }
        }
    }

    Write-Step 'Result'
    if (-not $now -or $now.Version -ne $target) {
        $v = if ($now.Version) { $now.Version } else { 'none' }
        throw "The rollback did not complete (active version: $v). Restart and run it again. If it still fails, use the AMD Cleanup Utility and then install: $exe"
    }
    Write-Host "Done: Adrenalin $($now.Version) (driver $($now.Driver))." -ForegroundColor Green
    Write-Host 'Turn off automatic updates in AMD Software so it does not install the newer version again.'
    if ($Restart) { & "$sys32\shutdown.exe" /r /t 30 /c 'AmdRollback: restarting to finish the rollback.' }
    else { Write-Host 'Restart the PC to finish.' }
}

# --- startup ------------------------------------------------------------------
$readOnly = $DryRun -or $List -or $JsonTo
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin -and -not $readOnly -and -not $DownloadOnly) {
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($Version) { $argList += @('-Version', $Version) }
    if ($Gpu) { $argList += @('-Gpu', "`"$Gpu`"") }
    foreach ($o in 'Yes', 'Restart', 'NoRestorePoint') { if ($PSBoundParameters[$o]) { $argList += "-$o" } }
    try { Start-Process "$sys32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -ArgumentList $argList }
    catch { Write-Host 'Administrator permission is required.' -ForegroundColor Red; exit 1 }
    exit 0
}

# curl outputs UTF-8.
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch { }

$code = 0
$script:choices = @()
$logging = $false
if (-not $readOnly) {
    try { Start-Transcript -LiteralPath (Join-Path $PSScriptRoot 'AmdRollback.log') -Append | Out-Null; $logging = $true } catch { }
}
try { Invoke-Rollback }
catch {
    Write-Host "`nERROR: $($_.Exception.Message)" -ForegroundColor Red
    if ($JsonTo) { [IO.File]::WriteAllText($JsonTo, ([pscustomobject]@{ Error = $_.Exception.Message; Choices = $script:choices } | ConvertTo-Json -Depth 4)) }
    $code = 1
}
finally { if ($logging) { Stop-Transcript | Out-Null } }
if (-not $readOnly -and -not $DownloadOnly -and -not $Yes) { Read-Host "`nPress Enter to close" | Out-Null }
exit $code
