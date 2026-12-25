## The archive holds a point-in-time measurement once per minute. Keep
## only numeric metrics and UTC timestamps. No paths or process names.
$archiveFields = @('CpuPercent','MemoryPercent','GpuPercent','VramPercent','SystemDrivePercent',
                   'DownloadMbps','UploadMbps','DiskReadMBps','DiskWriteMBps','GpuTemp','GpuWatts')

function Save-HistoryPoint {
    param ($Reading, $Directory)

    $utc = $Reading.Timestamp.ToUniversalTime()
    $folder = Join-Path $Directory 'History'
    [IO.Directory]::CreateDirectory($folder) | Out-Null
    ## Reuse 31 numbered slots. A new day replaces the data in its own
    ## slot, so a full month is bounded without a file deletion task.
    $slot = [int] ($utc.Date.Ticks / [TimeSpan]::TicksPerDay) % 31
    $file = Join-Path $folder "pulse-$slot.csv"
    $day = $utc.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $header = "Pulse 1,$day," + ($archiveFields -join ',')
    $first = $null
    if ([IO.File]::Exists($file)) {
        $reader = [IO.File]::OpenText($file)
        try { $first = $reader.ReadLine() }
        finally { $reader.Dispose() }
    }
    if ($first -ne $header) {
        if ($first -and $first -notlike 'Pulse 1,*') { throw "Unrecognized history file in $folder." }
        [IO.File]::WriteAllText($file, $header + [Environment]::NewLine)
    }
    $values = foreach ($key in $archiveFields) {
        if ($null -eq $Reading.$key) { '' }
        else { ([double] $Reading.$key).ToString('0.###', [Globalization.CultureInfo]::InvariantCulture) }
    }
    $line = $utc.Ticks.ToString() + ',' + ($values -join ',') + [Environment]::NewLine
    [IO.File]::AppendAllText($file, $line)
}

function Read-HistoryPoints {
    param ($Directory, [ValidateRange(1, 720)] [int] $Hours)

    ## Read a maximum of one point per chart interval, preserving long
    ## gaps such as a shutdown. Keep the most recent point in each interval.
    $folder = Join-Path $Directory 'History'
    if (![IO.Directory]::Exists($folder)) { return }
    $now = [datetime]::UtcNow
    $start = $now.AddHours(-$Hours).Ticks
    $interval = [TimeSpan]::FromMinutes([math]::Max(1, [math]::Ceiling($Hours / 8.0))).Ticks
    $buckets = @{}
    for ($index = 0; $index -lt 31; $index++) {
        $file = Join-Path $folder "pulse-$index.csv"
        if (![IO.File]::Exists($file)) { continue }
        foreach ($line in [IO.File]::ReadLines($file)) {
            $fields = $line.Split(',')
            if ($fields.Count -ne ($archiveFields.Count + 1) -or $fields[0] -notmatch '^\d{18}$') { continue }
            $ticks = [long] $fields[0]
            if ($ticks -lt $start -or $ticks -gt $now.Ticks) { continue }
            $bucket = [math]::Floor(($ticks - $start) / $interval)
            if (!$buckets[$bucket] -or $ticks -gt [long] $buckets[$bucket][0]) { $buckets[$bucket] = $fields }
        }
    }
    foreach ($key in ($buckets.Keys | Sort-Object)) {
        $fields = $buckets[$key]
        $local = [datetime]::new([long] $fields[0], [DateTimeKind]::Utc).ToLocalTime()
        $item = [ordered] @{ Timestamp = $local }
        for ($i = 0; $i -lt $archiveFields.Count; $i++) {
            ## Written numbers use invariant culture. Treat malformed,
            ## nonfinite and oversized input as missing rather than failing
            ## the entire archive or implying an actual zero.
            $number = 0.0
            $valid = [double]::TryParse($fields[$i + 1], [Globalization.NumberStyles]::Float,
                [Globalization.CultureInfo]::InvariantCulture, [ref] $number)
            $item[$archiveFields[$i]] = if ($valid -and ![double]::IsNaN($number) -and
                ![double]::IsInfinity($number) -and [math]::Abs($number) -le 1000000000) { $number }
        }
        [pscustomobject] $item
    }
}

