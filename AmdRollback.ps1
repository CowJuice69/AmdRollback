<#
  AmdRollback - volta o driver AMD Adrenalin para uma versão anterior.
  A placa, as versões e os links são descobertos na altura, no PC e no site da AMD.

  .\AmdRollback.ps1                    volta à versão anterior
  .\AmdRollback.ps1 -Listar            mostra as versões disponíveis para a tua placa
  .\AmdRollback.ps1 -Versao X.Y.Z      instala uma versão concreta
  .\AmdRollback.ps1 -Simular           mostra o que faria, sem alterar nada
  .\AmdRollback.ps1 -SoDescarregar     só descarrega e verifica o instalador
  Outras opções: -Placa "nome da placa" (só se a deteção falhar), -Sim (não pergunta),
                 -Reiniciar (reinicia no fim), -SemPontoRestauro
#>
[CmdletBinding()]
param(
    [ValidatePattern('^(\d{2}\.\d{1,2}\.\d{1,2})?$')][string]$Versao = '',
    [ValidatePattern('^[A-Za-z0-9 .+()/-]*$')][string]$Placa = '',
    [string]$JsonPara = '',   # usado pela janela (AmdRollback-UI.ps1)
    [switch]$Listar,
    [switch]$Simular,
    [switch]$SoDescarregar,
    [switch]$Sim,
    [switch]$Reiniciar,
    [switch]$SemPontoRestauro
)

$ErrorActionPreference = 'Stop'
$sys32 = Join-Path $env:SystemRoot 'System32'
$curl = Join-Path $sys32 'curl.exe'
$tar = Join-Path $sys32 'tar.exe'
$pnputil = Join-Path $sys32 'pnputil.exe'
$pastaInst = Join-Path $PSScriptRoot 'instaladores'
$catalogoUrl = 'https://www.amd.com/en/support/download/drivers.html'
$ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0 Safari/537.36'

function Passo($t) { Write-Host "`n==> $t" -ForegroundColor Cyan }
function Aviso($t) { Write-Host "AVISO: $t" -ForegroundColor Yellow }

# --- PC -----------------------------------------------------------------------
function Get-PlacasAmd {
    foreach ($g in Get-CimInstance Win32_VideoController | Where-Object { $_.PNPDeviceID -match 'VEN_1002' }) {
        $dev = Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Enum\$($g.PNPDeviceID)" -ErrorAction SilentlyContinue
        $drv = $null
        if ($dev.Driver) {
            $drv = Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$($dev.Driver)" -ErrorAction SilentlyContinue
        }
        [pscustomobject]@{
            Nome      = $g.Name
            Id        = $g.PNPDeviceID
            Driver    = $g.DriverVersion
            Versao    = [string]$drv.RadeonSoftwareVersion
            Inf       = [string]$drv.InfPath
            Hardware  = @(@($dev.HardwareID) + @($dev.CompatibleIDs) | Where-Object { $_ -match 'DEV_[0-9A-F]{4}' })
        }
    }
}

function Get-Historico {
    # O Windows regista o caminho do instalador (que inclui a versão) em cada instalação.
    $logs = @(Get-ChildItem "$env:SystemRoot\INF\setupapi.dev*.log" -ErrorAction SilentlyContinue | ForEach-Object FullName)
    $logs += "$env:ProgramFiles\AMD\CIM\Log\SetupCD.txt"
    foreach ($log in $logs) {
        if (-not (Test-Path -LiteralPath $log)) { continue }
        Select-String -LiteralPath $log -Pattern 'AMDInstallManager\\(\d{2}\.\d{1,2}\.\d{1,2})\\' -ErrorAction SilentlyContinue |
            ForEach-Object { $_.Matches[0].Groups[1].Value }
    }
}

# --- site da AMD --------------------------------------------------------------
function Get-Html([string]$url) {
    $r = (& $curl -sSL --compressed --retry 3 --max-time 90 -A $ua -H 'Accept-Language: en-US' -w "`nHTTP=%{http_code}" $url) -join "`n"
    if ($r -notmatch 'HTTP=200$') { throw "O site da AMD não respondeu como esperado: $url" }
    return $r
}

