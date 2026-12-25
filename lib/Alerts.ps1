## An alert is raised when a condition begins, then rearmed on recovery.
## This keeps an ongoing problem from creating a new popup every two seconds.

function Initialize-Alerts {
    $state.Alerts = [Collections.Generic.List[object]]::new()
    $state.UsbLog = [Collections.Generic.List[object]]::new()
    $state.AlertFlags = @{}
    $state.AlertPath = Join-Path $state.DataPath 'alerts.json'
    $state.NextWatch = 0
    if (!$SelfTest -and $state.Settings.Retain -and [IO.File]::Exists($state.AlertPath)) {
        try {
            ## Do not deserialize an unexpectedly large or damaged local log.
            if (([IO.FileInfo] $state.AlertPath).Length -gt 512KB) { throw 'Alert log exceeds the size limit.' }
            $saved = [IO.File]::ReadAllText($state.AlertPath) | ConvertFrom-Json
            foreach ($row in ($saved | Select-Object -First 200)) {
                $state.Alerts.Add([pscustomobject] @{
                    Time = [string] $row.Time; Source = [string] $row.Source
                    Status = [string] $row.Status; Details = [string] $row.Details
                })
            }
        }
        catch {
            Write-PulseError -Category Startup -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
            $state.StartupNotice = 'The previous alert log could not be read.'
        }
    }
}

function Set-AlertState {
    param ($Key, $Source, [bool] $Active, $Details)
    if (!$Active -and !$state.AlertFlags[$Key]) { return }
    if ($Active -and $state.AlertFlags[$Key]) { return }
    $state.AlertFlags[$Key] = $Active
    $status = if ($Active) { 'Warning' } else { 'Recovered' }
    $row = [pscustomobject] @{
        Time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        Source = $Source
        Status = $status
        Details = $Details
    }
    $state.Alerts.Insert(0, $row)
    if ($state.Alerts.Count -gt 200) { $state.Alerts.RemoveAt(200) }
    if ($Active -and $state.Settings.Notify -and $state.Tray) {
        try { $state.Tray.ShowBalloonTip(5000, "Pulse   /   $Source", $Details, 'Warning') }
        catch { Show-Notice $Details }
    }
    if ($state.View -eq 'Alerts') { Request-Table }
    if (!$SelfTest -and $state.Settings.Retain) {
        try {
            [IO.Directory]::CreateDirectory($state.DataPath) | Out-Null
            $json = ConvertTo-Json -InputObject $state.Alerts.ToArray() -Depth 3
            [IO.File]::WriteAllText($state.AlertPath, $json)
        }
        catch {
            Write-PulseError -Category History -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
            Show-Notice 'The alert is in memory. The local log could not be saved.'
        }
    }
}

## Keep the Overview warning tied to the exact drive and threshold that
## produced it. Missing readings do not prove that low space has recovered.
function Update-OverviewDiskWarning {
    param ($Drive, $Free, $Unit, $Threshold, $Timestamp)

    if (!$ui -or !$ui.DiskWarning -or !$ui.DiskWarningText) { return }
    $signature = "$Drive|$Unit|$Threshold"
    if ($state.OverviewDiskWarning -and $state.OverviewDiskWarning.Signature -ne $signature) {
        $state.OverviewDiskWarning = $null
    }
    if ($null -ne $Free) {
        if ($Free -le $Threshold) {
            $when = if ($Timestamp -is [datetime]) { $Timestamp.ToString('yyyy-MM-dd HH:mm:ss') } else { 'time unavailable' }
            $state.OverviewDiskWarning = @{
                Signature = $signature
                Detail = "Low disk space: drive $Drive has $Free$Unit free (alert at $Threshold$Unit or less). Save your work and contact IT, or use Maintenance to review space."
                Time = $when
            }
        }
        else { $state.OverviewDiskWarning = $null }
    }
    $warning = $state.OverviewDiskWarning
    if ($warning) {
        $ui.DiskWarningText.Text = if ($null -eq $Free) {
            "$($warning.Detail) Last reading: $($warning.Time); current free space is unavailable."
        }
        else { "$($warning.Detail) Reading: $($warning.Time)." }
        $ui.DiskWarning.Visibility = 'Visible'
    }
    else {
        $ui.DiskWarningText.Text = ''
        $ui.DiskWarning.Visibility = 'Collapsed'
    }
}

