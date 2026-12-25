## PowerShell runspaces are separate work areas with their own variables.
## One worker samples counters, another loads snapshots, and a third handles
## confirmed actions. Only the main thread ever changes the window.

$sampleScript = {
    param ($Root, $Reset, $ExtraSensors, $WatchDrive)

    $ErrorActionPreference = 'Stop'
    if (!$global:PulseSensorsLoaded) {
        . (Join-Path $Root 'lib\Telemetry.ps1')
        $global:PulseSensorsLoaded = $true
    }
    ## A pause must not average minutes of earlier activity into a fresh rate.
    if ($Reset) { $script:SensorState.Previous = $null }
    [pscustomobject] @{
        Reading = Get-SystemSample -ExtraSensors $ExtraSensors -WatchDrive $WatchDrive
        Leaders = @(Get-TopProcesses)
    }
}

$archiveScript = {
    param ($Root, $Directory, $Hours, $Drive)
    $ErrorActionPreference = 'Stop'
    . (Join-Path $Root 'lib\History.ps1')
    [pscustomobject] @{
        Measurements = @(Read-HistoryPoints $Directory $Hours)
        DrivePoints = @(Read-DriveHistoryPoints $Directory $Hours $Drive)
        Drive = $Drive
    }
}

$watchScript = {
    param ($Root, $Service, $SecurityWatch)
    $ErrorActionPreference = 'Stop'
    . (Join-Path $Root 'lib\Administration.ps1')
    Get-WatchSnapshot $Service $SecurityWatch
}

$tableScript = {
    param ($Root, $View, $Group, $Reading, $Settings)

    $ErrorActionPreference = 'Stop'
    if ($Group -eq 'Defense') {
        . (Join-Path $Root 'lib\NetworkDefense.ps1')
        Get-DefenseRows -View $View
    }
    elseif ($Group -eq 'Admin') {
        . (Join-Path $Root 'lib\Inventory.ps1')
        . (Join-Path $Root 'lib\Administration.ps1')
        Get-AdminRows -View $View -Reading $Reading -Settings $Settings
    }
    elseif ($View -in 'Processes', 'Services', 'Tasks') {
        . (Join-Path $Root 'lib\Operations.ps1')
        Get-OperationRows -View $View
    }
    else {
        . (Join-Path $Root 'lib\Inventory.ps1')
        Get-InventoryRows -View $View
    }
}

$operationScript = {
    param ($Root, $Action, $Row)

    $ErrorActionPreference = 'Stop'
    . (Join-Path $Root 'lib\Inventory.ps1')
    . (Join-Path $Root 'lib\Operations.ps1')
    Invoke-LocalOperation -Action $Action -Row $Row -Confirmed
}

$neighborScript = {
    param ($Root)
    $ErrorActionPreference = 'Stop'
    . (Join-Path $Root 'lib\NetworkDefense.ps1')
    Get-LocalNeighborRows
}

$traceScript = {
    param ([string] $Destination)

    ## The caller accepts one DNS name or IP. Keep the executable fixed and
    ## avoid a shell so the destination remains a single argument.
    $address = $null
    $label = '[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?'
    if (![Net.IPAddress]::TryParse($Destination, [ref] $address) -and
        ($Destination.Length -gt 253 -or $Destination -notmatch "^$label(?:\.$label)*\.?$")) {
        throw 'Enter one DNS name or IP address.'
    }

    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = Join-Path ([Environment]::SystemDirectory) 'tracert.exe'
    $start.Arguments = "-d -h 12 -w 800 $Destination"
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $start
    try {
        if (!$process.Start()) { throw 'Windows could not start tracert.exe.' }
        $outputTask = $process.StandardOutput.ReadToEndAsync()
        $errorTask = $process.StandardError.ReadToEndAsync()
        if (!$process.WaitForExit(15000)) {
            $process.Kill()
            throw 'Trace route stopped after 15 seconds. Try again or use a different destination.'
        }
        $process.WaitForExit()
        $output = $outputTask.GetAwaiter().GetResult()
        $errorOutput = $errorTask.GetAwaiter().GetResult()
        if (!$output.Trim() -and $errorOutput.Trim()) { return $errorOutput.Trim() }
        return $output.Trim()
    }
    finally {
        ## Stop an in-flight trace if its runspace is stopped on shutdown.
        try { if (!$process.HasExited) { $process.Kill() } }
        catch { }
        $process.Dispose()
    }
}

function Start-Work {
    param ($Kind, [scriptblock] $Code, [object[]] $Arguments, $View)

    if ($state.Work[$Kind]) { return }

    ## Reuse the worker so the previous counter values survive between ticks.
    ## Pass data as arguments, never as executable PowerShell text.
    if (!$state.Workers[$Kind]) {
        $worker = [PowerShell]::Create()
        $worker.Runspace = [RunspaceFactory]::CreateRunspace()
        $worker.Runspace.Open()
        $state.Workers[$Kind] = $worker
    }
    $worker = $state.Workers[$Kind]
    $worker.Commands.Clear()
    $worker.Streams.ClearStreams()
    $worker.AddScript($Code.ToString(), $false) | Out-Null
    foreach ($argument in $Arguments) { $worker.AddArgument($argument) | Out-Null }

    $state.Work[$Kind] = @{
        Handle = $worker.BeginInvoke()
        View   = $View
    }
}

