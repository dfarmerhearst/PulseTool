## Inventory graphics. These small comparison bars summarize the original
## snapshot. Click one to look up its label in the table below.

function New-StatusStyle {
    param ($Column, $BaseStyle)

    ## Let WPF color recurring values as rows scroll in and out of view.
    ## The text is always present, so color is never the only indicator.
    $colors = @{
        '#63E6C1' = 'Running', 'OK', 'Healthy', 'Ready', 'Enabled', 'Up', 'Active', 'Connected'
        '#FFC478' = 'Warning', 'Unavailable', 'Stop / Restart', 'Start', 'Run / Disable', 'Enable'
        '#FF8EAD' = 'Error', 'Critical', 'Unhealthy'
        '#99ADC7' = 'Read only', 'Unknown', 'Stopped', 'Down'
    }
    $style = [Windows.Style]::new([Windows.Controls.TextBlock], $BaseStyle)
    foreach ($color in $colors.Keys) {
        foreach ($status in $colors[$color]) {
            $trigger = [Windows.DataTrigger]::new()
            $trigger.Binding = [Windows.Data.Binding]::new($Column)
            $trigger.Value = $status
            $foreground = [Windows.Setter]::new([Windows.Controls.TextBlock]::ForegroundProperty, [Windows.Media.Brush] $color)
            $trigger.Setters.Add($foreground)
            $style.Triggers.Add($trigger)
        }
    }
    return $style
}

function Set-BreakdownSize {
    ## Leave room for the selected row's details on small laptop screens.
    $show = $ui.Inventory.ActualHeight -ge 560 -and $ui.Breakdown.Children.Count -gt 0
    $ui.Breakdown.Visibility = if ($show) { 'Visible' } else { 'Collapsed' }
}

function Add-ComparisonBar {
    param ([string] $Title, [string] $Value, [double] $Ratio, [string] $Hint)

    $colors = '#4DE3BA', '#AD96FF', '#55B8FF', '#FFC478'
    $color = $colors[$ui.Breakdown.Children.Count % $colors.Count]
    $button = [Windows.Controls.Button]::new()
    $button.Tag = $Title
    $button.ToolTip = "$Hint. Click to search for $Title."
    $button.HorizontalContentAlignment = 'Stretch'
    $button.Margin = '5,0'
    $button.Padding = '13,11'
    $button.Background = '#131C2A'
    $button.BorderBrush = '#243044'
    $button.Add_Click({
        $ui.Search.Text = $this.Tag
        $ui.Search.Focus() | Out-Null
        $ui.Search.SelectAll()
    })

    $content = [Windows.Controls.DockPanel]::new()
    $bar = [Windows.Controls.ProgressBar]::new()
    $bar.Height = 5
    $bar.BorderThickness = '0'
    $bar.Margin = '0,10,0,0'
    $bar.Foreground = $color
    $bar.Background = '#28364B'
    $bar.Value = $Ratio * 100
    [Windows.Controls.DockPanel]::SetDock($bar, 'Bottom')
    $content.Children.Add($bar) | Out-Null

    $number = New-Label $Value 14 $color
    $number.FontWeight = 'SemiBold'
    $number.Margin = '10,0,0,0'
    [Windows.Controls.DockPanel]::SetDock($number, 'Right')
    $content.Children.Add($number) | Out-Null
    $content.Children.Add((New-Label $Title 14)) | Out-Null
    $button.Content = $content
    $ui.Breakdown.Children.Add($button) | Out-Null
}

function Show-Breakdown {
    $ui.Breakdown.Children.Clear()
    if (!$state.Rows.Count) { return }

    if ($state.View -eq 'Storage') {
        $volumes = $state.Rows | Where-Object { $null -ne $_.'Used %' } | Select-Object -First 4
        foreach ($row in $volumes) {
            $caption = '{0}% used  /  {1} free' -f $row.'Used %', $row.'Free space'
            Add-ComparisonBar $row.Device $caption ($row.'Used %' / 100) 'Used share of this volume'
        }
    }
    elseif ($state.View -eq 'Processes') {
        ## Processes arrive in descending memory order. Compare the largest
        ## four against the size of the biggest individual working set.
        $largest = [math]::Max(1.0, [double] $state.Rows[0].'Memory (MB)')
        foreach ($row in ($state.Rows | Select-Object -First 4)) {
            $mb = $row.'Memory (MB)'
            $caption = '{0:N0} MB' -f $mb
            Add-ComparisonBar $row.Name $caption ($mb / $largest) "PID $($row.PID), relative to the largest working set"
        }
    }
    else {
        $groupKeys = @{
            Hardware = 'Category'; Network = 'Status'; Devices = 'Class'
            Software = 'Scope'; Startup = 'Location'; Services = 'Status'
            Tasks = 'State'; Security = 'Status'; Updates = 'Installed'
            Events = 'Level'; Printers = 'Status'; Power = 'Status'
            USB = 'Class'; UsbChanges = 'Action'; Drivers = 'Provider'; Health = 'Status'
            Jobs = 'Status'; Groups = 'Group'; Users = 'Status'; Features = 'Status'
            Connections = 'Protocol'; Firewall = 'Action'; SignIns = 'Hour'; Shares = 'Kind'
            WiFi = 'Status'; Protection = 'Status'; Alerts = 'Source'; DriveHealth = 'Status'
        }
        $field = $groupKeys[$state.View]
        $groups = $state.Rows | Group-Object -Property $field |
            Where-Object { $_.Name } | Sort-Object Count -Descending | Select-Object -First 4
        foreach ($group in $groups) {
            $share = $group.Count / $state.Rows.Count
            $hint = '{0} / {1:P1} of the full snapshot' -f $field, $share
            Add-ComparisonBar $group.Name $group.Count $share $hint
        }
    }
    Set-BreakdownSize
}
