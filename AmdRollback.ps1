<#
  AmdRollback - volta o driver AMD Adrenalin para a versão anterior.

  .\AmdRollback.ps1                    volta à versão instalada antes da atual
  .\AmdRollback.ps1 -Versao 26.10.1    instala uma versão concreta
  .\AmdRollback.ps1 -Simular           mostra o que faria, sem alterar nada
  .\AmdRollback.ps1 -SoDescarregar     só descarrega e verifica o instalador
  Outras opções: -Sim (não pergunta), -Reiniciar (reinicia no fim), -SemPontoRestauro
#>
[CmdletBinding()]
param(
    [ValidatePattern('^(\d{2}\.\d{1,2}\.\d{1,2})?$')][string]$Versao = '',
    [switch]$Simular,
    [switch]$SoDescarregar,
    [switch]$Sim,
    [switch]$Reiniciar,
    [switch]$SemPontoRestauro
)

$ErrorActionPreference = 'Stop'
$sys32 = Join-Path $env:SystemRoot 'System32'
$curl = Join-Path $sys32 'curl.exe'
$pnputil = Join-Path $sys32 'pnputil.exe'
$pastaInst = Join-Path $PSScriptRoot 'instaladores'
$ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'
$referer = 'https://www.amd.com/en/support/download/drivers.html'

# SHA-256 já confirmados. As outras versões são validadas pela assinatura digital da AMD.
$hashes = @{
    '26.11.2' = 'D110847BEAC0A0F7356104531EBAE119C0140AB16BBBF0BDF596FBC71A29E36B'
}

function Passo($t) { Write-Host "`n==> $t" -ForegroundColor Cyan }
function Aviso($t) { Write-Host "AVISO: $t" -ForegroundColor Yellow }

function Get-DriverAtual {
    $classe = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
    Get-ChildItem $classe -ErrorAction SilentlyContinue |
        Where-Object { $_.PSChildName -match '^\d{4}$' } |
        ForEach-Object { Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue } |
        Where-Object { $_.MatchingDeviceId -match 'ven_1002' -and $_.RadeonSoftwareVersion } |
        Select-Object -First 1 DriverDesc, DriverVersion, RadeonSoftwareVersion, InfPath
}

function Get-Historico {
    # O Windows regista o caminho do instalador (que inclui a versão) em cada instalação.
    $logs = @(Get-ChildItem "$env:SystemRoot\INF\setupapi.dev*.log" -ErrorAction SilentlyContinue | ForEach-Object FullName)
    $logs += "$env:ProgramFiles\AMD\CIM\Log\SetupCD.txt"
    foreach ($log in $logs) {
        if (-not (Test-Path $log)) { continue }
        Select-String -Path $log -Pattern 'AMDInstallManager\\(\d{2}\.\d{1,2}\.\d{1,2})\\' -ErrorAction SilentlyContinue |
            ForEach-Object { $_.Matches[0].Groups[1].Value }
    }
}

function Find-Url([string]$v) {
    foreach ($prefixo in 'whql-', '') {
        $url = "https://drivers.amd.com/drivers/${prefixo}amd-software-adrenalin-edition-$v-win11-c.exe"
        $r = (& $curl -sIL --max-time 20 -A $ua -e $referer -w 'CODE=%{http_code}' $url) -join "`n"
        if ($r -match 'CODE=200' -and $r -match '(?i)content-length:\s*(\d{8,})') {
            return [pscustomobject]@{ Url = $url; Tamanho = [long]$Matches[1] }
        }
    }
}

function Find-VersaoAnteriorOnline([version]$atual) {
    # Só é usado se não houver histórico: procura para trás, até 6 meses, no site da AMD.
    $mes = Get-Date -Year (2000 + $atual.Major) -Month $atual.Minor -Day 1
    for ($i = 0; $i -le 6; $i++) {
        $m = $mes.AddMonths(-$i)
        for ($p = 4; $p -ge 1; $p--) {
            $v = '{0}.{1}.{2}' -f ($m.Year - 2000), $m.Month, $p
            if ([version]$v -lt $atual -and (Find-Url $v)) { return $v }
        }
    }
}

function Test-Instalador([string]$ficheiro, [string]$v) {
    if ($hashes[$v] -and (Get-FileHash $ficheiro -Algorithm SHA256).Hash -ne $hashes[$v]) { return $false }
    $a = Get-AuthenticodeSignature $ficheiro
    return ($a.Status -eq 'Valid' -and $a.SignerCertificate.Subject -match 'O="?Advanced Micro Devices')
}

