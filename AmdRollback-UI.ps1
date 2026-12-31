# Janela do AmdRollback: mostra as versões disponíveis e chama o AmdRollback.ps1 para instalar a escolhida.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$motor = Join-Path $PSScriptRoot 'AmdRollback.ps1'
$log = Join-Path $PSScriptRoot 'AmdRollback.log'

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AmdRollback" Width="620" Height="640" MinWidth="520" MinHeight="480"
        WindowStartupLocation="CenterScreen" Background="#FFF6F6F7" FontFamily="Segoe UI" FontSize="14">
  <Grid Margin="20">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>
    <StackPanel Grid.Row="0" Margin="0,0,0,14">
      <TextBlock x:Name="Placa" Text="A identificar a placa..." FontSize="22" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock x:Name="Atual" Foreground="#FF555555" Margin="0,4,0,0" TextWrapping="Wrap"/>
    </StackPanel>
    <StackPanel x:Name="PainelModelo" Grid.Row="1" Visibility="Collapsed" Margin="0,0,0,12">
      <TextBlock TextWrapping="Wrap" Text="Escolhe a tua placa gráfica ou, se for integrada, o teu processador:"/>
      <ComboBox x:Name="Modelo" Margin="0,6,0,0" Padding="6" DisplayMemberPath="Titulo" IsTextSearchEnabled="True" MaxDropDownHeight="320" AutomationProperties.Name="Modelo da placa ou do processador"/>
    </StackPanel>
    <ListView x:Name="Lista" Grid.Row="2" SelectionMode="Single" AutomationProperties.Name="Versões do driver">
      <ListView.View>
        <GridView>
          <GridViewColumn Header="Versão" Width="100" DisplayMemberBinding="{Binding Versao}"/>
          <GridViewColumn Header="Data" Width="110" DisplayMemberBinding="{Binding Data}"/>
          <GridViewColumn Header="Tipo" Width="90" DisplayMemberBinding="{Binding Tipo}"/>
          <GridViewColumn Header="Tamanho" Width="90" DisplayMemberBinding="{Binding Tamanho}"/>
          <GridViewColumn Header="Notas" Width="140" DisplayMemberBinding="{Binding Nota}"/>
        </GridView>
      </ListView.View>
    </ListView>
    <StackPanel Grid.Row="3" Margin="0,14,0,0">
      <CheckBox x:Name="Restauro" IsChecked="True" Content="Criar um ponto de restauro antes"/>
      <CheckBox x:Name="Reiniciar" Content="Reiniciar o PC no fim" Margin="0,6,0,0"/>
    </StackPanel>
    <StackPanel Grid.Row="4" Margin="0,14,0,0">
      <TextBlock x:Name="Estado" TextWrapping="Wrap"/>
      <ProgressBar x:Name="Barra" IsIndeterminate="True" Height="4" Margin="0,8,0,0"/>
    </StackPanel>
    <DockPanel Grid.Row="5" Margin="0,14,0,0" LastChildFill="False">
      <Button x:Name="Atualizar" DockPanel.Dock="Left" Content="Atualizar lista" Padding="14,8"/>
      <Button x:Name="Instalar" DockPanel.Dock="Right" Content="Instalar" Padding="20,8" FontWeight="SemiBold" IsEnabled="False"/>
    </DockPanel>
  </Grid>
</Window>
'@
$janela = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($n in 'Placa', 'Atual', 'PainelModelo', 'Modelo', 'Lista', 'Restauro', 'Reiniciar', 'Estado', 'Barra', 'Atualizar', 'Instalar') {
    $ui[$n] = $janela.FindName($n)
}
$script:proc = $null
$script:modo = ''
$script:json = ''
$script:versao = ''

function Set-Ocupado([bool]$sim, [string]$texto) {
    $ui.Estado.Text = $texto
    $ui.Barra.Visibility = if ($sim) { 'Visible' } else { 'Hidden' }
    foreach ($n in 'Lista', 'Atualizar', 'Restauro', 'Reiniciar', 'Modelo') { $ui[$n].IsEnabled = -not $sim }
    Update-Botao $sim
}

function Update-Botao([bool]$ocupado) {
    $s = $ui.Lista.SelectedItem
    $ui.Instalar.Content = if ($s) { "Instalar $($s.Versao)" } else { 'Instalar' }
    $ui.Instalar.IsEnabled = (-not $ocupado) -and $s -and (-not $s.Atual)
}

function Get-ArgsBase {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$motor`"")
    # A chave só tem letras e números, por isso é segura na linha de comandos.
    if ($ui.Modelo.SelectedItem) { $a += @('-Placa', $ui.Modelo.SelectedItem.Chave) }
    return $a
}

function Start-Lista {
    $a = Get-ArgsBase
    $script:json = [IO.Path]::GetTempFileName()
    $script:modo = 'lista'
    Set-Ocupado $true 'A procurar as versões no site da AMD...'
    $script:proc = Start-Process $ps -ArgumentList ($a + @('-JsonPara', "`"$script:json`"")) -WindowStyle Hidden -PassThru
    $null = $script:proc.Handle   # sem isto, o ExitCode pode vir vazio
    $relogio.Start()
}

