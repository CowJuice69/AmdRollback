# AmdRollback window: lists the available versions and calls AmdRollback.ps1 to install the chosen one.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$engine = Join-Path $PSScriptRoot 'AmdRollback.ps1'
$log = Join-Path $PSScriptRoot 'AmdRollback.log'
$updateFile = Join-Path $PSScriptRoot 'UpdateCheck.ps1'
. $updateFile
$script:updateDisabled = @('1', 'true', 'yes') -contains ([string]$env:AMDROLLBACK_NO_UPDATE_CHECK).Trim().ToLowerInvariant()

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AmdRollback" Width="620" Height="640" MinWidth="520" MinHeight="480"
        WindowStartupLocation="CenterScreen" Background="#FFF6F6F7" FontFamily="Segoe UI" FontSize="14">
  <Grid Margin="20">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>
    <StackPanel Grid.Row="0" Margin="0,0,0,14">
      <TextBlock x:Name="GpuName" Text="Identifying the GPU..." FontSize="22" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock x:Name="Current" Foreground="#FF555555" Margin="0,4,0,0" TextWrapping="Wrap"/>
    </StackPanel>
    <StackPanel x:Name="ModelPanel" Grid.Row="1" Visibility="Collapsed" Margin="0,0,0,12">
      <TextBlock TextWrapping="Wrap" Text="Choose your graphics card or, for integrated graphics, your processor:"/>
      <ComboBox x:Name="Model" Margin="0,6,0,0" Padding="6" DisplayMemberPath="Title" IsTextSearchEnabled="True" MaxDropDownHeight="320" AutomationProperties.Name="Graphics card or processor model"/>
    </StackPanel>
    <ListView x:Name="Versions" Grid.Row="2" SelectionMode="Single" AutomationProperties.Name="Driver versions">
      <ListView.View>
        <GridView>
          <GridViewColumn Header="Version" Width="95" DisplayMemberBinding="{Binding Version}"/>
          <GridViewColumn Header="Date" Width="105" DisplayMemberBinding="{Binding Date}"/>
          <GridViewColumn Header="Type" Width="85" DisplayMemberBinding="{Binding Type}"/>
          <GridViewColumn Header="Size" Width="80" DisplayMemberBinding="{Binding Size}"/>
          <GridViewColumn Header="Notes" Width="165" DisplayMemberBinding="{Binding Note}"/>
        </GridView>
      </ListView.View>
    </ListView>
    <StackPanel Grid.Row="3" Margin="0,14,0,0">
      <CheckBox x:Name="RestorePoint" IsChecked="True" Content="Create a restore point first"/>
      <CheckBox x:Name="Restart" Content="Restart the PC when done" Margin="0,6,0,0"/>
    </StackPanel>
    <StackPanel Grid.Row="4" Margin="0,14,0,0">
      <TextBlock x:Name="Status" TextWrapping="Wrap"/>
      <ProgressBar x:Name="Bar" IsIndeterminate="True" Height="4" Margin="0,8,0,0"/>
    </StackPanel>
    <StackPanel x:Name="UpdatePanel" Grid.Row="5" Orientation="Horizontal" Margin="0,8,0,0" Visibility="Collapsed">
      <TextBlock x:Name="UpdateText" Foreground="#FF777777" FontSize="12" VerticalAlignment="Center"/>
      <Button x:Name="UpdateLink" Content="View release" Margin="8,0,0,0" Padding="0" BorderThickness="0" Background="Transparent" Foreground="#FF0B5CAD" FontSize="12" Cursor="Hand" VerticalAlignment="Center"/>
    </StackPanel>
    <DockPanel Grid.Row="6" Margin="0,14,0,0" LastChildFill="False">
      <Button x:Name="Refresh" DockPanel.Dock="Left" Content="Refresh list" Padding="14,8"/>
      <Button x:Name="Cancel" DockPanel.Dock="Left" Content="Cancel download" Padding="14,8" Margin="8,0,0,0" Visibility="Collapsed"/>
      <Button x:Name="Install" DockPanel.Dock="Right" Content="Install" Padding="20,8" FontWeight="SemiBold" IsEnabled="False"/>
    </DockPanel>
  </Grid>
</Window>
'@
$window = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($n in 'GpuName', 'Current', 'ModelPanel', 'Model', 'Versions', 'RestorePoint', 'Restart', 'Status', 'Bar', 'Refresh', 'Cancel', 'Install', 'UpdatePanel', 'UpdateText', 'UpdateLink') {
    $ui[$n] = $window.FindName($n)
}
$script:proc = $null
$script:mode = ''
$script:json = ''
$script:chosen = ''
$script:statusFile = ''
$script:updateRunning = $false
$script:updatePending = $false
$script:updatePowerShell = $null
$script:updateAsync = $null
$script:updateUrl = ''

function Update-InstallButton([bool]$busy) {
    $s = $ui.Versions.SelectedItem
    $ui.Install.Content = if ($s) { "Install $($s.Version)" } else { 'Install' }
    $ui.Install.IsEnabled = (-not $busy) -and $s -and (-not $s.IsCurrent)
}

