## Dashboard setup. Build the repeating parts once, then change their text
## and shapes in place. All WPF controls belong to the main UI thread.

function Import-Layout {
    param (
        [Parameter(Mandatory)]
        [ValidateSet('Shell', 'Metric', 'Plot', 'Gaming', 'Learn', 'Maintenance', 'Connectivity', 'Support', 'Comparison', 'ExpectedApps', 'Assistant')]
        [string] $Name
    )

    ## Layouts are part of the installation; callers cannot supply a path.
    [xml] $markup = Get-Content -LiteralPath (Join-Path $appRoot "ui\$Name.xaml") -Raw
    $reader = [System.Xml.XmlNodeReader]::new($markup)
    try { [Windows.Markup.XamlReader]::Load($reader) }
    finally { $reader.Close() }
}

function New-Label {
    param ($Text, $Size = 14, $Color = '#E0E9F6')

    $label = [Windows.Controls.TextBlock]::new()
    $label.Text = $Text
    $label.FontSize = $Size
    $label.Foreground = $Color
    $label.VerticalAlignment = 'Center'
    $label.TextTrimming = 'CharacterEllipsis'
    return $label
}

function New-Button {
    param ($Text, $StyleName = 'Flat')

    $button = [Windows.Controls.Button]::new()
    $button.Content = $Text
    $button.Style = $window.Resources[$StyleName]
    return $button
}

function Add-MetricCard {
    param ($Key, $Label, $Color, $Symbol, $Tip)

    ## Each copy of Metric.xaml owns its child controls. Keep references
    ## here for the refresh loop so it does not need to search the window.
    $box = Import-Layout 'Metric'
    $box.FindName('Label').Text = $Label
    $box.FindName('Symbol').Data = [Windows.Media.Geometry]::Parse($Symbol)
    $box.FindName('Symbol').Stroke = $Color
    $box.FindName('Arc').Stroke = $Color
    $box.ToolTip = $Tip
    $state.Cards[$Key] = @{
        Box      = $box
        Gauge    = $box.FindName('Gauge')
        Arc      = $box.FindName('Arc')
        Value    = $box.FindName('Value')
        Subtitle = $box.FindName('Subtitle')
    }
    $ui.MetricCards.Children.Add($box) | Out-Null
}

function Add-Plot {
    param ($Title, [string[]] $Fields)

    $box = Import-Layout 'Plot'
    $box.FindName('Title').Text = $Title
    $canvas = $box.FindName('Chart')
    $legend = $box.FindName('Legend')
    Add-ChartLegend $legend $Fields
    Enable-ChartInspection $canvas
    $state.Plots += @{ Canvas = $canvas; Legend = $legend; Fields = $Fields }
    $ui.Plots.Children.Add($box) | Out-Null
}

function Initialize-SummaryGrid {
    param ($Grid, [string[]] $Widths, [int] $Rows)

    foreach ($width in $Widths) {
        $column = [Windows.Controls.ColumnDefinition]::new()
        $column.Width = $width
        $Grid.ColumnDefinitions.Add($column)
    }

    for ($row = 0; $row -lt $Rows; $row++) {
        $Grid.RowDefinitions.Add([Windows.Controls.RowDefinition]::new())
        for ($column = 0; $column -lt $Widths.Count; $column++) {
            $label = New-Label '' 13
            [Windows.Controls.Grid]::SetRow($label, $row)
            [Windows.Controls.Grid]::SetColumn($label, $column)
            $Grid.Children.Add($label) | Out-Null
        }
    }
}

function Set-ChartRange {
    param ([int] $Seconds)

    $state.Range = $Seconds
    foreach ($panel in @($ui.TimePicker, $ui.DetailTimePicker)) {
        foreach ($button in $panel.Children) {
            if ($button.Tag -eq $Seconds) {
                $button.Foreground = '#74F0CF'
                $button.Background = '#193C40'
            }
            else {
                $button.Foreground = '#9DAFC7'
                $button.Background = 'Transparent'
            }
        }
    }
    $state.Redraw = $true
}

