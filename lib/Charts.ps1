## The graphs use native Windows Presentation Foundation (WPF) shapes.
## No web server, chart library, or downloaded fonts are needed.

$signals = @{
    CpuPercent    = @('CPU',      '#4DE3BA', '%')
    MemoryPercent = @('Memory',   '#AD96FF', '%')
    GpuPercent    = @('GPU',      '#55B8FF', '%')
    DiskReadMBps  = @('Read',     '#FFC478', ' MB/s')
    DiskWriteMBps = @('Write',    '#FF8EAD', ' MB/s')
    DownloadMbps  = @('Download', '#60B6FF', ' Mbps')
    UploadMbps    = @('Upload',   '#FBA86D', ' Mbps')
    GpuTemp       = @('GPU',      '#FFC478', ' C')
    CpuTemp       = @('CPU',      '#4DE3BA', ' C')
    ZoneTemp      = @('ACPI',     '#AD96FF', ' C')
    GpuWatts      = @('GPU',      '#55B8FF', ' W')
    CpuWatts      = @('CPU',      '#4DE3BA', ' W')
    VramPercent   = @('VRAM',     '#F79ECE', '%')
    FanPercent    = @('Fan',      '#AD96FF', '%')
    SystemDrivePercent = @('Drive', '#FFC478', '%')
}

function Format-Reading {
    param ($Value, $Unit = '', $Format = '0.#')

    ## Zero is a valid reading. A dash means Windows supplied no value.
    if ($null -eq $Value) { return [string] [char] 0x2014 }
    return $Value.ToString($Format) + $Unit
}

function Add-ChartLegend {
    param ($Panel, [string[]] $Fields)

    foreach ($field in $Fields) {
        $dot = [Windows.Shapes.Ellipse]::new()
        $dot.Width = $dot.Height = 8
        $dot.Fill = $signals[$field][1]
        $Panel.Children.Add($dot) | Out-Null

        $label = New-Label $signals[$field][0] 13 '#BDCBDF'
        $label.Tag = $field
        $label.Margin = '7,0,19,0'
        $Panel.Children.Add($label) | Out-Null
    }
}

function Set-GaugeValue {
    param ($Card, $Percent, $Subtitle)

    $Card.Value.Text = Format-Reading $Percent '% ' '0'
    $Card.Subtitle.Text = $Subtitle
    $Card.Subtitle.ToolTip = $Subtitle
    ## WPF measures dashes in stroke widths. One long dash covers the
    ## circumference. Offset it to expose just the measured fraction.
    $ring = $Card.Arc
    $circle = [math]::PI * ($ring.Width - $ring.StrokeThickness) / $ring.StrokeThickness
    $ring.StrokeDashArray = [Windows.Media.DoubleCollection]::new([double[]] @($circle, $circle))
    $property = [Windows.Shapes.Shape]::StrokeDashOffsetProperty
    $from = if ($ring.Visibility -eq 'Visible') { $ring.StrokeDashOffset } else { $circle }
    $ring.BeginAnimation($property, $null)
    $ring.StrokeDashOffset = $circle * (1 - [double] $Percent / 100)
    $ring.Visibility = if ($Percent -gt 0) { 'Visible' } else { 'Hidden' }
    if ($Percent -gt 0 -and [Windows.SystemParameters]::ClientAreaAnimation) {
        $duration = [Windows.Duration]::new([TimeSpan]::FromMilliseconds(380))
        $animation = [Windows.Media.Animation.DoubleAnimation]::new($from, $ring.StrokeDashOffset, $duration)
        $animation.DecelerationRatio = 0.7
        $animation.FillBehavior = 'Stop'
        $ring.BeginAnimation($property, $animation)
    }
}

function Add-AxisLabel {
    param ($Canvas, $Text, $X, $Y, $Width = 45, $Align = 'Left')

    $label = New-Label $Text 11 '#889AB3'
    $label.Width = $Width
    $label.TextAlignment = $Align
    [Windows.Controls.Canvas]::SetLeft($label, $X)
    [Windows.Controls.Canvas]::SetTop($label, $Y)
    $Canvas.Children.Add($label) | Out-Null
}