function Update-LiveStatus {
    $color = '#4DE3BA'
    $text = 'Live'
    $tip = "Live readings refresh about every $($state.Settings.Interval) seconds."
    if ($state.View -in 'Tools','Settings','Maintenance') {
        $text = 'Local tools'
    }
    elseif ($state.View -notin $liveViews) {
        $text = 'Snapshot'
        $color = '#91BFFF'
        $tip = 'This list is a snapshot. Press F5 for fresh data.'
    }
    elseif ($state.Paused) {
        $text = 'Paused'
        $color = '#FFC478'
    }
    elseif ($state.SensorError) {
        $text = 'Retrying'
        $color = '#FFC478'
        $tip = $state.SensorError
    }
    elseif (!$state.History.Count) {
        $text = 'Starting'
    }
    $ui.LiveStatus.Text = $text
    $ui.LiveStatus.ToolTip = $tip
    $ui.LiveStatus.Foreground = $ui.LiveDot.Fill = $color
}

## Keep the two independent archives from blocking each other if one fails.
function Save-ReadingHistories {
    param ($Reading)

    $saved = $false
    $failed = $false
    foreach ($archive in 'Measurements', 'Drive') {
        try {
            if ($archive -eq 'Measurements') { Save-HistoryPoint $Reading $state.DataPath }
            else { Save-DriveHistoryPoint $Reading $state.DataPath }
            $saved = $true
        }
        catch {
            $failed = $true
            Write-PulseError -Category History -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
        }
    }
    if ($failed) { Show-Notice 'Could not save some local history. Check that Pulse can write to its data folder.' }
    if ($saved -and $state.View -eq 'Archive') { Request-Archive }
}

function Add-Reading {
    param ($Result)

    $reading = $Result.Reading
    if (!$reading.Timestamp) { throw 'No reading was returned by the sensor worker.' }
    if ($state.SensorError -and $ui.NoticeText.Text -like 'Reading counters failed.*') { $ui.Notice.Visibility = 'Collapsed' }
    $state.SensorError = $null

    ## Store at most 15 minutes. Discard old history after a clock reversal
    ## so the chart always runs forward and hover searches stay ordered.
    $history = $state.History
    if ($history.Count -and $reading.Timestamp -lt $history[-1].Timestamp) {
        $history.Clear()
    }
    $history.Add($reading)
    $cutoff = $reading.Timestamp.AddMinutes(-15)
    while ($history.Count -and $history[0].Timestamp -lt $cutoff) {
        $history.RemoveAt(0)
    }

    $ui.Machine.Text = "$($reading.ComputerName)    /    $($reading.OsName)"
    if ($null -ne $reading.BatteryPercent) {
        $ui.Machine.Text += "    /    Battery $($reading.BatteryPercent)%"
    }
    if ($state.View -in $liveViews) { $ui.Export.IsEnabled = $true }
    Update-Summary $reading $Result.Leaders
    Update-LiveStatus
    Update-Hud
    Add-PlanReading $reading
    Update-Gaming -Reading $reading
    Update-Thresholds $reading
    $now = $state.Clock.ElapsedMilliseconds
    if (!$SelfTest -and $state.Settings.Retain -and $now -ge $state.NextSave) {
        $state.NextSave = $now + 60000
        Save-ReadingHistories $reading
    }
    $state.Redraw = $true
}