function Initialize-Dashboard {
    ## The small paths describe the chip, memory module, graphics card and
    ## drive. Each M starts a stroke and L draws to the following coordinates.
    Add-MetricCard 'CPU' 'CPU' '#4DE3BA' 'M5,5 H19 V19 H5 Z M9,9 H15 V15 H9 Z M8,1 V5 M12,1 V5 M16,1 V5 M8,19 V23 M12,19 V23 M16,19 V23 M1,8 H5 M1,12 H5 M1,16 H5 M19,8 H23 M19,12 H23 M19,16 H23' 'Busy time across all logical processors'
    Add-MetricCard 'Memory' 'Memory' '#AD96FF' 'M1,5 H23 V16 H1 Z M4,16 V19 H20 V16 M8,16 V19 M12,16 V19 M16,16 V19 M6,8 V13 M10,8 V13 M14,8 V13 M18,8 V13' 'Physical memory in use'
    Add-MetricCard 'GPU' 'GPU' '#55B8FF' 'M2,4 H22 V17 H2 Z M8,21 H16 M12,17 V21 M5,13 L10,8 14,12 17,9 19,11' 'Utilization of the busiest graphics engine across adapters'
    Add-MetricCard 'Drive' 'System drive' '#FFC478' 'M2,14 L5,5 H19 L22,14 V20 H2 Z M2,14 H22 M15,17 H17 M18,17 H20' 'Space used on the Windows volume'

    foreach ($panel in @($ui.TimePicker, $ui.DetailTimePicker)) {
        foreach ($minutes in 1, 5, 15) {
            $button = New-Button "$minutes min"
            $button.Tag = $minutes * 60
            $button.FontSize = 12
            $button.Add_Click({ Set-ChartRange $this.Tag })
            $panel.Children.Add($button) | Out-Null
        }
    }
    Set-ChartRange 60
    Add-ChartLegend $ui.ActivityLegend @('CpuPercent', 'MemoryPercent', 'GpuPercent')
    Enable-ChartInspection $ui.ActivityChart
    Enable-ChartInspection $ui.NetworkChart

    Add-Plot 'Processor & graphics' @('CpuPercent', 'GpuPercent')
    Add-Plot 'Physical memory' @('MemoryPercent')
    Add-Plot 'Disk throughput' @('DiskReadMBps', 'DiskWriteMBps')
    Add-Plot 'Network traffic' @('DownloadMbps', 'UploadMbps')

    Initialize-SummaryGrid $ui.Leaders @('2.4*', '1*', '1.1*', '1.3*') 7
    $headers = 'Name', 'PID', 'CPU', 'Memory'
    for ($i = 0; $i -lt $ui.Leaders.Children.Count; $i++) {
        $label = $ui.Leaders.Children[$i]
        if ($i % 4 -ne 0) { $label.TextAlignment = 'Right' }
        if ($i % 4 -eq 2) { $label.Foreground = '#61DFBE' }
        if ($i % 4 -eq 1) { $label.Foreground = '#9FAFC5' }
        if ($i -lt 4) {
            $label.Text = $headers[$i]
            $label.Foreground = '#93A5BC'
            $label.FontSize = 12
            $label.FontWeight = 'SemiBold'
        }
    }

    Initialize-SummaryGrid $ui.Facts @('78', '*') 6
    $fields = 'Model', 'Processor', 'Graphics', 'Windows', 'Uptime', 'Processes'
    for ($i = 0; $i -lt $fields.Count; $i++) {
        $label = $ui.Facts.Children[2 * $i]
        $label.Text = $fields[$i]
        $label.Foreground = '#97A6BD'
        $ui.Facts.Children[2 * $i + 1].TextAlignment = 'Right'
    }
    $ui.ToProcesses.Add_Click({ Show-Page 'Processes' })
    $ui.ToHardware.Add_Click({ Show-Page 'Hardware' })
    $ui.ToNetwork.Add_Click({ Show-Page 'Network' })
}