function ConvertTo-Chave([string]$nome) {
    # "AMD Radeon(TM) RX 7600" -> "radeonrx7600"; "AMD Ryzen 5 5600G with Radeon Graphics" -> "ryzen55600g"
    $n = $nome.ToLowerInvariant() -replace '\((tm|r)\)', ' ' -replace '\+', 'plus'
    $n = $n -replace '\s(with|w/)\s.*$', '' -replace '\b\d+-core\b.*$', ''
    $n = $n -replace '\b(amd|series|graphics|processor)\b', ' '
    return ($n -replace '[^a-z0-9]', '')
}

function Get-Catalogo {
    $html = [Net.WebUtility]::HtmlDecode((Get-Html $catalogoUrl))
    $padrao = '"url":"(?<u>https://www\.amd\.com/[^"]+/drivers\.html/[^"]+)","title":"(?<t>[^"]+)"'
    $itens = foreach ($m in [regex]::Matches($html, $padrao)) {
        [pscustomobject]@{ Url = $m.Groups['u'].Value; Titulo = ($m.Groups['t'].Value -replace '[\u2122\u00AE]', '').Trim(); Chave = ConvertTo-Chave $m.Groups['t'].Value }
    }
    if (-not $itens) { throw 'Não consegui ler a lista de placas do site da AMD. Tenta mais tarde.' }
    return $itens
}

function Find-Produto($catalogo, [string]$nome) {
    $chave = ConvertTo-Chave $nome
    if ($chave -notmatch '\d|vega|vii') { return }   # nomes genéricos, como "AMD Radeon Graphics"
    $exato = $catalogo | Where-Object { $_.Chave -eq $chave -or $_.Chave -eq "radeon$chave" } | Select-Object -First 1
    if ($exato) { return $exato }
    # Ex.: o Windows só diz "Radeon RX Vega", mas no site há Vega 56 e Vega 64.
    return $catalogo | Where-Object { $_.Chave.StartsWith($chave) } | Select-Object -First 1
}

function Get-Instaladores([string]$paginaPlaca) {
    # Devolve as versões que a AMD publica para esta placa e para este Windows.
    $so = if ([Environment]::OSVersion.Version.Build -ge 22000) { 'Windows 11' } else { 'Windows 10' }
    $anteriores = $paginaPlaca -replace '/(previous-)?drivers\.html/', '/previous-drivers.html/'
    $atuais = $paginaPlaca -replace '/(previous-)?drivers\.html/', '/drivers.html/'
    $vistos = @{}
    foreach ($url in $atuais, $anteriores) {
        $seccoes = (Get-Html $url) -split '(?=<h2 class="accordion-header">)'
        $doSo = @($seccoes | Where-Object { ($_ -split '</h2>')[0] -match "$so\b.*64" })
        foreach ($s in $doSo) {
            foreach ($bloco in $s -split '(?=<article\b)') {
                foreach ($m in [regex]::Matches($bloco, '(?i)https://drivers\.amd\.com/[^"''\s<>]*adrenalin-edition-(\d{2}\.\d{1,2}\.\d{1,2})-[^"''\s<>/]*\.exe')) {
                    $v = $m.Groups[1].Value
                    # "minimalsetup" é só um descarregador e instala sempre a versão mais recente.
                    if ($m.Value -match 'minimalsetup|_web\.exe' -or $vistos[$v]) { continue }
                    $vistos[$v] = [pscustomobject]@{
                        Versao  = $v
                        Url     = $m.Value
                        Data    = [regex]::Match($bloco, 'Release Date</strong>\s*<p>\s*(\d{4}-\d{2}-\d{2})').Groups[1].Value
                        Tamanho = [regex]::Match($bloco, 'File Size</strong>\s*<p>\s*([^<]+?)\s*</p>').Groups[1].Value
                        Tipo    = if ($m.Value -match '/whql-') { 'WHQL' } else { 'Opcional' }
                    }
                }
            }
        }
    }
    $vistos.Values | Sort-Object { [version]$_.Versao } -Descending
}

# --- instalador ---------------------------------------------------------------
function Test-Assinatura([string]$ficheiro) {
    $a = Get-AuthenticodeSignature -LiteralPath $ficheiro
    return ($a.Status -eq 'Valid' -and $a.SignerCertificate.Subject -match 'O="?Advanced Micro Devices')
}