function Update-Thresholds {
    param ($Reading)
    $options = $state.Settings
    $now = $state.Clock.ElapsedMilliseconds
    if ($null -eq $Reading.CpuPercent -or $now - $state.LastCheck -gt 3000 * $options.Interval) {
        $state.HighSince = $null
    }
    $state.LastCheck = $now
    if ($null -ne $Reading.CpuPercent) {
        if ($Reading.CpuPercent -ge $options.CpuLimit) {
            if ($null -eq $state.HighSince) { $state.HighSince = $now }
            if (($now - $state.HighSince) -ge $options.CpuSeconds * 1000) {
                Set-AlertState 'CPU' 'CPU' $true "CPU at or above $($options.CpuLimit)% for $($options.CpuSeconds) seconds."
            }
        }
        else {
            $state.HighSince = $null
            Set-AlertState 'CPU' 'CPU' $false "CPU returned below $($options.CpuLimit)%."
        }
    }
    if ($null -ne $Reading.GpuTemp) {
        Set-AlertState 'GPU' 'GPU temperature' ($Reading.GpuTemp -ge $options.GpuLimit) "GPU $($Reading.GpuTemp) C. Threshold $($options.GpuLimit) C."
    }
    if ($null -ne $Reading.MemoryPercent) {
        Set-AlertState 'Memory' 'Memory' ($Reading.MemoryPercent -ge $options.MemoryLimit) "Memory $($Reading.MemoryPercent)% used. Threshold $($options.MemoryLimit)%."
    }
    $driveName = if ($options.WatchDrive) { $options.WatchDrive } else { $env:SystemDrive }
    $freePercent = $freeGB = $null
    if ($Reading.WatchDrive -eq $driveName) {
        $freePercent = $Reading.WatchDriveFreePercent
        $freeGB = $Reading.WatchDriveFreeGB
    }
    elseif (!$Reading.WatchDrive -and !$options.WatchDrive) {
        ## Compatibility with historical and simulated system-drive readings.
        if ($null -ne $Reading.SystemDrivePercent) {
            $freePercent = [math]::Round(100 - $Reading.SystemDrivePercent, 1)
        }
        if ($null -ne $Reading.SystemDriveTotalGB -and $null -ne $Reading.SystemDriveUsedGB) {
            $freeGB = [math]::Max(0, [math]::Round($Reading.SystemDriveTotalGB - $Reading.SystemDriveUsedGB, 2))
        }
    }
    $free = if ($options.DiskUnit -eq 'GB') { $freeGB } else { $freePercent }
    $unit = if ($options.DiskUnit -eq 'GB') { ' GB' } else { '%' }
    Update-OverviewDiskWarning $driveName $free $unit $options.DiskFree $Reading.Timestamp
    if ($null -ne $free) {
        Set-AlertState 'Disk' 'Storage' ($free -le $options.DiskFree) "Drive $driveName has $free$unit free. Threshold $($options.DiskFree)$unit."
    }
    if ($state.DriveTrend) {
        $state.DriveTrend.Text = if ($null -eq $freePercent -and $null -eq $freeGB) {
            "Drive $driveName is unavailable. Choose a ready, fixed local drive in Settings."
        }
        else {
            $prior = @($state.History | Where-Object { $_.WatchDrive -eq $driveName -and $null -ne $_.WatchDriveFreeGB } | Select-Object -First 1)
            $change = if ($prior.Count -and $null -ne $Reading.WatchDriveFreeGB -and $prior[0].Timestamp -lt $Reading.Timestamp) {
                ' Change since {0:HH:mm}: {1:+0.00;-0.00;0.00} GB free.' -f $prior[0].Timestamp, ($Reading.WatchDriveFreeGB - $prior[0].WatchDriveFreeGB)
            } else { ' Waiting for another reading to show change.' }
            $gbText = if ($null -ne $freeGB) { "$freeGB GB" } else { 'GB unavailable' }
            $percentText = if ($null -ne $freePercent) { "$freePercent%" } else { 'percentage unavailable' }
            "Drive $driveName`: $gbText free ($percentText).$change"
        }
    }
}

