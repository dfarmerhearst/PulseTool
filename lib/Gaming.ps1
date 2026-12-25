## Gaming.ps1
## A recording is a series of measurements. Capture only selected metrics
## and an optional process name and ID. Never store window titles or paths.
## The first two columns below are the friendly name and display unit.
## The optional third value is a high-load threshold for the report.

$gameFields = [ordered] @{
    CpuPercent      = @('CPU',              '%',     90)
    GpuPercent      = @('GPU',              '%',     95)
    MemoryPercent   = @('Memory',           '%',     90)
    GameVram        = @('VRAM',             '%',     90)
    VramUsedMB      = @('VRAM used',        ' MiB')
    GpuTemp         = @('GPU temperature',  ' C')
    GpuWatts        = @('GPU power',        ' W')
    GpuClockMHz     = @('GPU clock',        ' MHz')
    FanPercent      = @('GPU fan',          '%')
    DiskReadMBps    = @('Disk read',        ' MB/s')
    DiskWriteMBps   = @('Disk write',       ' MB/s')
    DownloadMbps    = @('Download',         ' Mbps')
    UploadMbps      = @('Upload',           ' Mbps')
    GameCpu         = @('App CPU',          '%')
    GameMemory      = @('App memory',       ' MiB')
}

$gameTraces = [ordered] @{
    'System load'    = @('CpuPercent', 'GpuPercent', 'MemoryPercent', 'GameVram')
    'Disk activity'  = @('DiskReadMBps', 'DiskWriteMBps')
    'Network'        = @('DownloadMbps', 'UploadMbps')
    'Temperature'    = @('GpuTemp')
    'GPU power'      = @('GpuWatts')
    'GPU clock'      = @('GpuClockMHz')
    'App CPU'        = @('GameCpu', 'CpuPercent')
    'App memory'     = @('GameMemory')
}

function New-GameRun {
    param ($Name, $Target, $Path)

    ## Maintain running totals alongside raw samples. Updating an average
    ## then costs the same after three hours as it did after three seconds.
    $totals = @{}
    foreach ($key in $gameFields.Keys) {
        $totals[$key] = @{ Count = 0; Sum = 0.0; Peak = $null; High = 0 }
    }
    return @{
        Name    = $Name
        Target  = $Target
        Path    = $Path
        Samples = [Collections.Generic.List[object]]::new()
        Marks   = [Collections.Generic.List[int]]::new()
        Plans   = [Collections.Generic.List[string]]::new()
        Totals  = $totals
        Mark    = $false
    }
}

function Add-GamePoint {
    param ($Run, $Point)

    foreach ($key in $gameFields.Keys) {
        $value = $Point.$key
        if ($null -eq $value) { continue }

        $stats = $Run.Totals[$key]
        $stats.Count++
        $stats.Sum += $value
        if ($null -eq $stats.Peak -or $value -gt $stats.Peak) { $stats.Peak = $value }
        if ($gameFields[$key].Count -gt 2 -and $value -ge $gameFields[$key][2]) {
            $stats.High++
        }
    }
    if ($Point.ActivePlan -and !$Run.Plans.Contains($Point.ActivePlan)) {
        $Run.Plans.Add($Point.ActivePlan)
    }
    if ($Point.Mark) { $Run.Marks.Add($Run.Samples.Count) }
    $Run.Samples.Add($Point)
}