function Get-Instalador([string]$v) {
    New-Item -ItemType Directory -Force $pastaInst | Out-Null
    $local = Get-ChildItem $pastaInst -Filter "*adrenalin-edition-$v-win11-c.exe" | Select-Object -First 1
    if ($local) {
        Write-Host "Já existe: $($local.FullName). A verificar..."
        if (Test-Instalador $local.FullName $v) { return $local.FullName }
        Aviso 'O ficheiro local está corrompido; vou descarregar outra vez.'
        Remove-Item $local.FullName
    }
    $info = Find-Url $v
    if (-not $info) { throw "Não encontrei o Adrenalin $v no site da AMD." }
    $destino = Join-Path $pastaInst (Split-Path $info.Url -Leaf)
    $parcial = "$destino.part"
    Write-Host ("A descarregar {0:N0} MB de {1}" -f ($info.Tamanho / 1MB), $info.Url)
    if (-not (Test-Path $parcial) -or (Get-Item $parcial).Length -ne $info.Tamanho) {
        & $curl -fL -C - --retry 5 --progress-bar -A $ua -e $referer -o $parcial $info.Url | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "O download falhou (curl $LASTEXITCODE). Corre outra vez para continuar de onde ficou." }
    }
    # A assinatura só é verificada em ficheiros .exe, por isso muda-se o nome primeiro.
    Move-Item $parcial $destino -Force
    if (-not (Test-Instalador $destino $v)) {
        Remove-Item $destino
        throw 'O ficheiro descarregado não passou na verificação e foi apagado.'
    }
    return $destino
}

function Wait-InstaladorAmd {
    # O setup pode passar o trabalho a outro processo; só continua quando acabarem todos.
    $limite = (Get-Date).AddMinutes(20)
    do {
        Start-Sleep -Seconds 5
        $ativos = Get-Process -Name 'ATISetup' -ErrorAction SilentlyContinue
    } while ($ativos -and (Get-Date) -lt $limite)
    if ($ativos) { throw 'O instalador da AMD não terminou em 20 minutos. Não desligues o PC enquanto ele estiver a trabalhar.' }
}

