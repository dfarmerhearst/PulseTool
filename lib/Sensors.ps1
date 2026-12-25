## The sensor page shares the overview's existing readings. Opening a graph
## never starts a second sampler. Missing drivers leave a gap in a trace.

function Initialize-Sensors {
    $root = [Windows.Controls.DockPanel]::new()
    $tabs = [Windows.Controls.StackPanel]::new()
    $tabs.Orientation = 'Horizontal'
    $tabs.Margin = '0,0,0,14'
    [Windows.Controls.DockPanel]::SetDock($tabs, 'Top')
    foreach ($label in 'CPU cores','Graphics','Thermals','Power','Hardware map') {
        $button = New-Button $label
        $button.Add_Click({ Set-SensorPanel $this.Content })
        $button.Margin = '0,0,5,0'
        $tabs.Children.Add($button) | Out-Null
    }
    $state.SensorTabs = $tabs
    $state.SensorPanel = [Windows.Controls.Grid]::new()
    $root.Children.Add($tabs) | Out-Null
    $root.Children.Add($state.SensorPanel) | Out-Null
    $ui.Sensors.Children.Add($root) | Out-Null
    $ui.Sensors.Add_SizeChanged({ $state.Redraw = $true })
    $state.PlanStats = @{}
    Set-SensorPanel 'CPU cores'
}

function New-SensorCard {
    param ($Title, $Field, $Suffix)

    $box = [Windows.Controls.Border]::new()
    $box.Style = $window.Resources['Card']
    $box.Margin = '6'
    $stack = [Windows.Controls.StackPanel]::new()
    $stack.Children.Add((New-Label $Title 13 '#A6B6CD')) | Out-Null
    $value = New-Label '...' 25 '#4DE3BA'
    $value.FontWeight = 'SemiBold'
    $stack.Children.Add($value) | Out-Null
    $box.Child = $stack
    $state.SensorFields[$Field] = @{ Value = $value; Unit = $Suffix }
    return $box
}