function Initialize-Archive {
    $state.ArchiveHours = 24
    $state.ArchiveData = @()
    $state.ArchivePlots = @()
    $base = [Windows.Controls.DockPanel]::new()
    $toolbar = [Windows.Controls.DockPanel]::new()
    $toolbar.Margin = '0,0,0,12'
    [Windows.Controls.DockPanel]::SetDock($toolbar, 'Top')
    $choices = [Windows.Controls.StackPanel]::new()
    $choices.Orientation = 'Horizontal'
    [Windows.Controls.DockPanel]::SetDock($choices, 'Right')
    foreach ($hours in 1, 24, 168, 720) {
        $label = if ($hours -le 24) { "$hours h" } else { "$($hours / 24) days" }
        $button = New-Button $label
        $button.Tag = $hours
        $button.Add_Click({ $state.ArchiveHours = $this.Tag; Request-Archive })
        $choices.Children.Add($button) | Out-Null
    }
    $state.HistoryPicker = $choices
    $state.ArchiveLabel = New-Label '' 13 '#AAB9CF'
    $toolbar.Children.Add($choices) | Out-Null
    $toolbar.Children.Add($state.ArchiveLabel) | Out-Null
    $base.Children.Add($toolbar) | Out-Null
    $grid = [Windows.Controls.Primitives.UniformGrid]::new()
    $grid.Columns = 2
    $grid.Rows = 2
    $grid.Margin = '-7'
    $specs = [ordered] @{
        'Utilization' = @('CpuPercent','GpuPercent','MemoryPercent')
        'Graphics power' = @('GpuWatts')
        'Disk throughput' = @('DiskReadMBps','DiskWriteMBps')
        'Network traffic' = @('DownloadMbps','UploadMbps')
    }
    foreach ($title in $specs.Keys) {
        $box = Import-Layout 'Plot'
        $box.FindName('Title').Text = $title
        $legend = $box.FindName('Legend')
        Add-ChartLegend $legend $specs[$title]
        $canvas = $box.FindName('Chart')
        Enable-ChartInspection $canvas
        $state.ArchivePlots += @{ Canvas = $canvas; Fields = $specs[$title] }
        $grid.Children.Add($box) | Out-Null
    }
    $base.Children.Add($grid) | Out-Null
    $ui.Archive.Children.Add($base) | Out-Null
    $ui.Archive.Add_SizeChanged({ $state.Redraw = $true })
}

function Request-Archive {
    $state.ArchiveLabel.Text = 'Reading local history...'
    foreach ($button in $state.HistoryPicker.Children) {
        $button.Background = if ($state.ArchiveHours -eq $button.Tag) { '#195053' } else { 'Transparent' }
    }
    $state.ArchivePending = $true
}

function Update-ArchiveView {
    if ($state.ArchivePending -or $state.Work.Archive) { return }
    $points = $state.ArchiveData
    $state.ArchiveLabel.Text = if (!$state.Settings.Retain) { 'Local history is off. Enable it in Settings.' }
        elseif (!$points.Count) { 'Waiting for the first saved reading.' }
        else { '{0} points   /   {1:MMM d HH:mm} to {2:MMM d HH:mm}   /   Local time' -f $points.Count, $points[0].Timestamp, $points[-1].Timestamp }
    $interval = [math]::Max(1, [math]::Ceiling($state.ArchiveHours / 8.0))
    foreach ($plot in $state.ArchivePlots) {
        Show-Chart $plot.Canvas $plot.Fields $points -WindowSeconds ($state.ArchiveHours * 3600) -GapSeconds ($interval * 120 + 10)
    }
}