function Complete-Lista {
    $dados = $null
    try { $dados = Get-Content -LiteralPath $script:json -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
    Remove-Item -LiteralPath $script:json -ErrorAction SilentlyContinue
    $ui.Lista.Items.Clear()
    if (-not $dados -or $dados.Erro) {
        $ui.Atual.Text = ''
        if ($dados.Escolhas) {
            $ui.Placa.Text = 'Qual é a tua placa?'
            $ui.PainelModelo.Visibility = 'Visible'
            foreach ($e in $dados.Escolhas) { [void]$ui.Modelo.Items.Add($e) }
            Set-Ocupado $false 'Não reconheci a placa pelo nome. Escolhe-a na lista; antes de instalar, confirmo que o driver serve para ela.'
            return
        }
        $ui.Placa.Text = 'Não consegui carregar a lista'
        Set-Ocupado $false $(if ($dados.Erro) { $dados.Erro } else { 'O AmdRollback.ps1 não devolveu dados. Confirma que está na mesma pasta.' })
        return
    }
    $ui.Placa.Text = $dados.Placa
    $ui.Atual.Text = if ($dados.Versao) { "Instalado: Adrenalin $($dados.Versao) (driver $($dados.Driver))" } else { "Instalado: driver $($dados.Driver), sem versão do Adrenalin" }
    foreach ($v in $dados.Versoes) {
        $notas = @()
        if ($v.Versao -eq $dados.Versao) { $notas += 'Instalada agora' }
        elseif ($v.Versao -eq $dados.Sugerida) { $notas += 'Anterior' }
        if ($v.Usada -and $v.Versao -ne $dados.Versao) { $notas += 'já usada' }
        $linha = [pscustomobject]@{
            Versao = $v.Versao; Data = $v.Data; Tipo = $v.Tipo; Tamanho = $v.Tamanho
            Nota = $notas -join ', '; Atual = ($v.Versao -eq $dados.Versao)
        }
        [void]$ui.Lista.Items.Add($linha)
        if ($v.Versao -eq $dados.Sugerida) { $ui.Lista.SelectedItem = $linha }
    }
    Set-Ocupado $false 'Escolhe a versão que queres instalar.'
    if ($ui.Lista.SelectedItem) { $ui.Lista.ScrollIntoView($ui.Lista.SelectedItem) }
}

function Start-Instalacao {
    $s = $ui.Lista.SelectedItem
    if (-not $s) { return }
    $msg = "Instalar o Adrenalin $($s.Versao)?`n`nO ecrã vai piscar ou ficar preto durante uns momentos. Guarda o trabalho e fecha jogos e vídeos."
    if ($ui.Reiniciar.IsChecked) { $msg += "`n`nO PC reinicia 30 segundos depois de acabar." }
    if ([Windows.MessageBox]::Show($janela, $msg, 'AmdRollback', 'OKCancel', 'Warning') -ne 'OK') { return }
    try {
        $a = (Get-ArgsBase) + @('-Versao', $s.Versao, '-Sim')
        if (-not $ui.Restauro.IsChecked) { $a += '-SemPontoRestauro' }
        if ($ui.Reiniciar.IsChecked) { $a += '-Reiniciar' }
        $script:proc = Start-Process $ps -ArgumentList $a -Verb RunAs -PassThru
        $null = $script:proc.Handle
    } catch { $ui.Estado.Text = "Não começou: $($_.Exception.Message)"; return }
    $script:versao = $s.Versao
    $script:modo = 'instalar'
    Set-Ocupado $true "A descarregar e instalar o Adrenalin $($s.Versao). O progresso aparece na outra janela; não a feches."
    $relogio.Start()
}

function Complete-Instalacao {
    if ($script:proc.ExitCode -eq 0) {
        [void][Windows.MessageBox]::Show($janela, "O Adrenalin $script:versao está instalado.`n`nReinicia o PC e desliga as atualizações automáticas no AMD Software, para ele não voltar a instalar a versão nova.", 'AmdRollback', 'OK', 'Information')
        Start-Lista
        return
    }
    $erro = $null
    if (Test-Path -LiteralPath $log) {
        $erro = Get-Content -LiteralPath $log -Tail 40 | Where-Object { $_ -match '^ERRO: ' } | Select-Object -Last 1
    }
    if (-not $erro) { $erro = 'A instalação não terminou.' }
    Set-Ocupado $false "$erro`nDetalhes em: $log"
}

$relogio = New-Object Windows.Threading.DispatcherTimer
$relogio.Interval = [TimeSpan]::FromMilliseconds(300)
$relogio.Add_Tick({
    if (-not $script:proc.HasExited) { return }
    $relogio.Stop()
    if ($script:modo -eq 'lista') { Complete-Lista } else { Complete-Instalacao }
})
$ui.Lista.Add_SelectionChanged({ Update-Botao $false })
$ui.Atualizar.Add_Click({ Start-Lista })
$ui.Modelo.Add_SelectionChanged({ if ($ui.Modelo.SelectedItem) { Start-Lista } })
$ui.Instalar.Add_Click({ Start-Instalacao })
$janela.Add_ContentRendered({ Start-Lista })
$janela.Add_Closing({
    if ($script:modo -eq 'instalar' -and $script:proc -and -not $script:proc.HasExited) {
        [void][Windows.MessageBox]::Show($janela, 'Espera que a instalação termine antes de fechar.', 'AmdRollback', 'OK', 'Warning')
        $_.Cancel = $true
    }
})
[void]$janela.ShowDialog()