function Set-SensorPanel {
    param ($Mode)

    $state.SensorMode = $Mode
    foreach ($tab in $state.SensorTabs.Children) {
        $tab.Foreground = if ($tab.Content -eq $Mode) { '#66F5D0' } else { '#A8B8D1' }
        $tab.Background = if ($tab.Content -eq $Mode) { '#1A4248' } else { 'Transparent' }
    }
    $state.SensorPanel.Children.Clear()
    $state.SensorFields = @{}
    $state.SensorPlots = @()
    $state.CoreTiles = @()
    $panel = [Windows.Controls.DockPanel]::new()
    $state.SensorPanel.Children.Add($panel) | Out-Null
    $state.SensorHint = New-Label '' 13 '#A7BDD7'
    $state.SensorHint.TextWrapping = 'Wrap'
    $state.SensorHint.Margin = '0,9,0,1'
    [Windows.Controls.DockPanel]::SetDock($state.SensorHint, 'Bottom')
    $panel.Children.Add($state.SensorHint) | Out-Null

    if ($Mode -eq 'CPU cores') {
        $scroll = [Windows.Controls.ScrollViewer]::new()
        $scroll.VerticalScrollBarVisibility = 'Auto'
        $state.CoreGrid = [Windows.Controls.Primitives.UniformGrid]::new()
        $state.CoreGrid.Columns = 4
        $scroll.Content = $state.CoreGrid
        $panel.Children.Add($scroll) | Out-Null
    }
    elseif ($Mode -eq 'Hardware map') {
        ## Each branch goes directly to a detailed source of information.
        $map = [Windows.Controls.Grid]::new()
        $links = @('Hardware','Sensors','Devices','Storage','Power','Network','USB','Printers','DriveHealth')
        $layout = [Windows.Controls.Primitives.UniformGrid]::new()
        $layout.Columns = $layout.Rows = 3
        $lines = [Windows.Controls.Canvas]::new()
        $map.Children.Add($lines) | Out-Null
        $map.Children.Add($layout) | Out-Null
        foreach ($key in $links) {
            $stack = [Windows.Controls.StackPanel]::new()
            $icon = New-Label ([char] $pages[$key][1]) 32 '#59E1C5'
            $icon.FontFamily = 'Segoe Fluent Icons, Segoe MDL2 Assets'
            $icon.HorizontalAlignment = 'Center'
            $icon.Margin = '0,0,0,9'
            $stack.Children.Add($icon) | Out-Null
            $stack.Children.Add((New-Label $pages[$key][0] 16)) | Out-Null
            $button = [Windows.Controls.Button]::new()
            $button.Content = $stack
            $button.Tag = $key
            $button.Margin = '20,12'
            $button.Add_Click({
                if ($this.Tag -eq 'Sensors') { Set-SensorPanel 'Graphics' }
                else { Show-Page $this.Tag }
            })
            $layout.Children.Add($button) | Out-Null
        }
        $lines.Add_SizeChanged({
            $this.Children.Clear()
            for ($i = 0; $i -lt 9; $i++) {
                $path = [Windows.Shapes.Line]::new()
                $path.X1 = $this.ActualWidth / 2
                $path.Y1 = $this.ActualHeight / 2
                $path.X2 = $this.ActualWidth * (($i % 3) + 0.5) / 3
                $path.Y2 = $this.ActualHeight * ([math]::Floor($i / 3) + 0.5) / 3
                $path.Stroke = '#397A7C'
                $path.StrokeThickness = 2
                $this.Children.Add($path) | Out-Null
            }
        })
        $state.SensorHint.Text = 'Explore components and diagnostics. Connections group related views and do not represent physical wiring.'
        $panel.Children.Add($map) | Out-Null
    }
    else {
        $spec = switch ($Mode) {
            'Graphics' {
                @{
                    Cards = @(@('GPU load','GpuPercent','%'),@('Video memory','VramUsedMB',' MiB'),@('Graphics clock','GpuClockMHz',' MHz'),@('Fan speed','FanPercent','%'))
                    Plots = [ordered] @{ 'Utilization' = @('GpuPercent','VramPercent'); 'Temperature' = @('GpuTemp'); 'Board power' = @('GpuWatts'); 'Cooling' = @('FanPercent') }
                }
            }
            'Thermals' {
                @{
                    Cards = @(@('GPU','GpuTemp',' C'),@('CPU package','CpuTemp',' C'),@('Hottest ACPI zone','ZoneTemp',' C'),@('GPU fan','FanPercent','%'))
                    Plots = [ordered] @{ 'Temperatures' = @('GpuTemp','CpuTemp','ZoneTemp'); 'Fan and load' = @('FanPercent','GpuPercent') }
                }
            }
            'Power' {
                @{
                    Cards = @(@('GPU power','GpuWatts',' W'),@('CPU package','CpuWatts',' W'),@('Battery','BatteryPercent','%'),@('GPU energy','GpuWh',' Wh'))
                    Plots = [ordered] @{ 'Component power' = @('GpuWatts','CpuWatts') }
                }
            }
        }
        $cards = [Windows.Controls.Primitives.UniformGrid]::new()
        $cards.Margin = '-6,0,-6,0'
        $cards.Rows = 1
        [Windows.Controls.DockPanel]::SetDock($cards, 'Top')
        $panel.Children.Add($cards) | Out-Null
        foreach ($card in $spec.Cards) {
            $cards.Children.Add((New-SensorCard $card[0] $card[1] $card[2])) | Out-Null
        }
        if ($Mode -eq 'Power') {
            $state.PowerSummary = New-Label '' 14 '#BDCBDF'
            $state.PowerSummary.TextWrapping = 'Wrap'
            $state.PowerSummary.Margin = '0,10,0,6'
            [Windows.Controls.DockPanel]::SetDock($state.PowerSummary, 'Bottom')
            $panel.Children.Add($state.PowerSummary) | Out-Null
        }
        $plots = [Windows.Controls.Primitives.UniformGrid]::new()
        $plots.Columns = [math]::Min(2, $spec.Plots.Count)
        $plots.Margin = '-6,0,-6,0'
        foreach ($title in $spec.Plots.Keys) {
            $plot = Import-Layout 'Plot'
            $plot.FindName('Title').Text = $title
            $legend = $plot.FindName('Legend')
            Add-ChartLegend $legend $spec.Plots[$title]
            $canvas = $plot.FindName('Chart')
            Enable-ChartInspection $canvas
            $state.SensorPlots += @{ Canvas = $canvas; Fields = $spec.Plots[$title] }
            $plots.Children.Add($plot) | Out-Null
        }
        $panel.Children.Add($plots) | Out-Null
    }
    $state.Redraw = $true
}