function Get-GameProcess {
    param ($Run)

    ## Process IDs can be recycled by Windows. Tracking both the ID and
    ## the original start time prevents switching to an unrelated process.
    $app = $null
    try {
        $app = [Diagnostics.Process]::GetProcessById($Run.Target.Id)
        if ($app.StartTime.Ticks -ne $Run.Target.Start -or $app.ProcessName -ne $Run.Target.Name) {
            $Run.Previous = $null
            return
        }
        $snapshot = @{
            Seconds = [Diagnostics.Stopwatch]::GetTimestamp() / [Diagnostics.Stopwatch]::Frequency
            Cpu     = $app.TotalProcessorTime.TotalSeconds
            Memory  = [math]::Round($app.WorkingSet64 / 1MB, 1)
        }
        $prior = $Run.Previous
        $Run.Previous = $snapshot
        if ($prior) {
            $elapsed = $snapshot.Seconds - $prior.Seconds
            $busy = $snapshot.Cpu - $prior.Cpu
            if ($elapsed -gt 0 -and $elapsed -lt 3 * $state.Settings.Interval + 1 -and $busy -ge 0) {
                $share = 100 * $busy / ($elapsed * [Environment]::ProcessorCount)
                $snapshot.CpuPercent = [math]::Min(100.0, [math]::Round($share, 2))
            }
        }
        return $snapshot
    }
    catch {
        ## The app may have closed while the dashboard was minimized.
        $Run.Previous = $null
    }
    finally { if ($app) { $app.Dispose() } }
}

function New-GamePoint {
    param ($Reading, $Run)

    $values = [ordered] @{
        Timestamp  = $Reading.Timestamp
        ActivePlan = [string] $Reading.ActivePlan
        Mark       = $false
    }
    foreach ($key in $gameFields.Keys) { $values[$key] = $Reading.$key }
    if ($Reading.VramTotalMB -gt 0 -and $null -ne $Reading.VramUsedMB) {
        $values.GameVram = [math]::Round(100 * $Reading.VramUsedMB / $Reading.VramTotalMB, 2)
    }
    if ($Run) {
        $values.Mark = $Run.Mark
        $Run.Mark = $false
        if ($Run.Target.Id) {
            $app = Get-GameProcess $Run
            $values.GameCpu = $app.CpuPercent
            $values.GameMemory = $app.Memory
        }
    }
    return [pscustomobject] $values
}

function ConvertTo-GameText {
    param ([string] $Text)

    ## A player-supplied label or power plan might look like a formula
    ## to a spreadsheet. Make such cells literal text before writing CSV.
    $clean = ($Text -replace '[\r\n\t]', ' ').Trim()
    if ($clean -match '^[=+@-]') { return "'" + $clean }
    return $clean
}

function Write-GamePoint {
    param ($Run, $Point)

    ## Stable numeric formatting lets a session survive changes to Windows
    ## language settings. Round-trip dates include the local UTC offset.
    $row = [ordered] @{
        Session   = ConvertTo-GameText $Run.Name
        Target    = ConvertTo-GameText $Run.Target.Label
        Timestamp = $Point.Timestamp.ToString('o')
        Plan      = ConvertTo-GameText $Point.ActivePlan
        Mark      = [int] $Point.Mark
    }
    foreach ($key in $gameFields.Keys) {
        $value = $Point.$key
        $row[$key] = if ($null -ne $value) {
            ([double] $value).ToString('R', [Globalization.CultureInfo]::InvariantCulture)
        }
    }

    $lines = [pscustomobject] $row | ConvertTo-Csv -NoTypeInformation
    if (!$Run.Writer) {
        ## Never use the player's label as a file path. CreateNew protects
        ## existing recordings even if two windows start at the same instant.
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Run.Path)) | Out-Null
        $file = [IO.File]::Open($Run.Path, 'CreateNew', 'Write', 'Read')
        $Run.Writer = [IO.StreamWriter]::new($file, [Text.UTF8Encoding]::new($true))
        $Run.Writer.AutoFlush = $true
        $Run.Writer.WriteLine($lines[0])
    }
    $Run.Writer.WriteLine($lines[1])
}

