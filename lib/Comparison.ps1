## Comparison baselines are user-selected local JSON files, never scripts.
## They contain only the fields shown in the dialog and are limited on read.
function New-ComparisonSnapshot {
    param ($Sample, $Watch, [string] $ConfiguredServices)

    if (!$Sample -or $Sample.Timestamp -isnot [datetime]) { throw 'Wait for a current reading before continuing.' }
    $free = if ($null -ne $Sample.SystemDriveTotalGB -and $null -ne $Sample.SystemDriveUsedGB) {
        [math]::Max(0, [math]::Round($Sample.SystemDriveTotalGB - $Sample.SystemDriveUsedGB, 2))
    }
    $hasServices = $null -ne $Watch -and [string] $Watch.Service -eq [string] $ConfiguredServices
    $services = @()
    if ($hasServices) {
        $services = @(foreach ($item in @($Watch.Services)) {
            if ($item -and $item.Name) { [pscustomobject] @{ Name = [string] $item.Name; Status = [string] $item.Status } }
        })
    }
    [pscustomobject] @{
        Schema = 1
        Timestamp = $Sample.Timestamp.ToString('o')
        Computer = [string] $Sample.ComputerName
        SystemDrive = [string] $Sample.SystemDrive
        FreeGB = $free
        MemoryPercent = $Sample.MemoryPercent
        Connectivity = if ($Watch -and $Watch.Connectivity) { [string] $Watch.Connectivity } else { 'Unavailable' }
        ServicesAvailable = [bool] $hasServices
        Services = $services
    }
}

## Reject malformed or unexpectedly large baseline values before displaying
## them. Unknown measurements remain null and are never treated as zero.
function Assert-ComparisonSnapshot {
    param ($Snapshot)
    if (!$Snapshot -or $Snapshot.Schema -ne 1) { throw 'This is not a supported Pulse baseline.' }
    $parsedTime = [datetime]::MinValue
    $timestampText = [string] $Snapshot.Timestamp
    if ($timestampText.Length -gt 64 -or $timestampText -match '[\x00-\x1f\x7f]' -or
        ![datetime]::TryParse($timestampText, [ref] $parsedTime)) { throw 'The baseline timestamp is invalid.' }
    foreach ($name in 'Computer', 'SystemDrive', 'Connectivity') {
        $value = [string] $Snapshot.$name
        if ($value.Length -gt 253 -or $value -match '[\x00-\x1f\x7f]') { throw 'A baseline field is invalid.' }
    }
    foreach ($name in 'FreeGB', 'MemoryPercent') {
        $value = $Snapshot.$name
        if ($null -eq $value) { continue }
        if ($value -isnot [ValueType] -or $value -is [bool]) { throw 'A baseline measurement is invalid.' }
        $number = [double] $value
        if ([double]::IsNaN($number) -or [double]::IsInfinity($number) -or $number -lt 0 -or $number -gt 1000000000) {
            throw 'A baseline measurement is invalid.'
        }
        if ($name -eq 'MemoryPercent' -and $number -gt 100) { throw 'A baseline memory percentage is invalid.' }
    }
    if ($Snapshot.ServicesAvailable -isnot [bool]) { throw 'The baseline service status is invalid.' }
    $services = @($Snapshot.Services | Where-Object { $null -ne $_ })
    if ($services.Count -gt 10) { throw 'The baseline contains too many services.' }
    foreach ($service in $services) {
        if (!$service.Name -or ([string] $service.Name).Length -gt 128 -or [string] $service.Name -match '[\x00-\x1f\x7f]' -or
            ([string] $service.Status).Length -gt 40 -or [string] $service.Status -match '[\x00-\x1f\x7f]') {
            throw 'A baseline service is invalid.'
        }
    }
}