function Find-PacoteNoStore([string]$v) {
    # Procura no DriverStore o pacote gráfico da versão pretendida.
    Get-ChildItem "$sys32\DriverStore\FileRepository" -Directory -Filter 'u0*.inf_amd64_*' -ErrorAction SilentlyContinue |
        Where-Object {
            $inf = Join-Path $_.FullName ($_.Name -replace '\.inf_amd64_.*$', '.inf')
            (Test-Path $inf) -and (Select-String -Path $inf -SimpleMatch "`"$v`"" -Quiet)
        } | Select-Object -First 1
}

function Invoke-Rollback {
    Passo 'A detetar o driver atual'
    $atual = Get-DriverAtual
    if (-not $atual) { throw 'Não encontrei uma placa AMD com o Adrenalin instalado.' }
    $vAtual = $atual.RadeonSoftwareVersion
    Write-Host "$($atual.DriverDesc): Adrenalin $vAtual (driver $($atual.DriverVersion))"

    $alvo = $Versao
    if (-not $alvo) {
        $historico = @(Get-Historico | Sort-Object { [version]$_ } -Unique)
        if ($historico) { Write-Host "Versões já instaladas neste PC: $($historico -join ', ')" }
        $alvo = $historico | Where-Object { [version]$_ -lt [version]$vAtual } | Select-Object -Last 1
        if (-not $alvo) {
            Write-Host 'Sem histórico; a procurar a versão anterior no site da AMD...'
            $alvo = Find-VersaoAnteriorOnline ([version]$vAtual)
        }
        if (-not $alvo) { throw 'Não consegui descobrir a versão anterior. Usa -Versao, por exemplo: -Versao 26.11.2' }
    }
    if ($alvo -eq $vAtual) { Write-Host "O Adrenalin $alvo já está instalado. Nada a fazer." -ForegroundColor Green; return }
    Write-Host "Plano: Adrenalin $vAtual -> $alvo" -ForegroundColor Green

    if ($Simular) {
        $local = Get-ChildItem $pastaInst -Filter "*adrenalin-edition-$alvo-win11-c.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($local) { Write-Host "Instalador local: $($local.FullName)" }
        else {
            $info = Find-Url $alvo
            if (-not $info) { throw "O Adrenalin $alvo não está disponível no site da AMD." }
            Write-Host ("Iria descarregar: {0} ({1:N0} MB)" -f $info.Url, ($info.Tamanho / 1MB))
        }
        Write-Host 'Simulação: nada foi alterado.'
        return
    }

    Passo 'A obter o instalador'
    $exe = Get-Instalador $alvo
    Write-Host "Verificado: $exe" -ForegroundColor Green
    if ($SoDescarregar) { return }

    if (Get-Process -Name 'ATISetup' -ErrorAction SilentlyContinue) {
        throw 'Já há um instalador da AMD aberto. Espera que termine e tenta outra vez.'
    }
    if (-not $Sim) {
        Write-Host "`nO ecrã vai piscar ou ficar preto durante uns momentos. Guarda o trabalho e fecha jogos e vídeos."
        if ((Read-Host "Instalar o Adrenalin $alvo agora? (s/n)") -notmatch '^\s*s') { Write-Host 'Cancelado.'; return }
    }

    if (-not $SemPontoRestauro) {
        Passo 'A criar um ponto de restauro'
        $avisos = $null
        try {
            Checkpoint-Computer -Description "Antes do AmdRollback ($vAtual)" -RestorePointType MODIFY_SETTINGS -WarningVariable avisos -WarningAction SilentlyContinue
        } catch { $avisos = $_.Exception.Message }
        if ($avisos) { Aviso "Ponto de restauro não criado: $avisos" }
    }

    Passo "A instalar o Adrenalin $alvo (demora alguns minutos)"
    $p = Start-Process $exe -ArgumentList '-INSTALL' -PassThru -Wait
    Wait-InstaladorAmd
    Write-Host "O instalador terminou com o código $($p.ExitCode)."

    $novo = Get-DriverAtual
    if ($novo -and $novo.RadeonSoftwareVersion -ne $alvo) {
        # O Windows pode preferir o driver mais recente. Só o remove se o antigo já estiver no DriverStore.
        if ((Find-PacoteNoStore $alvo) -and $novo.InfPath -match '^oem\d+\.inf$') {
            Passo "O Windows manteve o $($novo.RadeonSoftwareVersion); a remover esse pacote ($($novo.InfPath))"
            & $pnputil /delete-driver $novo.InfPath /uninstall /force | Out-Host
            & $pnputil /scan-devices | Out-Host
            Start-Sleep -Seconds 15
            $novo = Get-DriverAtual
        }
    }

    Passo 'Resultado'
    if (-not $novo -or $novo.RadeonSoftwareVersion -ne $alvo) {
        $v = if ($novo) { $novo.RadeonSoftwareVersion } else { 'nenhuma' }
        throw "O downgrade não ficou feito (versão ativa: $v). Reinicia e corre outra vez. Se continuar, usa o AMD Cleanup Utility e depois instala: $exe"
    }
    Write-Host "Feito: Adrenalin $($novo.RadeonSoftwareVersion) (driver $($novo.DriverVersion))." -ForegroundColor Green
    Write-Host 'Desliga as atualizações automáticas no AMD Software para ele não voltar a instalar a versão nova.'
    if ($Reiniciar) { & "$sys32\shutdown.exe" /r /t 30 /c 'AmdRollback: a reiniciar para concluir o downgrade.' }
    else { Write-Host 'Reinicia o PC para concluir.' }
}

# --- arranque -----------------------------------------------------------------
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin -and -not $Simular -and -not $SoDescarregar) {
    $lista = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($Versao) { $lista += @('-Versao', $Versao) }
    foreach ($o in 'Sim', 'Reiniciar', 'SemPontoRestauro') { if ($PSBoundParameters[$o]) { $lista += "-$o" } }
    try { Start-Process "$sys32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -ArgumentList $lista }
    catch { Write-Host 'São precisas permissões de administrador.' -ForegroundColor Red; exit 1 }
    exit 0
}

$codigo = 0
$comLog = $false
if (-not $Simular) {
    try { Start-Transcript (Join-Path $PSScriptRoot 'AmdRollback.log') -Append | Out-Null; $comLog = $true } catch { }
}
try { Invoke-Rollback }
catch { Write-Host "`nERRO: $($_.Exception.Message)" -ForegroundColor Red; $codigo = 1 }
finally { if ($comLog) { Stop-Transcript | Out-Null } }
if (-not $Simular -and -not $SoDescarregar -and -not $Sim) { Read-Host "`nEnter para fechar" | Out-Null }
exit $codigo
