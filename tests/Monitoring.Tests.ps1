## Exercise recording, monitoring and settings with invented values.
## No probes, actual notifications or real Windows changes are made.
& {
    $ErrorActionPreference = 'Stop'
    $SelfTest = $true
    $root = Join-Path $PSScriptRoot '..\lib'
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
        $second.Timestamp = $first.Timestamp.AddMinutes(2)
        Save-HistoryPoint $first $trial
        Save-HistoryPoint $second $trial
        $points = @(Read-HistoryPoints $trial 1)
        if ($points.Count -ne 2 -or $points[0].UploadMbps -ne 0 -or $null -ne $points[0].GpuPercent) {
            throw 'History failed to preserve zeros, gaps or consecutive writes.'
        }
        Save-HistoryPoint $second $trial
        $second.Timestamp = $first.Timestamp.AddDays(-8)
        Save-HistoryPoint $second $trial
        if (@(Read-HistoryPoints $trial 720).Count -lt 2) { throw 'Monthly history failed.' }
    }
    finally {
        ## Only the test-owned numeric CSV files and now-empty folders.
        $folder = Join-Path $trial 'History'
        if ([IO.Directory]::Exists($folder)) {
            foreach ($file in [IO.Directory]::GetFiles($folder, 'pulse-*.csv')) { [IO.File]::Delete($file) }
            [IO.Directory]::Delete($folder)
        }
        if ([IO.Directory]::Exists($trial)) { [IO.Directory]::Delete($trial) }
    }
    'History, alerts, security watches, USB changes, power calculation and settings passed.'
}