function Read-GameRun {
    param ([string] $Path)

    $file = Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($file.Length -gt 32MB -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'This recording is too large or no longer a regular file.'
    }
    $run = $null
    $culture = [Globalization.CultureInfo]::InvariantCulture
    Import-Csv -LiteralPath $Path -Encoding UTF8 | ForEach-Object {
        if (!$run) {
            $run = New-GameRun $_.Session @{ Label = $_.Target } $Path
        }
        if ($run.Samples.Count -ge 21600) { throw 'The session exceeds the recording limit.' }

        $values = [ordered] @{
            Timestamp  = [datetime]::ParseExact($_.Timestamp, 'o', $culture, [Globalization.DateTimeStyles]::RoundtripKind)
            ActivePlan = $_.Plan
            Mark       = $_.Mark -eq '1'
        }
        foreach ($key in $gameFields.Keys) {
            $raw = $_.$key
            if ([string]::IsNullOrEmpty($raw)) { $values[$key] = $null; continue }
            $number = [double]::Parse($raw, $culture)
            if ([double]::IsNaN($number) -or [math]::Abs($number) -gt 1000000000) {
                throw 'A sensor value in this file is outside the supported range.'
            }
            $values[$key] = $number
        }
        Add-GamePoint $run ([pscustomobject] $values)
    }
    if (!$run) { throw 'This recording has no samples.' }
    return $run
}

function Get-GameFindings {
    param ($Run)

    ## Demand can be high without dropping frames. These checks identify
    ## leads to investigate and make no claim to measure frame timing.
    $tips = @()
    $checks = [ordered] @{
        GpuPercent    = 'Try a lower render scale and compare the same scene.'
        CpuPercent    = 'Check individual cores and background tasks.'
        GameVram      = 'Compare with a smaller texture budget.'
        MemoryPercent = 'Check working sets and disk activity for memory pressure.'
    }
    if ($Run.Samples.Count -lt 5) { return 'Collect at least five readings to check for sustained high load.' }
    foreach ($key in $checks.Keys) {
        $stats = $Run.Totals[$key]
        if ($stats.Count -ge 5 -and $stats.High / $stats.Count -ge 0.3) {
            $tips += '{0} reached {1}% in {2} of {3} samples. {4}' -f
                $gameFields[$key][0], $gameFields[$key][2], $stats.High, $stats.Count, $checks[$key]
        }
    }
    if ($tips.Count) { return $tips -join '  ' }
    if (!$Run.Totals.CpuPercent.Count -and !$Run.Totals.GpuPercent.Count) {
        return 'Processor and graphics counters are unavailable. Use the available memory and disk traces for context.'
    }
    return 'No sustained high load in the available counters. Check individual cores and switch traces near a marked moment to investigate a stall.'
}

function Set-GameTargets {
    $game = $state.Gaming
    $picker = $game.Controls.Target
    $previous = $picker.SelectedItem
    $apps = foreach ($process in [Diagnostics.Process]::GetProcesses()) {
        try {
            if (!$process.Id -or $process.SessionId -ne $game.SessionId) { continue }
            $started = $process.StartTime
            if (!$started) { continue }
            [pscustomobject] @{
                Label = '{0}  /  PID {1}' -f $process.ProcessName, $process.Id
                Id    = $process.Id
                Name  = $process.ProcessName
                Start = $started.Ticks
            }
        }
        catch { continue }
        finally { $process.Dispose() }
    }
    $picker.ItemsSource = @($game.System) + @($apps | Sort-Object Label)
    $picker.SelectedIndex = 0
    foreach ($option in $picker.Items) {
        if ($option.Id -eq $previous.Id -and $option.Start -eq $previous.Start) {
            $picker.SelectedItem = $option
            break
        }
    }
}