function Update-Watches {
    param ($Snapshot)

    $state.Watch = $Snapshot
    if ($state.View -eq 'Alerts' -and !$state.Alerts.Count) { Request-Table }
    if ($state.Settings.SecurityWatch) {
        if ($null -ne $Snapshot.FailedCount) {
            $high = $Snapshot.FailedCount -ge $state.Settings.SignInLimit
            $count = if ($Snapshot.FailedCount -ge 100) { '100+' } else { $Snapshot.FailedCount }
            Set-AlertState 'Failures' 'Failed sign-ins' $high "$count local failures logged in the last ten minutes. Review Failed sign-ins."
        }
        if ($null -ne $Snapshot.DisabledProfiles) {
            $disabled = $Snapshot.DisabledProfiles.Count -gt 0
            $text = if ($disabled) { "Windows Firewall is off for an active profile ($($Snapshot.DisabledProfiles -join ', ')). Review Firewall policy." }
                    else { 'No active Windows Firewall profile is reporting disabled.' }
            Set-AlertState 'Firewall' 'Firewall policy' $disabled $text
        }
    }
    ## Keep one alert per configured service, so one recovery never clears
    ## another service's warning. Ignore results from an old configuration.
    $configuredServices = @($state.Settings.Service -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $serviceKeys = @{}
    foreach ($name in $configuredServices) { $serviceKeys['Service:' + $name] = $true }
    foreach ($key in @($state.AlertFlags.Keys)) {
        if ($key -like 'Service:*' -and !$serviceKeys.ContainsKey($key)) { $state.AlertFlags.Remove($key) }
    }
    if ($Snapshot.Service -and $Snapshot.Service -eq $state.Settings.Service) {
        $serviceRows = if ($Snapshot.PSObject.Properties['Services']) { @($Snapshot.Services) }
                       else { @([pscustomobject] @{ Name = $Snapshot.Service; Status = $Snapshot.ServiceState }) }
        foreach ($serviceRow in $serviceRows) {
            $key = 'Service:' + $serviceRow.Name
            if (!$serviceKeys.ContainsKey($key)) { continue }
            $status = $serviceRow.Status
            if ($status -in 'Stopped','Running','Unavailable') {
                Set-AlertState $key 'Service watch' ($status -ne 'Running') "$($serviceRow.Name) is $status."
            }
        }
    }
    if ($Snapshot.CrashStatus -eq 'Available') {
        $repeats = @($Snapshot.Crashes | Where-Object { $_.Count -ge $state.Settings.CrashLimit })
        $message = if ($repeats.Count) {
            ($repeats | ForEach-Object { "$($_.Name) ($($_.Count) crashes in ten minutes)" }) -join ', '
        }
        else { 'No repeated crashes above your threshold in the last ten minutes.' }
        Set-AlertState 'Crash' 'Application crashes' ($repeats.Count -gt 0) $message
    }

    ## Use the previous complete USB snapshot as a baseline. Removing an
    ## identical-looking device is still detected by its local instance ID.
    if ($null -eq $Snapshot.Devices) { return }
    $current = @{}
    foreach ($device in $Snapshot.Devices) { $current[$device._Key] = $device }
    if ($null -ne $state.UsbBaseline) {
        foreach ($action in 'Connected','Removed') {
            $from = $current
            $other = $state.UsbBaseline
            if ($action -eq 'Removed') { $from = $state.UsbBaseline; $other = $current }
            foreach ($id in $from.Keys) {
                if ($other.ContainsKey($id)) { continue }
                $device = $from[$id]
                $state.UsbLog.Insert(0, [pscustomobject] @{
                    Time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                    Action = $action; Device = $device.Device; Class = $device.Class
                })
                if ($state.UsbLog.Count -gt 200) { $state.UsbLog.RemoveAt(200) }
                if ($state.View -eq 'UsbChanges') { Request-Table }
            }
        }
    }
    $state.UsbBaseline = $current
}

function Initialize-Desktop {
    ## NotifyIcon uses the same Windows message loop as WPF. Nothing is
    ## registered at sign-in. Closing Pulse disposes the icon and the HUD.
    if ($SelfTest) { return }
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $tray = [Windows.Forms.NotifyIcon]::new()
    $tray.Text = 'Pulse - Double-click to restore'
    $tray.Icon = [Drawing.SystemIcons]::Information
    $tray.Add_DoubleClick({ Restore-PulseWindow })
    $menu = [Windows.Forms.ContextMenuStrip]::new()
    $menu.Items.Add('Show Pulse').Add_Click({ Restore-PulseWindow })
    $menu.Items.Add('Floating monitor').Add_Click({ Switch-Hud })
    $menu.Items.Add('View alerts').Add_Click({ Restore-PulseWindow; Show-Page 'Alerts' })
    $menu.Items.Add('Exit').Add_Click({ Restore-PulseWindow; $window.Close() })
    $tray.ContextMenuStrip = $menu
    $tray.Visible = $true
    $state.Tray = $tray
}

function Restore-PulseWindow {
    $window.ShowInTaskbar = $true
    if ($window.WindowState -eq 'Minimized') { $window.WindowState = 'Normal' }
    $window.Activate() | Out-Null
}

function Switch-Hud {
    if ($state.Hud) { $state.Hud.Close(); return }
    $hud = [Windows.Window]::new()
    $hud.WindowStyle = 'ToolWindow'
    $hud.Title = 'Pulse   /   Live monitor'
    $hud.Width = 285
    $hud.Height = 178
    $hud.ShowInTaskbar = $false
    $hud.ResizeMode = 'NoResize'
    $hud.Background = $window.Resources['PanelColor']
    $hud.Topmost = $true
    $hud.Opacity = $window.Opacity
    $label = New-Label 'Waiting for readings...' 14 '#89F2D5'
    $label.FontFamily = 'Cascadia Mono, Consolas'
    $label.Margin = '14,5'
    $label.LineHeight = 23
    $hud.Content = $label
    $hud.Add_Closed({ $state.Hud = $null })
    $state.Hud = $hud
    Update-Hud
    $hud.Show()
}

function Update-Hud {
    if (!$state.Hud -or !$state.History.Count) { return }
    $sample = $state.History[-1]
    $state.Hud.Title = if ($state.Paused) { 'Pulse   /   Paused' } else { 'Pulse   /   ' + $sample.Timestamp.ToString('HH:mm:ss') }
    $state.Hud.Content.Text = @(
        ('CPU    {0,-9} RAM   {1}' -f (Format-Reading $sample.CpuPercent '%'), (Format-Reading $sample.MemoryPercent '%'))
        ('GPU    {0,-9} VRAM  {1}' -f (Format-Reading $sample.GpuPercent '%'), (Format-Reading $sample.VramPercent '%'))
        ('Temp   {0,-9} GPU   {1}' -f (Format-Reading $sample.GpuTemp ' C'), (Format-Reading $sample.GpuWatts ' W' '0'))
        ('Down   {0}' -f (Format-Reading $sample.DownloadMbps ' Mbps'))
        ('Up     {0}' -f (Format-Reading $sample.UploadMbps ' Mbps'))
    ) -join [Environment]::NewLine
}

function Switch-FullScreen {
    ## Preserve the previous size and the current monitor for F11 and Esc.
    if ($state.Full) {
        $ui.Sidebar.Visibility = 'Visible'
        $ui.RailWidth.Width = '219'
        $window.WindowState = 'Normal'
        $window.WindowStyle = 'SingleBorderWindow'
        $window.ResizeMode = 'CanResize'
        $window.WindowState = $state.PreviousMode
    }
    else {
        $state.PreviousMode = $window.WindowState
        $ui.Sidebar.Visibility = 'Collapsed'
        $ui.RailWidth.Width = '0'
        $window.WindowState = 'Normal'
        $window.WindowStyle = 'None'
        $window.ResizeMode = 'NoResize'
        $window.WindowState = 'Maximized'
    }
    $state.Full = !$state.Full
}
