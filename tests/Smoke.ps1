## Run with .\Pulse.ps1 -SelfTest. This is a read-only walkthrough.
## It never opens a Windows tool, confirms an action, or launches a GUI.
## Optional -PreviewDirectory writes screenshots containing real local data.

function Wait-ForResult {
    param ($Kind)

    $clock = [Diagnostics.Stopwatch]::StartNew()
    do {
        ## Keep the test deterministic even when the first query takes
        ## longer than the normal sampling interval.
        if ($state.Work.Sample) { $state.NextSample = [long]::MaxValue }
        Update-Console
        if (!$state.Work[$Kind]) { return }
        Start-Sleep -Milliseconds 40
    } while ($clock.Elapsed.TotalSeconds -lt 45)
    throw "$Kind did not finish within 45 seconds."
}

function Set-TestLayout {
    param ($Width = 1400, $Height = 928)

    $window.Content.Measure([Windows.Size]::new($Width, $Height))
    $window.Content.Arrange([Windows.Rect]::new(0, 0, $Width, $Height))
    $window.Content.UpdateLayout()
    ## Let WPF process deferred layout, data binding and button events.
    $window.Dispatcher.Invoke([Action] {}, [Windows.Threading.DispatcherPriority]::ContextIdle)
}

function Invoke-TestClick {
    param ($Button)

    $click = [Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent)
    $Button.RaiseEvent($click)
}