function Add-Trace {
    param ($Canvas, $Points, $Color, $Baseline)

    if ($Points.Count -eq 0) { return }

    ## Close the shape along the baseline for a soft fill. Those extra edges
    ## are invisible. Only the measured points get a solid line between them.
    $geometry = [Windows.Media.StreamGeometry]::new()
    $pen = $geometry.Open()
    $pen.BeginFigure([Windows.Point]::new($Points[0].X, $Baseline), $true, $false)
    $pen.LineTo($Points[0], $false, $false)
    $pen.PolyLineTo($Points, $true, $true)
    $pen.LineTo([Windows.Point]::new($Points[-1].X, $Baseline), $false, $false)
    $pen.Close()
    $geometry.Freeze()

    $path = [Windows.Shapes.Path]::new()
    $path.Data = $geometry
    $path.Stroke = $Color
    $path.StrokeThickness = 2
    $path.StrokeLineJoin = 'Round'
    $path.Fill = [Windows.Media.LinearGradientBrush]::new(
        [Windows.Media.Color] ("#32" + $Color.Substring(1)),
        [Windows.Media.Color] ("#00" + $Color.Substring(1)), 90.0
    )
    $Canvas.Children.Add($path) | Out-Null

    $marker = [Windows.Shapes.Ellipse]::new()
    $marker.Width = $marker.Height = 7
    $marker.Fill = $Color
    [Windows.Controls.Canvas]::SetLeft($marker, $Points[-1].X - 3.5)
    [Windows.Controls.Canvas]::SetTop($marker, $Points[-1].Y - 3.5)
    $Canvas.Children.Add($marker) | Out-Null
}