function Add-PlanReading {
    param ($Reading)

    ## Integrate watts over elapsed time to estimate watt-hours. Never
    ## extrapolate through a sleep or a long break in telemetry.
    $old = $state.LastPower
    $state.LastPower = $Reading
    if (!$Reading.ActivePlan -or $null -eq $Reading.GpuWatts) { return }
    $name = $Reading.ActivePlan
    if (!$state.PlanStats[$name]) { $state.PlanStats[$name] = @{ Seconds = 0.0; Wh = 0.0 } }
    if (!$old -or $old.ActivePlan -ne $name -or $null -eq $old.GpuWatts) { return }
    $elapsed = ($Reading.Timestamp - $old.Timestamp).TotalSeconds
    if ($elapsed -le 0 -or $elapsed -gt 3 * $state.Settings.Interval) { return }
    $state.PlanStats[$name].Seconds += $elapsed
    $state.PlanStats[$name].Wh += ($old.GpuWatts + $Reading.GpuWatts) * 0.5 * $elapsed / 3600
}

function Update-CoreGrid {
    param ($Latest, $Samples)

    if (!$Latest.Cores.Count) {
        $state.SensorHint.Text = 'Per-processor performance counters are unavailable in this session.'
        $state.CoreGrid.Children.Clear()
        $state.CoreTiles = @()
        return
    }
    $state.SensorHint.Text = "$($Latest.CpuName)  /  $($Latest.Cores.Count) logical processors  /  One minute of activity"
    ## A processor can change identity while the total count stays the same.
    ## Rebuild its label and chart together so they never describe an old CPU.
    $topologyChanged = $state.CoreTiles.Count -ne $Latest.Cores.Count
    if (!$topologyChanged) {
        for ($i = 0; $i -lt $Latest.Cores.Count; $i++) {
            if ($state.CoreTiles[$i].Name -ne $Latest.Cores[$i].Name) {
                $topologyChanged = $true
                break
            }
        }
    }
    if ($topologyChanged) {
        $state.CoreGrid.Children.Clear()
        $state.CoreTiles = @()
        foreach ($core in $Latest.Cores) {
            $box = [Windows.Controls.Border]::new()
            $box.Style = $window.Resources['Card']
            $box.Margin = '4'
            $box.Padding = '12,8'
            $box.Height = 93
            $box.ToolTip = 'Windows processor group and logical CPU ' + $core.Name
            $dock = [Windows.Controls.DockPanel]::new()
            $header = [Windows.Controls.DockPanel]::new()
            $value = New-Label '' 14 '#4DE3BA'
            [Windows.Controls.DockPanel]::SetDock($value, 'Right')
            $header.Children.Add($value) | Out-Null
            $header.Children.Add((New-Label ('CPU ' + $core.Name.Replace(',', ' / ')) 13)) | Out-Null
            [Windows.Controls.DockPanel]::SetDock($header, 'Top')
            $dock.Children.Add($header) | Out-Null
            $canvas = [Windows.Controls.Canvas]::new()
            $canvas.Margin = '4,5,4,4'
            $dock.Children.Add($canvas) | Out-Null
            $box.Child = $dock
            $state.CoreGrid.Children.Add($box) | Out-Null
            $state.CoreTiles += @{ Name = $core.Name; Value = $value; Canvas = $canvas }
        }
        $state.CoreGrid.UpdateLayout()
    }
    for ($i = 0; $i -lt $Latest.Cores.Count; $i++) {
        $tile = $state.CoreTiles[$i]
        $core = $Latest.Cores[$i]
        $color = if ($core.CpuPercent -ge 90) { '#FF8EAD' } elseif ($core.CpuPercent -ge 70) { '#FFC478' } else { '#4DE3BA' }
        $tile.Value.Text = Format-Reading $core.CpuPercent '%'
        $tile.Value.Foreground = $color
        $canvas = $tile.Canvas
        $canvas.Children.Clear()
        $points = [Windows.Media.PointCollection]::new()
        $prior = $null
        foreach ($reading in $Samples) {
            ## A missing or changed CPU breaks the line even for a short gap.
            if ($reading.Cores.Count -le $i -or $reading.Cores[$i].Name -ne $core.Name -or
                $null -eq $reading.Cores[$i].CpuPercent) {
                Add-Trace $canvas $points $color $canvas.ActualHeight
                $points = [Windows.Media.PointCollection]::new()
                $prior = $null
                continue
            }
            if ($prior -and ($reading.Timestamp - $prior).TotalSeconds -gt 3 * $state.Settings.Interval) {
                Add-Trace $canvas $points $color $canvas.ActualHeight
                $points = [Windows.Media.PointCollection]::new()
            }
            $prior = $reading.Timestamp
            $x = $canvas.ActualWidth * (1 - ($Latest.Timestamp - $reading.Timestamp).TotalSeconds / 60)
            $y = $canvas.ActualHeight * (1 - $reading.Cores[$i].CpuPercent / 100)
            $points.Add([Windows.Point]::new($x, $y))
        }
        Add-Trace $canvas $points $color $canvas.ActualHeight
    }
}