function Set-Busy([bool]$busy, [string]$text) {
    $ui.Status.Text = $text
    $ui.Bar.Visibility = if ($busy) { 'Visible' } else { 'Hidden' }
    $ui.Bar.IsIndeterminate = $true
    $ui.Cancel.Visibility = 'Collapsed'
    foreach ($n in 'Versions', 'Refresh', 'RestorePoint', 'Restart', 'Model') { $ui[$n].IsEnabled = -not $busy }
    Update-InstallButton $busy
}

function Get-BaseArgs {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$engine`"")
    # The key only has letters and digits, so it is safe on the command line.
    if ($ui.Model.SelectedItem) { $a += @('-Gpu', $ui.Model.SelectedItem.Key) }
    return $a
}

function Start-Listing {
    $a = Get-BaseArgs
    $script:json = [IO.Path]::GetTempFileName()
    $script:mode = 'list'
    Set-Busy $true "Looking up versions on AMD's website..."
    $script:proc = Start-Process $ps -ArgumentList ($a + @('-JsonTo', "`"$script:json`"")) -WindowStyle Hidden -PassThru
    $null = $script:proc.Handle   # without this, ExitCode may be empty
    $timer.Start()
}

function Complete-Listing {
    $data = $null
    try { $data = Get-Content -LiteralPath $script:json -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
    Remove-Item -LiteralPath $script:json -ErrorAction SilentlyContinue
    $ui.Versions.Items.Clear()
    if (-not $data -or $data.Error) {
        $ui.Current.Text = ''
        if ($data.Choices) {
            $ui.GpuName.Text = 'Which GPU do you have?'
            $ui.ModelPanel.Visibility = 'Visible'
            $ui.Model.Items.Clear()
            foreach ($c in $data.Choices) { [void]$ui.Model.Items.Add($c) }
            Set-Busy $false 'The GPU was not recognized by name. Choose it from the list; the driver is checked against your hardware before installing.'
            return
        }
        $ui.GpuName.Text = 'Could not load the list'
        Set-Busy $false $(if ($data.Error) { $data.Error } else { 'AmdRollback.ps1 returned no data. Make sure it is in the same folder.' })
        return
    }
    $ui.GpuName.Text = $data.Gpu
    $ui.Current.Text = if ($data.Version) { "Installed: Adrenalin $($data.Version) (driver $($data.Driver))" } else { "Installed: driver $($data.Driver), unknown Adrenalin version" }
    foreach ($v in $data.Versions) {
        $isCurrent = $v.Version -eq $data.Version
        $notes = @()
        if ($isCurrent) { $notes += 'Installed now' }
        elseif ($v.Version -eq $data.Suggested) { $notes += 'Previous' }
        if ($v.Used -and -not $isCurrent) { $notes += 'Used before' }
        $row = [pscustomobject]@{
            Version = $v.Version; Date = $v.Date; Type = $v.Type; Size = $v.Size
            Note = $notes -join ', '; IsCurrent = $isCurrent
        }
        [void]$ui.Versions.Items.Add($row)
        if ($v.Version -eq $data.Suggested) { $ui.Versions.SelectedItem = $row }
    }
    Set-Busy $false 'Choose the version you want to install.'
    if ($ui.Versions.SelectedItem) { $ui.Versions.ScrollIntoView($ui.Versions.SelectedItem) }
}

function Update-Progress {
    $s = ''
    try { $s = [IO.File]::ReadAllText($script:statusFile) } catch { return }
    if ($s -notmatch '^(-?\d+)\|(.+)$') { return }
    $percent = [int]$Matches[1]
    $ui.Status.Text = $Matches[2]
    $ui.Bar.IsIndeterminate = $percent -lt 0
    if ($percent -ge 0) { $ui.Bar.Value = $percent }
    # Only a download can be stopped safely; an installation cannot.
    $canCancel = $percent -ge 0 -and -not (Test-Path -LiteralPath "$script:statusFile.cancel")
    $ui.Cancel.Visibility = if ($canCancel) { 'Visible' } else { 'Collapsed' }
}

function Start-UpdateCheck {
    if ($script:updateDisabled -or $script:updateRunning -or $script:updatePending) { return }
    $script:updateRunning = $true
    try {
        $psUpdate = [powershell]::Create()
        [void]$psUpdate.AddScript({
            param($file)
            try { . $file; return (Get-AmdRollbackUpdate) } catch { return $null }
        }).AddArgument($updateFile)
        $script:updatePowerShell = $psUpdate
        $script:updateAsync = $psUpdate.BeginInvoke()
        $updateTimer.Start()
    } catch {
        $script:updateRunning = $false
        $script:updatePowerShell = $null
        $script:updateAsync = $null
    }
}

function Complete-UpdateCheck {
    $psUpdate = $script:updatePowerShell
    $result = $null
    try {
        if ($psUpdate -and $script:updateAsync) {
            $output = @($psUpdate.EndInvoke($script:updateAsync))
            if ($output.Count -gt 0) { $result = $output[0] }
        }
    } catch { $result = $null }
    finally {
        if ($psUpdate) { $psUpdate.Dispose() }
        $script:updatePowerShell = $null
        $script:updateAsync = $null
        $script:updateRunning = $false
        $updateTimer.Stop()
    }
    if ($null -ne $result -and $result.Url -is [string] -and $result.Url -match '^https://github\.com/CowJuice69/AmdRollback/releases/tag/[0-9A-Za-z.+-]+$') {
        $script:updateUrl = $result.Url
        $ui.UpdateText.Text = "New version available: $($result.Label) (you have $AmdRollbackVersion)"
        $ui.UpdatePanel.Visibility = 'Visible'
    }
    if ($script:updatePending) {
        $script:updatePending = $false
        Start-Install
    }
}

function Start-Install {
    # Never run the rollback while the background update check is still active.
    if ($script:updateRunning) {
        $script:updatePending = $true
        $ui.Status.Text = 'Waiting for the update check to finish before starting...'
        return
    }
    $s = $ui.Versions.SelectedItem
    if (-not $s) { return }
    $msg = "Install Adrenalin $($s.Version)?`n`nThe screen will flicker or go black for a moment. Save your work and close games and videos."
    if ($ui.Restart.IsChecked) { $msg += "`n`nThe PC restarts 30 seconds after it finishes." }
    if ([Windows.MessageBox]::Show($window, $msg, 'AmdRollback', 'OKCancel', 'Warning') -ne 'OK') { return }
    try {
        $script:statusFile = [IO.Path]::GetTempFileName()
        $a = (Get-BaseArgs) + @('-Version', $s.Version, '-Yes', '-StatusTo', "`"$script:statusFile`"")
        if (-not $ui.RestorePoint.IsChecked) { $a += '-NoRestorePoint' }
        if ($ui.Restart.IsChecked) { $a += '-Restart' }
        $script:proc = Start-Process $ps -ArgumentList $a -Verb RunAs -WindowStyle Hidden -PassThru
        $null = $script:proc.Handle
    } catch { $ui.Status.Text = "Could not start: $($_.Exception.Message)"; return }
    $script:chosen = $s.Version
    $script:mode = 'install'
    Set-Busy $true "Preparing Adrenalin $($s.Version)..."
    $timer.Start()
}

function Complete-Install {
    Remove-Item -LiteralPath $script:statusFile, "$script:statusFile.cancel" -ErrorAction SilentlyContinue
    if ($script:proc.ExitCode -eq 0) {
        [void][Windows.MessageBox]::Show($window, "Adrenalin $script:chosen is installed.`n`nRestart the PC and turn off automatic updates in AMD Software so it does not install the newer version again.", 'AmdRollback', 'OK', 'Information')
        $window.Close()
        return
    }
    $err = $null
    if (Test-Path -LiteralPath $log) {
        $err = Get-Content -LiteralPath $log -Tail 40 | Where-Object { $_ -match '^ERROR: ' } | Select-Object -Last 1
    }
    if (-not $err) { $err = 'The installation did not finish.' }
    if ($err -match '^ERROR: (Canceled\..*)') { Set-Busy $false $Matches[1]; return }
    Set-Busy $false "$err`nDetails: $log"
}

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(300)
$timer.Add_Tick({
    if (-not $script:proc.HasExited) {
        if ($script:mode -eq 'install') { Update-Progress }
        return
    }
    $timer.Stop()
    if ($script:mode -eq 'list') { Complete-Listing } else { Complete-Install }
})
$updateTimer = New-Object Windows.Threading.DispatcherTimer
$updateTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$updateTimer.Add_Tick({ Complete-UpdateCheck })
$ui.UpdateLink.Add_Click({
    if (-not $script:updateUrl) { return }
    $windowsDir = [Environment]::GetFolderPath('Windows')
    if (-not $windowsDir) { return }
    $explorer = Join-Path $windowsDir 'explorer.exe'
    if (-not (Test-Path -LiteralPath $explorer -PathType Leaf)) { return }
    try { Start-Process -FilePath $explorer -ArgumentList $script:updateUrl | Out-Null } catch { }
})
$ui.Versions.Add_SelectionChanged({ Update-InstallButton $false })
$ui.Refresh.Add_Click({ Start-Listing })
$ui.Model.Add_SelectionChanged({ if ($ui.Model.SelectedItem) { Start-Listing } })
$ui.Install.Add_Click({ Start-Install })
$ui.Cancel.Add_Click({
    [IO.File]::WriteAllText("$script:statusFile.cancel", '')
    $ui.Cancel.Visibility = 'Collapsed'
})
$window.Add_ContentRendered({ Start-Listing; Start-UpdateCheck })
$window.Add_Closing({
    if ($script:mode -eq 'install' -and $script:proc -and -not $script:proc.HasExited) {
        [void][Windows.MessageBox]::Show($window, 'Wait for the installation to finish before closing.', 'AmdRollback', 'OK', 'Warning')
        $_.Cancel = $true
    }
})
[void]$window.ShowDialog()