function Get-SnapshotComparisonText {
    param ($Baseline, $Current)
    Assert-ComparisonSnapshot $Baseline
    Assert-ComparisonSnapshot $Current
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add('Baseline: ' + $Baseline.Timestamp)
    $lines.Add('Latest:   ' + $Current.Timestamp)
    $lines.Add('')
    if (!$Baseline.Computer -or !$Current.Computer -or $Baseline.Computer -ne $Current.Computer) {
        $lines.Add('Computer names differ or are unavailable. Compare readings from the same computer.')
        return $lines -join [Environment]::NewLine
    }
    $lines.Add('Computer: ' + $Current.Computer)
    if ($Baseline.SystemDrive -and $Baseline.SystemDrive -eq $Current.SystemDrive -and $null -ne $Baseline.FreeGB -and $null -ne $Current.FreeGB) {
        $change = [double] $Current.FreeGB - [double] $Baseline.FreeGB
        $lines.Add(('System drive {0} free: {1:0.##} to {2:0.##} GB (change {3:+0.##;-0.##;0} GB)' -f $Current.SystemDrive, $Baseline.FreeGB, $Current.FreeGB, $change))
    }
    else { $lines.Add('System drive: unavailable or drive changed; no space comparison.') }
    if ($null -ne $Baseline.MemoryPercent -and $null -ne $Current.MemoryPercent) {
        $change = [double] $Current.MemoryPercent - [double] $Baseline.MemoryPercent
        $lines.Add(('Memory used: {0:0.#}% to {1:0.#}% (change {2:+0.#;-0.#;0} percentage points)' -f $Baseline.MemoryPercent, $Current.MemoryPercent, $change))
    }
    else { $lines.Add('Memory used: unavailable in one or both readings.') }
    $lines.Add(('Windows network status: {0} to {1}' -f $Baseline.Connectivity, $Current.Connectivity))
    if (!$Baseline.ServicesAvailable -or !$Current.ServicesAvailable) {
        $lines.Add('Watched services: unavailable in one or both readings.')
    }
    else {
        $before = @{}; $after = @{}
        foreach ($service in @($Baseline.Services)) { if ($service) { $before[[string] $service.Name] = [string] $service.Status } }
        foreach ($service in @($Current.Services)) { if ($service) { $after[[string] $service.Name] = [string] $service.Status } }
        $names = @(@($before.Keys) + @($after.Keys) | Sort-Object -Unique)
        if (!$names.Count) { $lines.Add('Watched services: none configured.') }
        foreach ($name in $names) {
            $old = if ($before.ContainsKey($name)) { $before[$name] } else { 'Not configured' }
            $new = if ($after.ContainsKey($name)) { $after[$name] } else { 'Not configured' }
            $lines.Add(('Service {0}: {1} to {2}' -f $name, $old, $new))
        }
    }
    $lines.Add('')
    $lines.Add('Readings are snapshots and can change with workload. Network and service values are the latest background checks and may be older.')
    return $lines -join [Environment]::NewLine
}

function Get-CurrentComparisonSnapshot {
    $sample = if ($state.History.Count) { $state.History[-1] } else { $null }
    $snapshot = New-ComparisonSnapshot $sample $state.Watch $state.Settings.Service
    Assert-ComparisonSnapshot $snapshot
    return $snapshot
}

function Show-SnapshotComparison {
    param ($Owner)
    try {
        $dialog = Import-Layout 'Comparison'
        $dialog.Resources.MergedDictionaries.Add($window.Resources)
        $dialog.Owner = if ($Owner) { $Owner } else { $window }
        $dialog.Height = [math]::Max($dialog.MinHeight, [math]::Min($dialog.Height, [Windows.SystemParameters]::WorkArea.Height - 20))
        $result = $dialog.FindName('Results')
        $status = $dialog.FindName('Status')
        $compare = {
            try {
                $result.Text = Get-SnapshotComparisonText $dialog.Tag (Get-CurrentComparisonSnapshot)
                $status.Text = 'Comparison uses the latest readings already collected by Pulse.'
            }
            catch { $status.Text = 'Could not compare. Wait for a reading and open a valid Pulse baseline.' }
        }
        $dialog.FindName('SaveBaseline').Add_Click({
            try {
                $snapshot = Get-CurrentComparisonSnapshot
                $save = [Microsoft.Win32.SaveFileDialog]::new()
                $save.Title = 'Save Pulse baseline'
                $save.FileName = 'Pulse-Baseline-{0:yyyyMMdd-HHmmss}.json' -f (Get-Date)
                $save.Filter = 'Pulse baseline (*.json)|*.json'
                $save.DefaultExt = '.json'
                $save.OverwritePrompt = $true
                if ($save.ShowDialog($dialog)) {
                    [IO.File]::WriteAllText($save.FileName, (ConvertTo-Json -InputObject $snapshot -Depth 5), [Text.Encoding]::UTF8)
                    $dialog.Tag = $snapshot
                    $dialog.FindName('Refresh').IsEnabled = $true
                    & $compare
                    $status.Text = 'Baseline saved. Open it later to compare with new readings.'
                }
            }
            catch { $status.Text = 'Could not save a baseline. Wait for a reading and check the destination.' }
        })
        $dialog.FindName('OpenBaseline').Add_Click({
            try {
                $open = [Microsoft.Win32.OpenFileDialog]::new()
                $open.Title = 'Open Pulse baseline'
                $open.Filter = 'Pulse baseline (*.json)|*.json'
                if ($open.ShowDialog($dialog)) {
                    if (([IO.FileInfo] $open.FileName).Length -gt 65536) { throw 'Baseline too large.' }
                    $baseline = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($open.FileName))
                    Assert-ComparisonSnapshot $baseline
                    $dialog.Tag = $baseline
                    $dialog.FindName('Refresh').IsEnabled = $true
                    & $compare
                }
            }
            catch { $status.Text = 'Could not open the baseline. Choose a valid Pulse baseline file.' }
        })
        $dialog.FindName('Refresh').Add_Click($compare)
        $dialog.ShowDialog() | Out-Null
    }
    catch {
        Write-PulseError -Category Interface -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
        Show-Notice 'Could not open snapshot comparison. Check the Pulse files and try again.'
    }
}
