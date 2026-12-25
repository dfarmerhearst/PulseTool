## The archive holds a point-in-time measurement once per minute. Keep
## only numeric metrics and UTC timestamps. No paths or process names.
$archiveFields = @('CpuPercent','MemoryPercent','GpuPercent','VramPercent','SystemDrivePercent',
                   'DownloadMbps','UploadMbps','DiskReadMBps','DiskWriteMBps','GpuTemp','GpuWatts')

## Read only a short header. A damaged file with no line break must not force
## the whole file into memory when checking whether a daily slot can rotate.
function Read-HistorySlotHeader {
    param ([string] $Path)

    $reader = [IO.File]::OpenText($Path)
    try {
        $header = [Text.StringBuilder]::new()
        while ($true) {
            $character = $reader.Read()
            if ($character -eq -1) {
                if (!$header.Length) { return $null }
                return $header.ToString()
            }
            if ($character -eq 10 -or $character -eq 13) { return $header.ToString() }
            if ($header.Length -ge 512) { throw 'Unrecognized history file header.' }
            [void] $header.Append([char] $character)
        }
    }
    finally { $reader.Dispose() }
}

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
        $first = Read-HistorySlotHeader $file
        if (!$first -and ([IO.FileInfo] $file).Length -gt 0) { throw 'Unrecognized history file header.' }
    }
    if ($first -ne $header) {
        if ($first) {
            if ($first -notmatch '^Pulse 1,(\d{4}-\d{2}-\d{2}),') { throw 'Unrecognized history file header.' }
            $previousDay = $Matches[1]
            $expected = 'Pulse 1,' + $previousDay + ',' + ($archiveFields -join ',')
            if ($first -cne $expected) { throw 'History slot has a different schema.' }
            $previous = [datetime]::MinValue
            if (![datetime]::TryParseExact($previousDay, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture,
                [Globalization.DateTimeStyles]::None, [ref] $previous) -or ($utc.Date - $previous.Date).TotalDays -lt 31) {
                throw 'History slot is newer than the current reading or has a different schema.'
            }
        }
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

## A separate 31-slot archive stores only drive letters and free-space
## measurements. Older files expire when their daily slot is reused.
function Save-DriveHistoryPoint {
    param ($Reading, [string] $Directory)

    $drive = [string] $Reading.WatchDrive
    $freeGB = $Reading.WatchDriveFreeGB
    $freePercent = $Reading.WatchDriveFreePercent
    if ($Reading.Timestamp -isnot [datetime] -or $drive -notmatch '^[A-Za-z]:$' -or
        $null -eq $freeGB -or $null -eq $freePercent) { return }
    $freeGB = [double] $freeGB
    $freePercent = [double] $freePercent
    if ([double]::IsNaN($freeGB) -or [double]::IsInfinity($freeGB) -or $freeGB -lt 0 -or $freeGB -gt 1000000000 -or
        [double]::IsNaN($freePercent) -or [double]::IsInfinity($freePercent) -or $freePercent -lt 0 -or $freePercent -gt 100) { return }

    $utc = $Reading.Timestamp.ToUniversalTime()
    $day = $utc.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $slot = [int] ($utc.Date.Ticks / [TimeSpan]::TicksPerDay) % 31
    $folder = Join-Path $Directory 'DriveHistory'
    [IO.Directory]::CreateDirectory($folder) | Out-Null
    $file = Join-Path $folder "pulse-drive-$slot.csv"
    $header = "Pulse drive history 1,$day"
    $first = $null
    if ([IO.File]::Exists($file)) {
        $first = Read-HistorySlotHeader $file
        if (!$first -and ([IO.FileInfo] $file).Length -gt 0) { throw 'Unrecognized drive history file header.' }
    }
    if ($first -ne $header) {
        if ($first) {
            if ($first -notmatch '^Pulse drive history 1,(\d{4}-\d{2}-\d{2})$') { throw 'Unrecognized drive history file.' }
            $previous = [datetime]::MinValue
            if (![datetime]::TryParseExact($Matches[1], 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture,
                [Globalization.DateTimeStyles]::None, [ref] $previous) -or ($utc.Date - $previous.Date).TotalDays -lt 31) {
                throw 'Drive history slot is newer than the current reading.'
            }
        }
        [IO.File]::WriteAllText($file, $header + [Environment]::NewLine)
    }
    elseif (([IO.FileInfo] $file).Length -gt 262144) { throw 'Drive history slot is full.' }
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $line = '{0},{1},{2},{3}' -f $utc.Ticks, $drive.ToUpperInvariant(), $freeGB.ToString('0.##', $culture), $freePercent.ToString('0.##', $culture)
    [IO.File]::AppendAllText($file, $line + [Environment]::NewLine)
}

## Return the newest point in each plotted interval for one drive. Missing
## days remain gaps; a different selected drive is never mixed into a chart.
function Read-DriveHistoryPoints {
    param ([string] $Directory, [ValidateRange(1,720)] [int] $Hours, [string] $Drive)
    if ($Drive -notmatch '^[A-Za-z]:$') { return }
    $folder = Join-Path $Directory 'DriveHistory'
    if (![IO.Directory]::Exists($folder)) { return }
    $now = [datetime]::UtcNow
    $start = $now.AddHours(-$Hours).Ticks
    $interval = [TimeSpan]::FromMinutes([math]::Max(1, [math]::Ceiling($Hours / 8.0))).Ticks
    $buckets = @{}
    for ($index = 0; $index -lt 31; $index++) {
        $file = Join-Path $folder "pulse-drive-$index.csv"
        if (![IO.File]::Exists($file) -or ([IO.FileInfo] $file).Length -gt 262144) { continue }
        foreach ($line in [IO.File]::ReadLines($file)) {
            $fields = $line.Split(',')
            if ($fields.Count -ne 4 -or $fields[0] -notmatch '^\d{18}$' -or $fields[1] -ne $Drive) { continue }
            $ticks = [long] $fields[0]
            if ($ticks -lt $start -or $ticks -gt $now.Ticks) { continue }
            $gb = 0.0; $percent = 0.0
            $culture = [Globalization.CultureInfo]::InvariantCulture
            if (![double]::TryParse($fields[2], [Globalization.NumberStyles]::Float, $culture, [ref] $gb) -or
                ![double]::TryParse($fields[3], [Globalization.NumberStyles]::Float, $culture, [ref] $percent) -or
                [double]::IsNaN($gb) -or [double]::IsInfinity($gb) -or $gb -lt 0 -or $gb -gt 1000000000 -or
                [double]::IsNaN($percent) -or [double]::IsInfinity($percent) -or $percent -lt 0 -or $percent -gt 100) { continue }
            $bucket = [math]::Floor(($ticks - $start) / $interval)
            if (!$buckets.ContainsKey($bucket) -or $ticks -gt $buckets[$bucket].Ticks) {
                $buckets[$bucket] = @{ Ticks = $ticks; GB = $gb; Percent = $percent }
            }
        }
    }
    foreach ($key in ($buckets.Keys | Sort-Object)) {
        $point = $buckets[$key]
        [pscustomobject] @{
            Timestamp = [datetime]::new($point.Ticks, [DateTimeKind]::Utc).ToLocalTime()
            Drive = $Drive.ToUpperInvariant(); DriveFreeGB = $point.GB; DriveFreePercent = $point.Percent
        }
    }
}

function Initialize-Archive {
    $state.ArchiveHours = 24
    $state.ArchiveData = @()
    $state.DriveArchiveData = @()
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
    $grid.Rows = 3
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
    $signals.DriveFreeGB = @('Free space', '#FFC478', ' GB')
    $driveBox = Import-Layout 'Plot'
    $state.DriveArchiveTitle = $driveBox.FindName('Title')
    $state.DriveArchiveTitle.Text = 'Watched drive free space'
    $state.DriveArchiveLegend = $driveBox.FindName('Legend')
    $state.DriveArchiveNote = New-Label 'Waiting for locally saved drive readings.' 13 '#AAB9CF'
    $state.DriveArchiveNote.TextWrapping = 'Wrap'
    $state.DriveArchiveLegend.Children.Add($state.DriveArchiveNote) | Out-Null
    $state.DriveArchiveCanvas = $driveBox.FindName('Chart')
    Enable-ChartInspection $state.DriveArchiveCanvas
    $grid.Children.Add($driveBox) | Out-Null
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
    $drive = if ($state.Settings.WatchDrive) { $state.Settings.WatchDrive } else { $env:SystemDrive }
    $state.DriveArchiveTitle.Text = "Drive $drive free space (GB)"
    $drivePoints = if ($state.Settings.Retain) { @($state.DriveArchiveData) } else { @() }
    $state.DriveArchiveNote.Text = if (!$state.Settings.Retain) { 'Local history is off. Existing files are kept.' }
        elseif (!$drivePoints.Count) { 'No saved readings for this drive yet.' }
        elseif ($drivePoints.Count -eq 1) { 'One reading saved. More readings will show a trend.' }
        else {
            $delta = $drivePoints[-1].DriveFreeGB - $drivePoints[0].DriveFreeGB
            '{0} points  /  {1:MMM d HH:mm} to {2:MMM d HH:mm}  /  Change {3:+0.##;-0.##;0} GB free' -f
                $drivePoints.Count, $drivePoints[0].Timestamp, $drivePoints[-1].Timestamp, $delta
        }
    Show-Chart $state.DriveArchiveCanvas @('DriveFreeGB') $drivePoints -WindowSeconds ($state.ArchiveHours * 3600) -GapSeconds ($interval * 120 + 10)
}