function Set-GameLibrary {
    param ($SelectedPath, $ComparePath)

    $game = $state.Gaming
    $controls = $game.Controls
    $game.Changing = $true
    try {
        ## Read just the header and first row for each label. Large charts
        ## are loaded only when a recording is selected.
        $files = @()
        if (!$SelfTest -and [IO.Directory]::Exists($game.Directory)) {
            $files = @(Get-ChildItem -LiteralPath $game.Directory -File -Filter 'game-*.csv' |
                Where-Object { $_.Name -match '^game-\d{8}-\d{6}-[a-f0-9]{8}\.csv$' -and
                    !($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
                Sort-Object Name -Descending)
        }

        $choices = @(foreach ($file in $files) {
            try {
                $first = Get-Content -LiteralPath $file.FullName -TotalCount 2 -Encoding UTF8 | ConvertFrom-Csv
                if (!$first.Session) { continue }
                $date = [datetime]::Parse($first.Timestamp, [Globalization.CultureInfo]::InvariantCulture)
                [pscustomobject] @{
                    Label = '{0:MMM d HH:mm}  /  {1}' -f $date, $first.Session
                    Path  = $file.FullName
                }
            }
            catch { continue }
        })
        $live = [pscustomobject] @{ Label = 'Live  /  Last 2 minutes'; Path = $null }
        $none = [pscustomobject] @{ Label = 'Compare with a recording'; Path = $null }
        $controls.Review.ItemsSource = @($live) + $choices
        $controls.Baseline.ItemsSource = @($none) + $choices
        $controls.Review.SelectedIndex = 0
        $controls.Baseline.SelectedIndex = 0
        foreach ($choice in $choices) {
            if ($choice.Path -eq $SelectedPath) { $controls.Review.SelectedItem = $choice }
            if ($choice.Path -eq $ComparePath) { $controls.Baseline.SelectedItem = $choice }
        }
    }
    finally { $game.Changing = $false }
}

function Set-GameControls {
    $game = $state.Gaming
    $controls = $game.Controls
    $idle = !$game.Active -and !$game.Loading

    $controls.Title.IsEnabled = $idle
    $controls.Target.IsEnabled = $idle
    $controls.Duration.IsEnabled = $idle
    $controls.Review.IsEnabled = $idle
    $controls.Baseline.IsEnabled = !$game.Loading
    $controls.Record.IsEnabled = !$game.Loading -or $game.Active
    $controls.ExportRun.IsEnabled = [bool] $game.Review -and $idle
    $controls.Mark.IsEnabled = [bool] $game.Active -and !$game.Active.Mark
    if ($game.Active) {
        $controls.Record.Content = 'Stop and save'
        $controls.Record.Foreground = '#FFBEC8'
        $controls.Record.Background = '#492735'
        $controls.Record.BorderBrush = '#803849'
        $controls.Mark.Content = if ($game.Active.Mark) { 'Marked' } else { 'Mark' }
        $controls.RecorderState.Text = 'Recording locally   /   {0} readings   /   {1} marks   /   Sampling pauses with the monitor.' -f
            $game.Active.Samples.Count, $game.Active.Marks.Count
    }
    else {
        $controls.Record.Content = 'Start recording'
        $controls.Record.Foreground = '#88F2CF'
        $controls.Record.Background = '#18463F'
        $controls.Record.BorderBrush = '#226958'
        $controls.Mark.Content = 'Mark'
        $controls.RecorderState.Text = 'Save performance readings locally. Pausing monitoring pauses sampling.'
    }
    if ($game.Loading) { $controls.RecorderState.Text = 'Opening the saved session...' }
}

function Open-GameRecording {
    param ($Key)

    $game = $state.Gaming
    if ($game.Changing -or $game.Loading) { return }
    $item = $game.Controls[$Key].SelectedItem
    if (!$item.Path) {
        $game[$Key] = $null
        Show-Gaming
        return
    }

    ## Parsing a long run can take a few seconds. Keep that work out of
    ## the UI thread and poll for completion even if monitoring is paused.
    $reader = [PowerShell]::Create()
    $code = {
        param ($Root, $Path)

        $ErrorActionPreference = 'Stop'
        . (Join-Path $Root 'lib\Gaming.ps1')
        Read-GameRun $Path
    }
    try {
        $reader.AddScript($code.ToString()).AddArgument($appRoot).AddArgument($item.Path) | Out-Null
        $game.Loading = @{ Reader = $reader; Key = $Key; Handle = $reader.BeginInvoke() }
        $game.Timer.Start()
        Set-GameControls
    }
    catch {
        $reader.Dispose()
        Write-PulseError -Category Operation -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
        Show-Notice 'Could not open this recording. Check the file and try again.'
    }
}

function Receive-GameRecording {
    $game = $state.Gaming
    $job = $game.Loading
    if (!$job -or !$job.Handle.IsCompleted) { return }
    $game.Timer.Stop()
    try {
        $results = $job.Reader.EndInvoke($job.Handle)
        $game[$job.Key] = $results[0]
        if ($job.Key -eq 'Review') { $game.Cursor = $game.Review.Samples.Count - 1 }
    }
    catch {
        $game[$job.Key] = $null
        $game.Controls[$job.Key].SelectedIndex = 0
        Write-PulseError -Category Operation -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
        Show-Notice 'Could not open this recording. It may be invalid, too large, or unavailable.'
    }
    finally {
        $job.Reader.Dispose()
        $game.Loading = $null
    }
    Show-Gaming
}

function Start-GameRecording {
    $game = $state.Gaming
    if ($SelfTest -or $game.Active -or $game.Loading) { return }
    if ($state.Paused) {
        Show-Notice 'Resume live monitoring before starting a recording.'
        return
    }
    $target = $game.Controls.Target.SelectedItem
    $title = $game.Controls.Title.Text.Trim()
    if (!$title) { $title = if ($target.Id) { $target.Name } else { 'Session' } }
    $filename = 'game-{0:yyyyMMdd-HHmmss}-{1}.csv' -f (Get-Date), [guid]::NewGuid().ToString('N').Substring(0, 8)
    $run = New-GameRun $title $target (Join-Path $game.Directory $filename)
    $run.DurationMinutes = [int] $game.Controls.Duration.SelectedItem.Minutes
    if ($run.DurationMinutes -gt 0) { $run.Elapsed = [Diagnostics.Stopwatch]::StartNew() }
    if ($target.Id -and !(Get-GameProcess $run)) {
        Show-Notice 'That app has closed or is unavailable. Open the app list to refresh it.'
        return
    }
    $game.Active = $run
    $game.Review = $null
    $game.Changing = $true
    $game.Controls.Review.SelectedIndex = 0
    $game.Controls.Review.Items[0].Label = "Recording  /  $title"
    $game.Controls.Review.Items.Refresh()
    $game.Changing = $false
    Show-Gaming
}

function Update-GameDeadline {
    ## Wall-clock duration continues while monitoring is paused. The normal
    ## UI timer checks the deadline even when no new reading is available.
    $run = $state.Gaming.Active
    if ($run -and $run.Elapsed -and $run.Elapsed.Elapsed.TotalMinutes -ge $run.DurationMinutes) {
        $hasSamples = $run.Samples.Count -gt 0
        Complete-GameRecording
        if ($hasSamples) { Show-Notice 'The timed performance recording has finished.' }
    }
}

function Complete-GameRecording {
    $game = $state.Gaming
    $run = $game.Active
    if (!$run) { return }
    $game.Active = $null
    if ($run.Writer) {
        $run.Writer.Dispose()
        $run.Writer = $null
    }
    if ($run.Samples.Count) {
        $game.Review = $run
        $game.Cursor = $run.Samples.Count - 1
        Show-Notice "Saved $($run.Samples.Count) readings to $($run.Path)"
    }
    else { Show-Notice 'No readings arrived before the recording stopped.' }
    Set-GameLibrary $game.Review.Path $game.Baseline.Path
    Show-Gaming
}

function Export-GameRecording {
    $run = $state.Gaming.Review
    if (!$run -or $SelfTest) { return }
    $dialog = [Microsoft.Win32.SaveFileDialog]::new()
    $dialog.Title = 'Export session readings including the selected process label'
    $dialog.Filter = 'CSV recordings (*.csv)|*.csv'
    $dialog.FileName = 'Pulse-Session-{0:yyyyMMdd-HHmmss}.csv' -f $run.Samples[0].Timestamp
    $dialog.OverwritePrompt = $true
    if (!$dialog.ShowDialog($window)) { return }
    try {
        [IO.File]::Copy($run.Path, $dialog.FileName, $true)
        Show-Notice "Session CSV saved to $($dialog.FileName)"
    }
    catch {
        Write-PulseError -Category Operation -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
        Show-Notice 'Cannot export the session. Check the destination and try again.'
    }
}

function Update-GameReport {
    param ($Run)

    $game = $state.Gaming
    $controls = $game.Controls
    $base = $game.Baseline
    $controls.ReportName.Text = if ($game.Review -or $game.Active) { $Run.Name } else { 'Live summary' }
    $controls.Count.Text = '{0} readings  /  {1} marks' -f $Run.Samples.Count, $Run.Marks.Count
    $controls.Clues.Text = Get-GameFindings $Run

    $plan = if ($Run.Plans.Count) { $Run.Plans -join ' + ' } else { 'Plan unavailable' }
    $controls.Plans.Text = "Power plan   $plan    /    $($Run.Target.Label)"
    if ($base) {
        $prior = if ($base.Plans.Count) { $base.Plans -join ' + ' } else { 'Plan unavailable' }
        $controls.Plans.Text += "     |     Compare   $($base.Name)   /   $prior   /   $($base.Target.Label)"
    }
    if ($Run.Plans.Count -gt 1 -or ($base -and $base.Plans.Count -gt 1)) {
        $controls.Clues.Text += '  At least one run spans multiple plans. Record a separate session per plan for a fair comparison.'
    }
    if ($Run.Target.Id -and $Run.Samples.Count -and $null -eq $Run.Samples[-1].GameMemory) {
        $controls.Clues.Text += '  The selected app is no longer readable. System sampling continues.'
    }

    ## Average only the successful readings for each metric. For example,
    ## three missing temperature readings should never act like 0 degrees.
    $index = 5
    foreach ($key in $gameFields.Keys) {
        $stats = $Run.Totals[$key]
        $unit = $gameFields[$key][1]
        $average = if ($stats.Count) { $stats.Sum / $stats.Count }
        $compared = if ($base -and $base.Totals[$key].Count) {
            $base.Totals[$key].Sum / $base.Totals[$key].Count
        }
        $difference = if ($null -ne $average -and $null -ne $compared) { $average - $compared }
        $deltaUnit = if ($unit -eq '%') { ' pp' } else { $unit }
        $values = @(
            (Format-Reading $average $unit)
            (Format-Reading $stats.Peak $unit)
            (Format-Reading $compared $unit)
            (Format-Reading $difference $deltaUnit '+0.#;-0.#;0')
        )
        for ($j = 0; $j -lt 4; $j++) {
            $controls.Report.Children[$index + $j + 1].Text = $values[$j]
        }
        $index += 5
    }
}

function Resize-Gaming {
    $game = $state.Gaming
    if (!$game -or $state.View -ne 'Gaming') { return }
    $controls = $game.Controls
    $run = $game.Display
    if (!$run) { return }
    $trace = $controls.Trace.SelectedItem
    $fields = $gameTraces[$trace]
    if (!$fields) { return }

    $controls.Legend.Children.Clear()
    Add-ChartLegend $controls.Legend $fields
    $controls.TraceTitle.Text = $trace
    $controls.Timeline.Children.Clear()
    $controls.Timeline.Tag = $null
    $controls.SeekRow.Visibility = if ($game.Review -and $run.Samples.Count -gt 1) { 'Visible' } else { 'Collapsed' }

    $last = $run.Samples.Count - 1
    $end = if ($game.Review) { [math]::Min([int] $game.Cursor, $last) } else { $last }
    $point = if ($end -ge 0) { $run.Samples[$end] }
    foreach ($key in $game.Readouts.Keys) {
        $metric = $game.Readouts[$key]
        $metric.Text = Format-Reading $point.$key $gameFields[$key][1]
    }
    if (!$point) { return }

    if ($game.Review) {
        $game.Changing = $true
        $controls.Seek.Maximum = $last
        $controls.Seek.Value = $end
        $game.Changing = $false
        $controls.NextMark.IsEnabled = $run.Marks.Count -gt 0
        $controls.CursorTime.Text = $point.Timestamp.ToString('HH:mm:ss')
        if ($point.Mark) { $controls.CursorTime.Text += '  marked' }
    }

    ## Walk backward only through the two minutes ending at the cursor.
    ## Keep the cursor near the middle of the plot when reviewing a mark.
    $start = $end
    $cutoff = $point.Timestamp.AddMinutes(-2)
    while ($start -gt 0 -and $run.Samples[$start - 1].Timestamp -ge $cutoff) { $start-- }
    $visible = $run.Samples.GetRange($start, $end - $start + 1).ToArray()
    $gap = [math]::Max(6.0, 3.0 * $state.Settings.Interval)
    Show-Chart $controls.Timeline $fields $visible -WindowSeconds 120 -GapSeconds $gap
    if ($game.Review) {
        $controls.TraceHint.Text = 'Drag to review the two minutes ending at the cursor. Readouts follow the cursor. The report covers the full session.'
    }
    else {
        $controls.TraceHint.Text = 'Hover to inspect the last two minutes. Sampling can miss brief stalls and does not measure FPS.'
    }
}

function Show-Gaming {
    $game = $state.Gaming
    if (!$game) { return }
    Set-GameControls
    if ($state.View -ne 'Gaming') { return }

    if ($game.Review) { $game.Display = $game.Review }
    elseif ($game.Active) { $game.Display = $game.Active }
    else {
        ## The rolling preview is rebuilt from the existing in-memory
        ## history only when Gaming is visible. It never creates a file.
        $game.Display = New-GameRun 'Live' $game.System $null
        if ($state.History.Count) {
            $cutoff = $state.History[-1].Timestamp.AddMinutes(-2)
            foreach ($item in $state.History) {
                if ($item.Timestamp -ge $cutoff) {
                    Add-GamePoint $game.Display (New-GamePoint $item)
                }
            }
        }
    }
    Update-GameReport $game.Display
    Resize-Gaming
}

function Update-Gaming {
    param ($Reading)

    $game = $state.Gaming
    if (!$game) { return }
    if ($game.Active) {
        try {
            $point = New-GamePoint $Reading $game.Active
            Write-GamePoint $game.Active $point
            Add-GamePoint $game.Active $point
            if ($game.Active.Samples.Count -ge 21600) {
                Complete-GameRecording
                Show-Notice 'Saved the recording at the 21,600 sample limit. Start a new session to continue.'
                return
            }
        }
        catch {
            Write-PulseError -Category Operation -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
            if ($game.Active.Writer) { try { $game.Active.Writer.Dispose() } catch { } }
            $game.Active = $null
            Set-GameControls
            Show-Notice 'Recording stopped because the session could not be saved. Check the Pulse data folder.'
        }
    }
    if ($state.View -eq 'Gaming' -and !$game.Review) { Show-Gaming }
}

function Stop-Gaming {
    $game = $state.Gaming
    if (!$game) { return }
    $game.Timer.Stop()
    if ($game.Active.Writer) { $game.Active.Writer.Dispose() }
    if ($game.Loading) {
        $game.Loading.Reader.Stop()
        $game.Loading.Reader.Dispose()
    }
    $game.Active = $game.Loading = $null
}

function Initialize-Gaming {
    $root = Import-Layout 'Gaming'
    $ui.Gaming.Children.Add($root) | Out-Null
    $controls = @{}
    foreach ($name in 'Title','Target','Duration','Mark','Record','RecorderState','Review','Baseline','ExportRun',
                      'Readouts','Trace','TraceTitle','Legend','Timeline','SeekRow','CursorTime','Seek',
                      'NextMark','TraceHint','Count','ReportName','Plans','Clues','Report') {
        $controls[$name] = $root.FindName($name)
    }
    $game = @{
        Directory = Join-Path $state.DataPath 'Recordings'
        SessionId = [Diagnostics.Process]::GetCurrentProcess().SessionId
        System    = [pscustomobject] @{ Label = 'Whole PC'; Id = 0; Start = 0 }
        Controls  = $controls
        Readouts  = @{}
        Timer     = [Windows.Threading.DispatcherTimer]::new()
        Changing  = $false
    }
    $state.Gaming = $game
    $game.Timer.Interval = [TimeSpan]::FromMilliseconds(180)
    $game.Timer.Add_Tick({ Receive-GameRecording })

    $colors = @{
        GameVram = '#FFB573'; GpuTemp = '#FF95AE'; GpuWatts = '#F7C567'
        GpuClockMHz = '#79DDE8'; GameCpu = '#FFB573'; GameMemory = '#AD96FF'
    }
    foreach ($field in $colors.Keys) {
        if (!$signals[$field]) {
            $signals[$field] = @($gameFields[$field][0], $colors[$field], $gameFields[$field][1])
        }
    }
    foreach ($key in 'CpuPercent','GpuPercent','MemoryPercent','GameVram','GpuTemp') {
        $stack = [Windows.Controls.StackPanel]::new()
        $stack.Children.Add((New-Label $gameFields[$key][0] 13 '#A7BBD2')) | Out-Null
        $label = New-Label ([char] 0x2014) 23 $signals[$key][1]
        $label.FontWeight = 'SemiBold'
        $game.Readouts[$key] = $label
        $stack.Children.Add($label) | Out-Null
        $controls.Readouts.Children.Add($stack) | Out-Null
    }

    $report = $controls.Report
    Initialize-SummaryGrid $report @('1.5*','*','*','*','*') ($gameFields.Count + 1)
    $headings = 'Metric','Average','Peak','Compare avg','Delta'
    for ($i = 0; $i -lt $report.Children.Count; $i++) {
        $label = $report.Children[$i]
        $label.Margin = '0,4'
        if ($i % 5) { $label.TextAlignment = 'Right' }
        if ($i -lt 5) {
            $label.Text = $headings[$i]
            $label.FontWeight = 'SemiBold'
            $label.Foreground = '#95ADC7'
        }
        elseif ($i % 5 -eq 0) {
            $field = @($gameFields.Keys)[$i / 5 - 1]
            $label.Text = $gameFields[$field][0]
        }
    }

    $controls.Target.ItemsSource = @($game.System)
    $controls.Target.SelectedIndex = 0
    $controls.Duration.ItemsSource = @(
        [pscustomobject] @{ Label = 'Manually'; Minutes = 0 }
        [pscustomobject] @{ Label = '5 minutes'; Minutes = 5 }
        [pscustomobject] @{ Label = '15 minutes'; Minutes = 15 }
        [pscustomobject] @{ Label = '30 minutes'; Minutes = 30 }
        [pscustomobject] @{ Label = '60 minutes'; Minutes = 60 }
    )
    $controls.Duration.SelectedIndex = 0
    $controls.Target.Add_DropDownOpened({ Set-GameTargets })
    $controls.Trace.ItemsSource = @($gameTraces.Keys)
    $controls.Trace.SelectedIndex = 0
    $controls.Trace.Add_SelectionChanged({ Resize-Gaming })
    $controls.Timeline.Add_SizeChanged({ Resize-Gaming })
    Enable-ChartInspection $controls.Timeline
    $controls.Seek.Add_ValueChanged({
        if (!$state.Gaming.Changing) {
            $state.Gaming.Cursor = [int] $this.Value
            Resize-Gaming
        }
    })
    $controls.NextMark.Add_Click({
        $game = $state.Gaming
        if (!$game.Review.Marks.Count) { return }
        $next = $game.Review.Marks | Where-Object { $_ -gt $game.Cursor } | Select-Object -First 1
        if ($null -eq $next) { $next = $game.Review.Marks[0] }
        $game.Controls.Seek.Value = $next
    })
    $controls.Record.Add_Click({
        try {
            if ($state.Gaming.Active) { Complete-GameRecording }
            else { Start-GameRecording }
        }
        catch {
            Write-PulseError -Category Operation -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
            Show-Notice 'Recording could not be started or stopped. Check the Pulse data folder and try again.'
        }
    })
    $controls.Mark.Add_Click({
        if ($state.Gaming.Active) {
            $state.Gaming.Active.Mark = $true
            Set-GameControls
        }
    })
    $controls.ExportRun.Add_Click({ Export-GameRecording })
    Set-GameLibrary
    $controls.Review.Add_SelectionChanged({ Open-GameRecording 'Review' })
    $controls.Baseline.Add_SelectionChanged({ Open-GameRecording 'Baseline' })
}