function Receive-Work {
    param ($Kind)

    $pending = $state.Work[$Kind]
    if (!$pending -or !$pending.Handle.IsCompleted) { return }

    $worker = $state.Workers[$Kind]
    $state.Work.Remove($Kind)
    $stale = $pending.View -ne $state.View -or $state.TableRequest
    try {
        $results = $worker.EndInvoke($pending.Handle)
        switch ($Kind) {
            'Watch' { Update-Watches $results[0] }
            'Archive' {
                if (!$state.ArchivePending) {
                    $state.ArchiveData = [object[]] $results[0].Measurements
                    $state.DriveArchiveData = [object[]] $results[0].DrivePoints
                    if ($state.View -eq 'Archive') {
                        $ui.Export.IsEnabled = $state.ArchiveData.Count -gt 0
                        $state.Redraw = $true
                    }
                }
            }
            'Sample' {
                if (!$pending.Discard) { Add-Reading $results[0] }
            }
            'Table' {
                ## If the user changed pages during the query, ignore the
                ## result and let the next request run in this worker.
                if (!$stale) { Show-Table -Rows ([object[]] $results) }
            }
            'Trace' {
                if (!$stale) { Complete-TraceRoute ($results -join "`r`n") }
                else { $state.Connectivity.TraceBusy = $false }
            }
            'Neighbors' {
                if ($state.View -eq 'Connectivity') { Complete-LocalNeighbors ([object[]] $results) }
                else { $state.Connectivity.NeighborBusy = $false }
            }
            'Operation' {
                Show-Notice ($results -join ' ')
                if ($state.View -eq $pending.View) { Request-Table }
            }
        }
    }
    catch {
        $category = switch ($Kind) {
            'Sample' { 'Sampling' } 'Table' { 'Snapshot' } 'Watch' { 'Monitoring' }
            'Operation' { 'Operation' } 'Archive' { 'Archive' } 'Trace' { 'Trace' } 'Neighbors' { 'Snapshot' }
            default { 'Interface' }
        }
        Write-PulseError -Category $category -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
        ## A failed Windows provider can leave an interrupted pipeline.
        ## Give the next request a fresh session instead of partial output.
        $space = $worker.Runspace
        $worker.Dispose()
        $space.Dispose()
        $state.Workers.Remove($Kind)
        if ($Kind -eq 'Sample') {
            if (!$state.SensorError) { Show-Notice 'Reading counters failed. Pulse will retry.' }
            $state.SensorError = 'Counters unavailable; Pulse will retry.'
            Update-LiveStatus
        }
        elseif ($Kind -eq 'Table') {
            if (!$stale) {
                $ui.RowCount.Text = 'Unavailable'
                $ui.EmptyTable.Text = 'Windows could not load this view. Press F5 to retry.'
                $ui.EmptyTable.Visibility = 'Visible'
            }
        }
        elseif ($Kind -eq 'Trace') {
            if ($state.View -eq 'Connectivity') { Complete-TraceRoute 'Trace route failed or timed out. Try again.' }
        }
        elseif ($Kind -eq 'Neighbors') {
            if ($state.View -eq 'Connectivity') { Set-DiagnosticText 'Windows could not read the local neighbor cache.' }
        }
        elseif ($Kind -eq 'Archive') { $state.ArchiveLabel.Text = 'History unavailable. Try again.' }
        else { Show-Notice 'The request failed. Try again or check the corresponding Windows tool.' }
    }
    finally {
        if ($Kind -eq 'Operation') { $ui.RowActions.IsEnabled = $true }
        if ($Kind -eq 'Trace') { $state.Connectivity.TraceBusy = $false }
        if ($Kind -eq 'Neighbors') { $state.Connectivity.NeighborBusy = $false }
    }
}

function Update-Console {
    ## Called by the WPF timer. EndInvoke is only called after IsCompleted
    ## becomes true, so opening a slow page never blocks mouse clicks.
    foreach ($kind in 'Sample', 'Table', 'Operation', 'Watch', 'Archive', 'Trace', 'Neighbors') { Receive-Work $kind }

    ## A stopwatch keeps ticking forward even if the user sets the clock back.
    $now = $state.Clock.ElapsedMilliseconds
    if (!$state.Work.Sample -and ($state.SingleSample -or (!$state.Paused -and $now -ge $state.NextSample))) {
        Start-Work 'Sample' $sampleScript @($appRoot, $state.ResetRates, $state.Settings.ExtraSensors, $state.Settings.WatchDrive)
        $state.NextSample = $now + $state.Settings.Interval * 1000
        $state.ResetRates = $false
        $state.SingleSample = $false
    }
    if (!$state.Paused -and !$state.Work.Watch -and $now -ge $state.NextWatch) {
        $state.NextWatch = $now + 30000
        Start-Work 'Watch' $watchScript @($appRoot, $state.Settings.Service, $state.Settings.SecurityWatch)
    }
    if ($state.ArchivePending -and !$state.Work.Archive) {
        $state.ArchivePending = $false
        if ($SelfTest -or !$state.Settings.Retain) {
            $state.ArchiveData = @()
            $state.DriveArchiveData = @()
            $state.Redraw = $true
        }
        else {
            $drive = if ($state.Settings.WatchDrive) { $state.Settings.WatchDrive } else { $env:SystemDrive }
            Start-Work 'Archive' $archiveScript @($appRoot, $state.DataPath, $state.ArchiveHours, $drive)
        }
    }
    if ($state.TableRequest -and !$state.Work.Table) {
        $key = $state.TableRequest
        $state.TableRequest = $null
        if ($key -eq 'Alerts') { Show-Table -Rows $state.Alerts.ToArray() }
        elseif ($key -eq 'UsbChanges') { Show-Table -Rows $state.UsbLog.ToArray() }
        else {
            $group = if ($key -in $adminViews) { 'Admin' } elseif ($key -in $defenseViews) { 'Defense' } else { 'Default' }
            $latest = if ($state.History.Count) { $state.History[-1] }
            Start-Work 'Table' $tableScript @($appRoot, $key, $group, $latest, $state.Settings) $key
        }
    }
    Update-Connectivity
    Update-Maintenance
    Update-GameDeadline
    if ($state.FilterAfter -and $now -ge $state.FilterAfter) { Set-RowFilter }
    if ($state.Redraw) { Update-Charts }
}

function Stop-Workers {
    ## Dispose of native handles and the threads owned by the runspaces.
    foreach ($worker in $state.Workers.Values) {
        $worker.Stop()
        $space = $worker.Runspace
        $worker.Dispose()
        $space.Dispose()
    }
}