function Update-Summary {
    param ($Reading, $Leaders)

    $cpuLabel = Format-Reading $Reading.CpuGHz ' GHz' '0.00'
    if (!$Reading.CpuGHz) { $cpuLabel = $Reading.CpuName }
    $memoryLabel = '{0:0.#} / {1:0.#} GB' -f $Reading.MemoryUsedGB, $Reading.MemoryTotalGB
    $diskLabel = '{0}  {1:0.#} / {2:0.#} GB' -f $Reading.SystemDrive, $Reading.SystemDriveUsedGB, $Reading.SystemDriveTotalGB
    if (!$Reading.MemoryTotalGB) { $memoryLabel = 'Memory unavailable' }
    if (!$Reading.SystemDriveTotalGB) { $diskLabel = 'Drive unavailable' }
    Set-GaugeValue $state.Cards.CPU $Reading.CpuPercent $cpuLabel
    Set-GaugeValue $state.Cards.Memory $Reading.MemoryPercent $memoryLabel
    Set-GaugeValue $state.Cards.GPU $Reading.GpuPercent $Reading.GpuName
    Set-GaugeValue $state.Cards.Drive $Reading.SystemDrivePercent $diskLabel
    $ui.Download.Text = Format-Reading $Reading.DownloadMbps ' Mbps' '0.##'
    $ui.Upload.Text = Format-Reading $Reading.UploadMbps ' Mbps' '0.##'

    $uptime = 'Unavailable'
    if ($null -ne $Reading.UptimeSeconds) {
        $span = [TimeSpan]::FromSeconds($Reading.UptimeSeconds)
        $uptime = '{0}d {1:00}h {2:00}m' -f $span.Days, $span.Hours, $span.Minutes
    }
    $facts = $Reading.Model, $Reading.CpuName, $Reading.GpuName, $Reading.OsName, $uptime, $Reading.ProcessCount
    for ($i = 0; $i -lt $facts.Count; $i++) {
        $label = $ui.Facts.Children[2 * $i + 1]
        $label.Text = if ($facts[$i]) { $facts[$i] } else { 'Unavailable' }
        $label.ToolTip = $label.Text
    }

    ## Row zero contains headers. Each process occupies four consecutive cells.
    for ($i = 0; $i -lt 6; $i++) {
        $start = 4 * ($i + 1)
        $values = '', '', '', ''
        if ($i -lt $Leaders.Count) {
            $item = $Leaders[$i]
            $values = $item.Name, $item.Id, ('{0:0.#}%' -f $item.CpuPercent), ('{0:N0} MB' -f $item.MemoryMB)
        }
        for ($j = 0; $j -lt 4; $j++) {
            $cell = $ui.Leaders.Children[$start + $j]
            $cell.Text = $values[$j]
            $cell.ToolTip = $cell.Text
        }
    }
}

function Update-Charts {
    $state.Redraw = $false
    if ($state.View -eq 'Archive') { Update-ArchiveView; return }
    if ($state.View -eq 'Sensors') { Update-SensorView; return }
    if ($state.View -eq 'Gaming') { Resize-Gaming; return }
    ## Only these pages use the shared performance history below. Other
    ## views redraw independently and do not need a filtered copy.
    if ($state.View -notin 'Overview', 'Performance') { return }
    if ($state.History.Count -eq 0) { return }

    $last = $state.History[-1]
    $start = $last.Timestamp.AddSeconds(-$state.Range)
    $visible = @(foreach ($entry in $state.History) {
        if ($entry.Timestamp -ge $start) { $entry }
    })

    if ($state.View -eq 'Overview') {
        Show-Chart $ui.ActivityChart @('CpuPercent', 'MemoryPercent', 'GpuPercent') $visible
        Show-Chart $ui.NetworkChart @('DownloadMbps', 'UploadMbps') $visible
    }
    elseif ($state.View -eq 'Performance') {
        $ui.SampleInfo.Text = '{0} readings   /   Latest at {1:HH:mm:ss}   /   Hover to inspect' -f $visible.Count, $last.Timestamp
        foreach ($plot in $state.Plots) {
            foreach ($item in $plot.Legend.Children) {
                if (!$item.Tag) { continue }
                $key = $item.Tag
                $value = Format-Reading $last.$key $signals[$key][2] '0.##'
                $item.Text = $signals[$key][0] + '  ' + $value
            }
            Show-Chart $plot.Canvas $plot.Fields $visible
        }
    }
}

function Set-DashboardSize {
    ## At lower resolutions shrink the gauges and show fewer complete rows.
    $compact = $ui.WindowEdge.ActualWidth -lt 1160
    foreach ($card in $state.Cards.Values) {
        $card.Gauge.Width = $card.Gauge.Height = if ($compact) { 43 } else { 64 }
        $card.Value.FontSize = if ($compact) { 24 } else { 30 }
    }

    foreach ($grid in @($ui.Leaders, $ui.Facts)) {
        if ($grid.ActualHeight -le 1) { continue }
        $maxRows = [math]::Max(1, [math]::Floor($grid.ActualHeight / 20))
        for ($i = 0; $i -lt $grid.RowDefinitions.Count; $i++) {
            $grid.RowDefinitions[$i].Height = if ($i -lt $maxRows) { '*' } else { '0' }
        }
    }
    $state.Redraw = $true
}