function Update-SensorView {
    if (!$state.History.Count -or $state.SensorMode -eq 'Hardware map') { return }
    $latest = $state.History[-1]
    $minute = $latest.Timestamp.AddSeconds(-60)
    $samples = @(foreach ($reading in $state.History) { if ($reading.Timestamp -ge $minute) { $reading } })
    if ($state.SensorMode -eq 'CPU cores') { Update-CoreGrid $latest $samples; return }
    foreach ($key in $state.SensorFields.Keys) {
        $field = $state.SensorFields[$key]
        $value = $latest.$key
        if ($key -eq 'GpuWh' -and $latest.ActivePlan) { $value = $state.PlanStats[$latest.ActivePlan].Wh }
        $field.Value.Text = Format-Reading $value $field.Unit '0.##'
        $field.Value.ToolTip = $field.Value.Text
        if ($key -like '*Temp') {
            $field.Value.Foreground = if ($value -ge $state.Settings.GpuLimit) { '#FF8EAD' }
                elseif ($value -ge ($state.Settings.GpuLimit - 10)) { '#FFC478' } else { '#4DE3BA' }
        }
    }
    foreach ($plot in $state.SensorPlots) {
        Show-Chart $plot.Canvas $plot.Fields $samples -WindowSeconds 60
    }
    $state.SensorHint.Text = switch ($state.SensorMode) {
        'Graphics' {
            $capacity = Format-Reading $latest.VramTotalMB ' MiB'
            "$($latest.GpuName)  /  VRAM capacity $capacity  /  Load uses the busiest Windows engine. Other sensors use the first NVIDIA card."
        }
        'Thermals' {
            'Colors use your GPU alert threshold as a visual reference. CPU package needs a running LibreHardwareMonitor provider. ACPI measures firmware zones.'
        }
        'Power' {
            $stats = foreach ($name in $state.PlanStats.Keys) {
                $plan = $state.PlanStats[$name]
                if ($plan.Seconds -gt 0) {
                    '{0}   /   {1:0.#} W average GPU   /   {2:0.##} Wh in {3:0} s' -f $name, ($plan.Wh * 3600 / $plan.Seconds), $plan.Wh, $plan.Seconds
                }
            }
            $state.PowerSummary.Text = $stats -join [Environment]::NewLine
            "Active plan   $($latest.ActivePlan)   /   Estimates cover this session's sampled components only. Use Power to switch plans."
        }
    }
}