function Save-Preview {
    param ([string] $Name)

    if (!$PreviewDirectory) { return }
    $surface = $window.Content
    $bitmap = [Windows.Media.Imaging.RenderTargetBitmap]::new(
        $surface.ActualWidth, $surface.ActualHeight, 96, 96, [Windows.Media.PixelFormats]::Pbgra32
    )
    $bitmap.Render($surface)
    $encoder = [Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $file = [IO.File]::Create((Join-Path $PreviewDirectory "$Name.png"))
    try { $encoder.Save($file) }
    finally { $file.Dispose() }
}

function Invoke-PulseSelfTest {
    if ($PreviewDirectory -and !(Test-Path -LiteralPath $PreviewDirectory -PathType Container)) {
        throw 'Choose an existing directory for screenshots.'
    }
    Set-TestLayout
    Write-Output "PowerShell $($PSVersionTable.PSVersion) / $($state.Menu.Count) pages"
    for ($i = 1; $i -le 3; $i++) {
        Request-Refresh
        Wait-ForResult 'Sample'
        if ($state.SensorError) { throw $state.SensorError }
        if ($state.History.Count -ne $i) { throw "Expected $i samples, received $($state.History.Count)." }
        Start-Sleep -Milliseconds 240
    }
    Invoke-TestClick $ui.Pause
    if (!$state.Paused) { throw 'Pause did not work.' }
    if (!@($state.Connectivity.Events | Where-Object { $_.Message -match 'Monitoring paused' }).Count) { throw 'Connection timeline did not record the monitoring pause.' }
    $sample = $state.History[-1]
    foreach ($key in 'CpuPercent', 'MemoryPercent', 'GpuPercent', 'SystemDrivePercent') {
        if ($null -eq $sample.$key) { Write-Output "$key unavailable"; continue }
        if ($sample.$key -lt 0 -or $sample.$key -gt 100) { throw "Invalid $key" }
    }
    if ($ui.ActivityChart.Children.Count -lt 2) { throw 'No activity chart was drawn.' }
    Write-Output "Samples $($state.History.Count), activity chart ready"
    Set-TestLayout
    Save-Preview 'Overview'
    Invoke-TestClick $state.Menu.Performance
    if ($state.View -ne 'Performance') { throw 'Navigation click failed.' }
    Set-TestLayout
    Invoke-TestClick $ui.DetailTimePicker.Children[2]
    if ($state.Range -ne 900) { throw 'Chart range click failed.' }
    Update-Charts
    foreach ($plot in $state.Plots) {
        if (!$plot.Canvas.Children.Count) { throw 'Empty performance chart.' }
    }
    Set-TestLayout
    Save-Preview 'Performance'
    Write-Output "Core graphs $($sample.Cores.Count), network adapters $($sample.AdapterRates.Count)"
    foreach ($view in 'Sensors','Gaming','Connectivity','Maintenance','Settings','Archive') {
        Show-Page $view
        Set-TestLayout
        Update-Console
        if ($view -eq 'Sensors') {
            foreach ($mode in 'CPU cores','Thermals','Power','Hardware map','Graphics') {
                Set-SensorPanel $mode
                Set-TestLayout
                Update-Charts
                Set-TestLayout
                if ($mode -in 'CPU cores','Graphics') { Save-Preview $mode }
            }
        }
        Set-TestLayout
        if ($view -in 'Maintenance','Settings','Gaming') { Save-Preview $view }
        Set-TestLayout 1000 680
        Set-TestLayout
    }
    foreach ($name in $pages.Keys) {
        if (!$pulseLessons[$name]) { throw "Missing lesson for $name" }
        $lesson = New-LessonWindow $name
        if (!$lesson.FindName('Source').Text) { throw "Missing source for $name" }
        $lesson.Close()
    }
    Write-Output 'Custom views and lessons ready.'
    Show-Page 'Settings'
    if (!$state.Editors.WatchDrive -or !$state.Editors.DiskFree -or !$state.Editors.DiskUnit -or !$state.DriveTrend -or !$ui.DiskWarning -or !$ui.DiskWarningText) {
        throw 'Disk space alert controls are missing from Settings.'
    }
    foreach ($theme in 'Arctic', 'Matrix', 'Cyberpunk', 'Midnight') {
        $state.Editors.Theme.SelectedItem = $theme
        $state.Editors.ShowDrive.IsChecked = $theme -eq 'Midnight'
        Invoke-TestClick $state.ApplySettings
        if ($state.Settings.Theme -ne $theme) { throw "Saving theme failed. $($ui.NoticeText.Text)" }
        if ($state.Settings.ShowDrive -ne ($theme -eq 'Midnight')) { throw 'Widget update failed.' }
    }
    Update-OverviewDiskWarning 'D:' 5 '%' 10 (Get-Date)
    if ($ui.DiskWarning.Visibility -ne 'Visible') { throw 'Overview disk warning did not appear.' }
    $state.Editors.DiskUnit.SelectedItem = 'GB'
    $state.Editors.DiskFree.Text = '12.5'
    Invoke-TestClick $state.ApplySettings
    if ($state.Settings.DiskUnit -ne 'GB' -or $state.Settings.DiskFree -ne 12.5) { throw 'Saving the GB disk threshold failed.' }
    if ($ui.DiskWarning.Visibility -ne 'Collapsed') { throw 'Previous warning did not clear after a threshold change.' }
    Show-Preferences
    $reloadedDisk = ConvertTo-Preferences @{ DiskUnit = $state.Editors.DiskUnit.SelectedItem; DiskFree = $state.Editors.DiskFree.Text }
    if ($reloadedDisk.DiskUnit -ne 'GB' -or $reloadedDisk.DiskFree -ne 12.5) {
        throw 'Reloading the GB disk threshold failed.'
    }
    $state.Editors.DiskUnit.SelectedItem = 'Percent'
    $state.Editors.DiskFree.Text = '10'
    Invoke-TestClick $state.ApplySettings
    if ($state.Settings.DiskUnit -ne 'Percent' -or $state.Settings.DiskFree -ne 10) { throw 'Restoring the percentage threshold failed.' }
    $originalInterval = $state.Editors.Interval.Text
    $state.Editors.Interval.Text = '0'
    Invoke-TestClick $state.ApplySettings
    if ($ui.NoticeText.Text -notmatch 'Interval must be a whole number') { throw 'Settings validation did not explain the invalid input.' }
    $state.Editors.Interval.Text = $originalInterval
    $originalSetPreferences = (Get-Item Function:\Set-Preferences).ScriptBlock
    try {
        Set-Item Function:\Set-Preferences -Value { throw [ArgumentException]::new('PRIVATE-provider-detail') }
        Invoke-TestClick $state.ApplySettings
        if ($ui.NoticeText.Text -match 'PRIVATE-provider-detail' -or $ui.NoticeText.Text -notmatch 'could not be applied') {
            throw 'A settings provider error was exposed to the window.'
        }
    }
    finally { Set-Item Function:\Set-Preferences -Value $originalSetPreferences }
    $ui.MenuSearch.Text = 'Firewall'
    if ($state.Menu.Firewall.Visibility -ne 'Visible') { throw 'Menu search failed.' }
    $ui.MenuSearch.Clear()
    if ($state.Watch -and $null -eq $state.Watch.FailedCount) { Write-Output 'Sign-in log permissions unavailable.' }
    if ($state.History[-1].VramTotalMB -and $null -eq $state.History[-1].VramPercent) {
        throw 'The VRAM percentage is missing despite a capacity reading.'
    }

    foreach ($key in $pages.Keys) {
        if ($pages[$key].Count -lt 3) { continue }
        Show-Page $key
        Wait-ForResult 'Table'
        if ($key -eq 'Software' -and $ui.ExpectedApps.Visibility -ne 'Visible') { throw 'Expected apps control is missing.' }
        if ($key -ne 'Software' -and $ui.ExpectedApps.Visibility -ne 'Collapsed') { throw 'Expected apps control appeared on the wrong page.' }
        if ($ui.RowCount.Text -eq 'Unavailable') {
            Write-Output "$key unavailable - $($ui.EmptyTable.Text)"
            continue
        }
        Write-Output "$key - $($state.Rows.Count) rows"
        if ($key -eq 'Hardware') {
            $zones = @($state.Rows | Where-Object { $_.Category -eq 'Temperature' -and $_.Status -eq 'Reported' })
            Write-Output "Readable thermal zones - $($zones.Count)"
            $graphics = @($state.Rows | Where-Object { $_.Category -eq 'GPU sensors' })
            Write-Output "GPU sensor reports - $($graphics.Count)"
        }
        if ($key -eq 'Storage') {
            $sensors = @($state.Rows | Where-Object { $_.Kind -eq 'Disk' -and $_.Details -match '\d+ C' })
            Write-Output "Readable drive temperatures - $($sensors.Count)"
        }
        if (!$state.Rows.Count) { continue }
        if ($ui.Table.Columns.Count -ne $state.Columns.Count) { throw "$key column mismatch" }
        $ui.Table.SelectedIndex = 0
        if (!$ui.SelectionDetails.Text) { throw "$key selection failed." }
        if ($state.Columns -contains '_StartTicks') { throw 'Hidden property in table.' }
        $report = ConvertTo-ReportRow $ui.Table.SelectedItem $state.Columns
        if (!$report) { throw "$key report failed." }
        $visibleRows = @($ui.Table.Items)
        if ($visibleRows.Count -ne $state.Rows.Count) { throw "$key export size mismatch." }
        Set-TestLayout
        if ($key -in 'Processes', 'Hardware', 'Storage', 'Power', 'Services') { Save-Preview $key }
        if ($ui.Breakdown.Children.Count) {
            Invoke-TestClick $ui.Breakdown.Children[0]
            Set-RowFilter
            if (!$ui.Search.Text -or !$ui.Table.Items.Count) { throw "$key comparison bar failed." }
        }
        $ui.Search.Text = '___pulse_no_match_7ae8431___'
        Set-RowFilter
        if ($ui.Table.Items.Count -gt 0) { throw "$key filter failed." }
        $ui.Search.Clear()
        Set-RowFilter
        if ($ui.Table.Items.Count -ne $state.Rows.Count) { throw "$key filter reset failed." }
    }

    $report = ConvertTo-ReportRow ([pscustomobject] @{ Name = '=1+1'; Count = 2 }) @('Name', 'Count')
    if ($report.Name -ne "'=1+1" -or $report.Count -ne 2) { throw 'Report conversion failed.' }
    ## Change pages before the previous worker finishes. Its stale data
    ## must never populate the page the user navigated to next.
    Show-Page 'Hardware'
    Update-Console
    Show-Page 'Power'
    Wait-ForResult 'Table'
    if (!$state.Rows.Count -or $state.Columns -notcontains 'Item') { throw 'Page switch failed.' }
    $ui.Search.Text = 'Available'
    Show-Page 'Tools'
    if ($state.FilterAfter) { throw 'A search stayed active after navigation.' }
    Set-TestLayout
    Save-Preview 'Tools'
    Show-Page 'Overview'
    Switch-Monitoring
    Set-TestLayout 1000 680
    Wait-ForResult 'Sample'
    if ($state.SensorError) { throw $state.SensorError }
    Set-TestLayout 1000 680
    Save-Preview 'Compact'
    if ($PreviewDirectory) {
        ## For a visual review, collect a real live trace using the same WPF
        ## timer the desktop app uses. No example measurements are invented.
        Set-TestLayout
        Set-ChartRange 60
        $state.History.Clear()
        $state.NextSample = 0
        $timer.Start()
        $duration = [Diagnostics.Stopwatch]::StartNew()
        try {
            do {
                Start-Sleep -Milliseconds 80
                $window.Dispatcher.Invoke([Action] {}, [Windows.Threading.DispatcherPriority]::ContextIdle)
            } while ($duration.Elapsed.TotalSeconds -lt 24)
        }
        finally { $timer.Stop() }
        if ($state.History.Count -lt 9 -or $state.SensorError) { throw 'Live sampling did not advance.' }
        Set-TestLayout
        Save-Preview 'Live'
        Show-Page 'Performance'
        Set-TestLayout
        Update-Charts
        Set-TestLayout
        Save-Preview 'Performance'
    }
    Write-Output 'Read-only walkthrough complete.'
}
