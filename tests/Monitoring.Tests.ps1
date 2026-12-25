## Exercise recording, monitoring and settings with invented values.
## No probes, actual notifications or real Windows changes are made.
& {
    $ErrorActionPreference = 'Stop'
    $SelfTest = $true
    $root = Join-Path $PSScriptRoot '..\lib'
    . "$root\Logging.ps1"
    . "$root\Preferences.ps1"
    . "$root\Alerts.ps1"
    . "$root\History.ps1"
    . "$root\Sensors.ps1"
    $trial = Join-Path ([IO.Path]::GetTempPath()) ('pulse-test-' + [guid]::NewGuid().ToString('N'))
    $state = @{
        DataPath = $trial
        View = 'Overview'
        Clock = @{ ElapsedMilliseconds = 300 }
        PlanStats = @{}
    }
    Read-Preferences
    Initialize-Alerts
    $state.Settings.CpuSeconds = 2
    $first = [pscustomobject] @{
        Timestamp = (Get-Date).AddMinutes(-18)
        CpuPercent = 100; MemoryPercent = 60; GpuTemp = 75
        SystemDrivePercent = 40; GpuWatts = 150; UploadMbps = 0
        ActivePlan = 'Test'
    }
    Update-Thresholds $first
    if ($state.Alerts.Count) { throw 'CPU watch fired too soon.' }
    $state.Clock.ElapsedMilliseconds = 2500
    Update-Thresholds $first
    Update-Thresholds $first
    if ($state.Alerts.Count -ne 1) { throw 'Alert rearming failed.' }
    $second = $first.PSObject.Copy()
    $second.CpuPercent = 12
    $second.Timestamp = $first.Timestamp.AddSeconds(2)
    Update-Thresholds $second
    if ($state.Alerts[0].Status -ne 'Recovered') { throw 'No recovery after CPU load fell.' }
    Add-PlanReading $first
    Add-PlanReading $second
    if ([math]::Abs($state.PlanStats.Test.Wh - 300.0 / 3600) -gt 0.0001) { throw 'Watt-hour estimate failed.' }

    $before = [pscustomobject] @{
        DisabledProfiles = @()
        CrashStatus = 'Available'
        Crashes = @()
        Service = ''
        FailedCount = 0
        Devices = @()
    }
    Update-Watches $before
    $after = $before.PSObject.Copy()
    $after.DisabledProfiles = @('Public')
    $after.FailedCount = 12
    $after.Crashes = @([pscustomobject] @{ Name = 'Example'; Count = 4 })
    $after.Devices = @([pscustomobject] @{ _Key = 'example'; Device = 'Test'; Class = 'Audio' })
    Update-Watches $after
    if ($state.UsbLog.Count -ne 1 -or $state.Alerts.Count -ne 5) { throw 'Watch updates failed.' }
    Update-Watches $before
    if ($state.UsbLog[0].Action -ne 'Removed' -or $state.Alerts.Count -ne 8) { throw 'Watch recovery failed.' }
    $bad = $false
    try { ConvertTo-Preferences @{ Interval = 0 } | Out-Null } catch { $bad = $true }
    if (!$bad) { throw 'Invalid refresh interval accepted.' }

    try {
        $first.GpuTemp = -1.5
        $second.Timestamp = $first.Timestamp.AddMinutes(2)
        Save-HistoryPoint $first $trial
        Save-HistoryPoint $second $trial
        $points = @(Read-HistoryPoints $trial 1)
        if ($points.Count -ne 2 -or $points[0].UploadMbps -ne 0 -or $null -ne $points[0].GpuPercent) {
            throw 'History failed to preserve zeros, gaps or consecutive writes.'
        }
        if ($points[0].GpuTemp -ne -1.5) { throw 'Signed readings did not round-trip.' }
        $bad = $false
        try { Read-HistoryPoints $trial 0 | Out-Null } catch { $bad = $true }
        if (!$bad) { throw 'Invalid archive range accepted.' }
        Save-HistoryPoint $second $trial
        $second.Timestamp = $first.Timestamp.AddDays(-8)
        Save-HistoryPoint $second $trial
        if (@(Read-HistoryPoints $trial 720).Count -lt 2) { throw 'Monthly history failed.' }

        ## Oversized saved files must fall back without exposing their contents.
        [IO.File]::WriteAllText((Join-Path $trial 'preferences.json'), ('x' * 65537))
        $SelfTest = $false
        Read-Preferences
        if ($state.Settings.Interval -ne 2 -or $state.StartupNotice -match 'xxx') { throw 'Invalid settings were not handled safely.' }
        [IO.File]::WriteAllText((Join-Path $trial 'alerts.json'), ('x' * 524289))
        Initialize-Alerts
        if ($state.Alerts.Count -or $state.StartupNotice -notmatch 'could not be read') { throw 'Oversized alert log was not rejected.' }
        $SelfTest = $true
    }
    finally {
        ## Only the test-owned numeric CSV files and now-empty folders.
        $folder = Join-Path $trial 'History'
        if ([IO.Directory]::Exists($folder)) {
            foreach ($file in [IO.Directory]::GetFiles($folder, 'pulse-*.csv')) { [IO.File]::Delete($file) }
            [IO.Directory]::Delete($folder)
        }
        foreach ($name in 'preferences.json', 'alerts.json', 'errors.log') {
            $file = Join-Path $trial $name
            if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) }
        }
        if ([IO.Directory]::Exists($trial)) { [IO.Directory]::Delete($trial) }
    }
    $badDrive = $false
    try { ConvertTo-Preferences @{ WatchDrive = '..\share' } | Out-Null } catch { $badDrive = $true }
    if (!$badDrive -or (ConvertTo-Preferences @{ WatchDrive = 'd:' }).WatchDrive -ne 'D:') { throw 'Watched drive validation failed.' }
    $legacyDisk = ConvertTo-Preferences @{ DiskFree = 15 }
    if ($legacyDisk.DiskUnit -ne 'Percent' -or $legacyDisk.DiskFree -ne 15) { throw 'Existing percentage settings did not preserve their meaning.' }
    if ((ConvertTo-Preferences @{ DiskUnit = 'GB'; DiskFree = '12.5' }).DiskFree -ne 12.5) { throw 'A fractional GB threshold was not accepted.' }
    foreach ($invalid in @(
        @{ DiskUnit = 'Percent'; DiskFree = 100 }, @{ DiskUnit = 'Percent'; DiskFree = 1.5 },
        @{ DiskUnit = 'GB'; DiskFree = 0 }, @{ DiskUnit = 'GB'; DiskFree = 1000001 },
        @{ DiskUnit = 'Other'; DiskFree = 10 }
    )) {
        $bad = $false
        try { ConvertTo-Preferences $invalid | Out-Null } catch { $bad = $true }
        if (!$bad) { throw 'Invalid disk unit or threshold was accepted.' }
    }
    $state.Settings.WatchDrive = 'D:'
    $state.Settings.DiskFree = 10
    $ui = @{
        DiskWarning = [pscustomobject] @{ Visibility = 'Collapsed' }
        DiskWarningText = [pscustomobject] @{ Text = '' }
    }
    $state.DriveTrend = [pscustomobject] @{ Text = '' }
    $state.History = @([pscustomobject] @{ Timestamp = (Get-Date).AddMinutes(-5); WatchDrive = 'D:'; WatchDriveFreeGB = 20 })
    $diskReading = [pscustomobject] @{ Timestamp = Get-Date; WatchDrive = 'D:'; WatchDriveFreePercent = 5; WatchDriveFreeGB = 15 }
    Update-Thresholds $diskReading
    if (!$state.AlertFlags.Disk -or $state.DriveTrend.Text -notmatch 'D:' -or $state.DriveTrend.Text -notmatch '\-5[.,]00') {
        throw 'Selected drive alert or free-space trend failed.'
    }
    if ($ui.DiskWarning.Visibility -ne 'Visible' -or $ui.DiskWarningText.Text -notmatch 'D:.*5% free') {
        throw 'Overview did not show the selected drive percentage warning.'
    }
    $diskReading.WatchDrive = 'E:'
    Update-Thresholds $diskReading
    if ($state.DriveTrend.Text -notmatch 'unavailable') { throw 'An unrelated drive was reported as the selected drive.' }
    if ($ui.DiskWarning.Visibility -ne 'Visible' -or $ui.DiskWarningText.Text -notmatch 'Last reading:.*current free space is unavailable') {
        throw 'An unavailable reading did not retain the last known warning.'
    }
    $state.AlertFlags.Disk = $false
    $state.Settings.DiskUnit = 'GB'
    $state.Settings.DiskFree = 20
    $diskReading.WatchDrive = 'D:'
    $diskReading.WatchDriveFreePercent = 80
    $diskReading.WatchDriveFreeGB = 15
    Update-Thresholds $diskReading
    if (!$state.AlertFlags.Disk -or $state.Alerts[0].Details -notmatch '15 GB free') { throw 'GB threshold did not raise the expected alert.' }
    if ($ui.DiskWarningText.Text -notmatch 'D:.*15 GB free.*20 GB') { throw 'Overview GB warning was incorrect.' }
    $diskReading.WatchDriveFreeGB = $null
    Update-Thresholds $diskReading
    if (!$state.AlertFlags.Disk) { throw 'An unavailable GB reading cleared the alert.' }
    $diskReading.WatchDriveFreeGB = 25
    Update-Thresholds $diskReading
    if ($state.AlertFlags.Disk -or $state.Alerts[0].Status -ne 'Recovered') { throw 'GB threshold did not recover.' }
    if ($ui.DiskWarning.Visibility -ne 'Collapsed') { throw 'Overview warning did not clear on recovery.' }
    $diskReading.WatchDriveFreeGB = 20
    Update-Thresholds $diskReading
    if ($ui.DiskWarning.Visibility -ne 'Visible') { throw 'The threshold itself did not trigger the warning.' }
    $diskReading.WatchDriveFreeGB = 0
    Update-Thresholds $diskReading
    if ($ui.DiskWarning.Visibility -ne 'Visible' -or $ui.DiskWarningText.Text -notmatch '0 GB free') { throw 'Zero free space did not show a warning.' }
    $state.Settings.WatchDrive = 'E:'
    Update-Thresholds $diskReading
    if ($ui.DiskWarning.Visibility -ne 'Collapsed') { throw 'A warning for the previous drive remained after selection changed.' }
    $state.Settings.WatchDrive = ''
    $state.AlertFlags.Disk = $false
    $legacyReading = [pscustomobject] @{ Timestamp = Get-Date; SystemDriveTotalGB = 100; SystemDriveUsedGB = 85 }
    Update-Thresholds $legacyReading
    if (!$state.AlertFlags.Disk -or $state.Alerts[0].Details -notmatch '15 GB free') { throw 'System drive GB fallback required a percent reading.' }
    'History, alerts, security watches, USB changes, power calculation and settings passed.'
}