function Show-Chart {
    param ($Canvas, [string[]] $Fields, [object[]] $Samples,
           [double] $WindowSeconds = $state.Range,
           [double] $GapSeconds = [math]::Max(6.0, 3.0 * $state.Settings.Interval))

    $Canvas.Children.Clear()
    $Canvas.Tag = $null
    $left = 40
    $top = 10
    $width = $Canvas.ActualWidth - $left - 7
    $height = $Canvas.ActualHeight - $top - 27
    if ($width -lt 65 -or $height -lt 20 -or !$Samples.Count) { return }

    ## Use real timestamps, including when a query is slow. Expand the
    ## horizontal scale as data arrives, up to the chosen time window.
    $end = $Samples[-1].Timestamp
    $elapsed = ($end - $Samples[0].Timestamp).TotalSeconds
    $seconds = [math]::Min($WindowSeconds, [math]::Max(10.0, $elapsed))
    $unit = $signals[$Fields[0]][2]
    $peak = 0.0
    $readingsFound = $false
    foreach ($sample in $Samples) {
        foreach ($field in $Fields) {
            if ($null -ne $sample.$field) {
                $readingsFound = $true
                if ($sample.$field -gt $peak) { $peak = $sample.$field }
            }
        }
    }

    ## Percentage scales stay fixed. Traffic and disk speeds use a scale
    ## that follows the busiest point in the visible time window.
    if ($unit -eq '%') {
        $limit = 100
    }
    else {
        $scale = [math]::Pow(10, [math]::Floor([math]::Log10([math]::Max(0.1, $peak))))
        $limit = [math]::Ceiling([math]::Max(0.1, $peak) / $scale) * $scale
    }

    $divisions = if ($height -ge 134) { 4 } elseif ($height -ge 65) { 2 } else { 1 }
    for ($i = 0; $i -le $divisions; $i++) {
        $fraction = $i / $divisions
        $y = $top + $height * (1 - $fraction)
        $number = $limit * $fraction
        $caption = $number.ToString('0.##')
        if ($number -ge 1000) { $caption = ($number / 1000).ToString('0.#') + 'k' }
        if ($unit -eq '%') { $caption += '%' }
        Add-AxisLabel $Canvas $caption 0 ($y - 8) 34 'Right'

        $line = [Windows.Shapes.Line]::new()
        $line.X1 = $left + 4
        $line.X2 = $left + $width
        $line.Y1 = $line.Y2 = $y
        $line.Stroke = '#28354A'
        $line.StrokeDashArray = '3 4'
        $Canvas.Children.Add($line) | Out-Null
    }

    $ticks = if ($width -ge 475) { 4 } elseif ($width -ge 190) { 2 } else { 1 }
    for ($i = 0; $i -le $ticks; $i++) {
        $x = $left + $width * $i / $ticks
        $age = $seconds * (1 - $i / $ticks)
        $caption = if ($i -eq $ticks) { 'Latest' }
                   elseif ($age -ge 86400) { '-' + ($age / 86400).ToString('0.#') + 'd' }
                   elseif ($age -ge 3600) { '-' + ($age / 3600).ToString('0.#') + 'h' }
                   elseif ($age -ge 90) { '-' + ($age / 60).ToString('0.#') + 'm' }
                   else { '-' + $age.ToString('0') + 's' }
        if ($i -eq $ticks) {
            Add-AxisLabel $Canvas $caption ($x - 40) ($top + $height + 8) 42 'Right'
        }
        else {
            Add-AxisLabel $Canvas $caption ($x - 22) ($top + $height + 8) 46 'Center'
        }
    }

    if (!$readingsFound) {
        Add-AxisLabel $Canvas 'No counter data' $left ($top + $height / 2 - 8) $width 'Center'
        return
    }
    $Canvas.Tag = @{ Samples = $Samples; Seconds = $seconds; Left = $left; Width = $width; Fields = $Fields }

    foreach ($field in $Fields) {
        $points = [Windows.Media.PointCollection]::new()
        $lastTime = $null
        foreach ($sample in $Samples) {
            $value = $sample.$field
            ## Never draw a straight line over a long pause or a missing reading.
            if ($null -eq $value -or ($lastTime -and ($sample.Timestamp - $lastTime).TotalSeconds -gt $GapSeconds)) {
                Add-Trace $Canvas $points $signals[$field][1] ($top + $height)
                $points = [Windows.Media.PointCollection]::new()
            }
            if ($null -eq $value) { continue }
            $lastTime = $sample.Timestamp
            $x = $left + $width * (1 - ($end - $lastTime).TotalSeconds / $seconds)
            $y = $top + $height * (1 - $value / $limit)
            $points.Add([Windows.Point]::new($x, $y))
        }
        Add-Trace $Canvas $points $signals[$field][1] ($top + $height)
    }
}

function Enable-ChartInspection {
    param ($Canvas)

    [Windows.Controls.ToolTipService]::SetInitialShowDelay($Canvas, 75)
    [Windows.Controls.ToolTipService]::SetShowDuration($Canvas, 30000)
    $Canvas.Add_MouseMove({
        param ($sender, $eventArgs)

        $chart = $sender.Tag
        if (!$chart) { return }
        $position = ($eventArgs.GetPosition($sender).X - $chart.Left) / $chart.Width
        $target = $chart.Samples[-1].Timestamp.AddSeconds(($position - 1) * $chart.Seconds)

        ## On hover find the closest sample. Use a binary search so even
        ## fifteen minutes of readings are quick to inspect with the mouse.
        $low = 0
        $high = $chart.Samples.Count - 1
        while ($low -lt $high) {
            $mid = [int] [math]::Floor(($low + $high) / 2)
            if ($chart.Samples[$mid].Timestamp -lt $target) { $low = $mid + 1 }
            else { $high = $mid }
        }
        $match = $chart.Samples[$low]
        if ($low -gt 0 -and ($match.Timestamp - $target) -gt ($target - $chart.Samples[$low - 1].Timestamp)) {
            $match = $chart.Samples[$low - 1]
        }
        $lines = @($match.Timestamp.ToString('MMM d   HH:mm:ss'))
        foreach ($field in $chart.Fields) {
            $lines += $signals[$field][0] + '   ' + (Format-Reading $match.$field $signals[$field][2] '0.##')
        }
        $sender.ToolTip = $lines -join [Environment]::NewLine
    })
}