function Test-Compativel([string]$ficheiro, $gpu) {
    # Procura o ID da placa nos INF do instalador. $true/$false, ou $null se não der para ler.
    $tmp = Join-Path $pastaInst ('inf-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force $tmp | Out-Null
    $ErrorActionPreference = 'Continue'
    try {
        $infs = @(& $tar -tf $ficheiro 2>$null | Where-Object { $_ -match '(?i)^Packages/Drivers/Display/[^/]+/[^/]+\.inf$' })
        if (-not $infs) { return $null }
        & $tar -xf $ficheiro -C $tmp $infs 2>$null
        $extraidos = @(Get-ChildItem -LiteralPath $tmp -Recurse -Filter *.inf)
        if (-not $extraidos) { return $null }
        foreach ($inf in $extraidos) {
            foreach ($id in $gpu.Hardware) {
                $padrao = [regex]::Escape($id) + '\s*(,|;|$)'
                if (Select-String -LiteralPath $inf.FullName -Pattern $padrao -Quiet) { return $true }
            }
        }
        return $false
    } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

function Get-Instalador($item, $gpu) {
    New-Item -ItemType Directory -Force $pastaInst | Out-Null
    $destino = Join-Path $pastaInst (Split-Path $item.Url -Leaf)
    $parcial = "$destino.part"

    # Reutiliza um instalador já descarregado, se for válido e servir para esta placa.
    foreach ($f in Get-ChildItem -LiteralPath $pastaInst -Filter "*adrenalin-edition-$($item.Versao)-*.exe") {
        Write-Host "A verificar o ficheiro existente: $($f.Name)"
        if ((Test-Assinatura $f.FullName) -and (Test-Compativel $f.FullName $gpu)) { return $f.FullName }
    }

    Write-Host "A descarregar $($item.Url)"
    & $curl -fL -C - --retry 5 --progress-bar -A $ua -e $catalogoUrl -o $parcial $item.Url | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw "O download falhou (curl $LASTEXITCODE). Corre outra vez para continuar. Se repetir, apaga: $parcial"
    }
    # A assinatura só é verificada em ficheiros .exe, por isso muda-se o nome primeiro.
    Move-Item -LiteralPath $parcial -Destination $destino -Force
    if (-not (Test-Assinatura $destino)) {
        Remove-Item -LiteralPath $destino
        throw 'O ficheiro descarregado não tem uma assinatura válida da AMD e foi apagado.'
    }
    $ok = Test-Compativel $destino $gpu
    if ($ok -eq $false) { throw "Este instalador não suporta a tua placa ($($gpu.Nome)). Nada foi instalado." }
    if ($null -eq $ok -and $Placa) { throw 'Não consegui confirmar que este driver serve para a tua placa. Nada foi instalado.' }
    if ($null -eq $ok) { Aviso 'Não consegui confirmar no instalador que a placa é suportada; o site da AMD indica-o para ela.' }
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

function Find-PacoteNoStore([string]$v, $gpu) {
    # Procura no DriverStore um pacote gráfico desta versão que suporte a placa.
    foreach ($d in Get-ChildItem "$sys32\DriverStore\FileRepository" -Directory -Filter '*.inf_amd64_*' | Where-Object { $_.Name -match '^[a-z]\d{6,}\.inf_' }) {
        $inf = Join-Path $d.FullName ($d.Name -replace '\.inf_amd64_.*$', '.inf')
        if (-not (Test-Path -LiteralPath $inf)) { continue }
        if (-not (Select-String -LiteralPath $inf -SimpleMatch -Pattern "`"$v`"" -Quiet)) { continue }
        foreach ($id in $gpu.Hardware) {
            if (Select-String -LiteralPath $inf -Pattern ([regex]::Escape($id) + '\s*(,|;|$)') -Quiet) { return $d }
        }
    }
}

# --- fluxo principal ----------------------------------------------------------
function Resolve-PlacaEPagina {
    $placas = @(Get-PlacasAmd)
    if (-not $placas) { throw 'Não encontrei nenhuma placa gráfica AMD neste PC.' }
    $catalogo = @(Get-Catalogo | Where-Object { $_.Url -match '/drivers\.html/(graphics|processors)/' })
    if ($Placa) {
        $prod = Find-Produto $catalogo $Placa
        if (-not $prod) { throw "Não encontrei '$Placa' na lista da AMD." }
        $p = $placas | Sort-Object { -not $_.Versao } | Select-Object -First 1
        return [pscustomobject]@{ Placa = $p; Url = $prod.Url; Titulo = $prod.Titulo }
    }
    foreach ($p in $placas) {
        $prod = Find-Produto $catalogo $p.Nome
        if ($prod) { return [pscustomobject]@{ Placa = $p; Url = $prod.Url; Titulo = $prod.Titulo } }
    }
    # Gráficos integrados têm nomes genéricos; nesse caso procura-se pelo processador.
    $cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name
    $prod = Find-Produto $catalogo $cpu
    if ($prod) { return [pscustomobject]@{ Placa = $placas[0]; Url = $prod.Url; Titulo = $prod.Titulo } }
    $script:escolhas = @($catalogo | Sort-Object Titulo -Unique | Select-Object Titulo, Chave)
    throw "Não reconheci a placa '$($placas[0].Nome)'. Indica o modelo da placa ou do processador, por exemplo: -Placa ""RX 7600"""
}

function Select-Alvo($disponiveis, [string]$vAtual, $historico) {
    if ($Versao) {
        $a = $disponiveis | Where-Object { $_.Versao -eq $Versao } | Select-Object -First 1
        if (-not $a) { throw "A AMD não disponibiliza o Adrenalin $Versao para esta placa. Usa -Listar para ver as opções." }
        return $a
    }
    if (-not $vAtual) { throw 'Não consegui saber a versão atual do Adrenalin. Escolhe uma com -Versao (vê as opções com -Listar).' }
    $menores = @($disponiveis | Where-Object { [version]$_.Versao -lt [version]$vAtual })
    if (-not $menores) { throw "A AMD não tem versões anteriores à $vAtual para esta placa." }
    # Primeiro a última que este PC já usou; se não houver, a imediatamente anterior no site.
    $usada = $menores | Where-Object { $historico -contains $_.Versao } | Select-Object -First 1
    if ($usada) { return $usada }
    return $menores[0]
}

function Invoke-Rollback {
    foreach ($f in $curl, $tar) { if (-not (Test-Path $f)) { throw "Falta $f. É preciso o Windows 10 (1803) ou mais recente." } }

    Passo 'A identificar a placa'
    $r = Resolve-PlacaEPagina
    $gpu = $r.Placa
    $vAtual = $gpu.Versao
    $mostra = if ($vAtual) { "Adrenalin $vAtual" } else { 'versão do Adrenalin desconhecida' }
    Write-Host "$($gpu.Nome): $mostra (driver $($gpu.Driver))"
    Write-Host "Página da AMD: $($r.Titulo) - $($r.Url)"

    $disponiveis = @(Get-Instaladores $r.Url)
    if (-not $disponiveis) { throw 'A página da AMD não tem instaladores Adrenalin para esta placa e este Windows.' }
    $historico = @(Get-Historico | Sort-Object { [version]$_ } -Unique)

    if ($JsonPara) {
        $sugerida = try { (Select-Alvo $disponiveis $vAtual $historico).Versao } catch { '' }
        $dados = [pscustomobject]@{
            Placa = $gpu.Nome; Versao = $vAtual; Driver = $gpu.Driver; Sugerida = $sugerida
            Versoes = @($disponiveis | Select-Object Versao, Data, Tamanho, Tipo, @{ n = 'Usada'; e = { $historico -contains $_.Versao } })
        }
        [IO.File]::WriteAllText($JsonPara, ($dados | ConvertTo-Json -Depth 4))
        return
    }

    if ($Listar) {
        Passo 'Versões disponíveis'
        foreach ($d in $disponiveis) {
            $nota = if ($d.Versao -eq $vAtual) { '  <- atual' } elseif ($historico -contains $d.Versao) { '  (já usada neste PC)' } else { '' }
            Write-Host "$($d.Versao)$nota"
        }
        return
    }

    $item = Select-Alvo $disponiveis $vAtual $historico
    $alvo = $item.Versao
    if ($alvo -eq $vAtual) { Write-Host "O Adrenalin $alvo já está instalado. Nada a fazer." -ForegroundColor Green; return }
    Write-Host "Plano: $mostra -> Adrenalin $alvo" -ForegroundColor Green
    Write-Host "Instalador: $($item.Url)"
    if ($Simular) { Write-Host 'Simulação: nada foi alterado.'; return }

    Passo 'A obter o instalador'
    $exe = Get-Instalador $item $gpu
    Write-Host "Verificado: $exe" -ForegroundColor Green
    if ($SoDescarregar) { return }

    if (Get-Process -Name 'ATISetup' -ErrorAction SilentlyContinue) {
        throw 'Já há um instalador da AMD aberto. Espera que termine e tenta outra vez.'
    }
    if (-not $Sim) {
        Write-Host "`nO ecrã vai piscar ou ficar preto durante uns momentos. Guarda o trabalho e fecha jogos e vídeos."
        if ((Read-Host "Instalar o Adrenalin $alvo agora? (s/n)") -notmatch '^\s*[sy]') { Write-Host 'Cancelado.'; return }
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
    $p = Start-Process -FilePath $exe -ArgumentList '-INSTALL' -PassThru -Wait
    Wait-InstaladorAmd
    Write-Host "O instalador terminou com o código $($p.ExitCode)."

    $novo = Get-PlacasAmd | Where-Object { $_.Id -eq $gpu.Id }
    if ($novo -and $novo.Versao -ne $alvo) {
        # O Windows pode preferir o driver mais recente. Só o remove se o antigo já estiver no DriverStore.
        if ($novo.Inf -match '^oem\d+\.inf$' -and (Find-PacoteNoStore $alvo $gpu)) {
            Passo "O Windows manteve o driver $($novo.Driver); a remover esse pacote ($($novo.Inf))"
            & $pnputil /delete-driver $novo.Inf /uninstall /force | Out-Host
            & $pnputil /scan-devices | Out-Host
            Start-Sleep -Seconds 15
            $novo = Get-PlacasAmd | Where-Object { $_.Id -eq $gpu.Id }
        }
    }

    Passo 'Resultado'
    if (-not $novo -or $novo.Versao -ne $alvo) {
        $v = if ($novo.Versao) { $novo.Versao } else { 'nenhuma' }
        throw "O downgrade não ficou feito (versão ativa: $v). Reinicia e corre outra vez. Se continuar, usa o AMD Cleanup Utility e depois instala: $exe"
    }
    Write-Host "Feito: Adrenalin $($novo.Versao) (driver $($novo.Driver))." -ForegroundColor Green
    Write-Host 'Desliga as atualizações automáticas no AMD Software para ele não voltar a instalar a versão nova.'
    if ($Reiniciar) { & "$sys32\shutdown.exe" /r /t 30 /c 'AmdRollback: a reiniciar para concluir o downgrade.' }
    else { Write-Host 'Reinicia o PC para concluir.' }
}

# --- arranque -----------------------------------------------------------------
$soLeitura = $Simular -or $Listar -or $JsonPara
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin -and -not $soLeitura -and -not $SoDescarregar) {
    $lista = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($Versao) { $lista += @('-Versao', $Versao) }
    if ($Placa) { $lista += @('-Placa', "`"$Placa`"") }
    foreach ($o in 'Sim', 'Reiniciar', 'SemPontoRestauro') { if ($PSBoundParameters[$o]) { $lista += "-$o" } }
    try { Start-Process "$sys32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -ArgumentList $lista }
    catch { Write-Host 'São precisas permissões de administrador.' -ForegroundColor Red; exit 1 }
    exit 0
}

# O curl devolve UTF-8.
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch { }
$codigo = 0
$script:escolhas = @()
$comLog = $false
if (-not $soLeitura) {
    try { Start-Transcript -LiteralPath (Join-Path $PSScriptRoot 'AmdRollback.log') -Append | Out-Null; $comLog = $true } catch { }
}
try { Invoke-Rollback }
catch {
    Write-Host "`nERRO: $($_.Exception.Message)" -ForegroundColor Red
    if ($JsonPara) { [IO.File]::WriteAllText($JsonPara, ([pscustomobject]@{ Erro = $_.Exception.Message; Escolhas = $script:escolhas } | ConvertTo-Json -Depth 4)) }
    $codigo = 1
}
finally { if ($comLog) { Stop-Transcript | Out-Null } }
if (-not $soLeitura -and -not $SoDescarregar -and -not $Sim) { Read-Host "`nEnter para fechar" | Out-Null }
exit $codigo
