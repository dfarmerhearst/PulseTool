## Preferences are plain JSON values, never executable commands. The page
## uses the same validation for saved settings and for edits in the window.
$palettes = @{
    Midnight = @('#0B1019','#101723','#131C2A','#4DE3BA','#17393D')
    Cyberpunk = @('#130D22','#1F1432','#251C3E','#FF83E1','#4B2357')
    Matrix = @('#06110C','#091D13','#0E251C','#69F591','#17482F')
    Arctic = @('#132335','#19324A','#203D58','#9DEAFF','#265572')
}
$defaultSettings = [ordered] @{
    Theme = 'Midnight'
    Interval = 2
    Opacity = 100
    CpuLimit = 95
    CpuSeconds = 300
    MemoryLimit = 90
    DiskFree = 10
    GpuLimit = 85
    CrashLimit = 3
    SignInLimit = 10
    SecurityWatch = $true
    Service = ''
    ExtraSensors = $true
    Retain = $true
    Notify = $true
    TrayMinimize = $false
    ShowCPU = $true
    ShowMemory = $true
    ShowGPU = $true
    ShowDrive = $true
}
$numericSettings = @{
    Interval = @(1,10); Opacity = @(55,100); CpuLimit = @(1,100)
    CpuSeconds = @(1,3600); MemoryLimit = @(1,100); DiskFree = @(1,99)
    GpuLimit = @(1,125); CrashLimit = @(2,100)
    SignInLimit = @(1,100)
}

function ConvertTo-Preferences {
    param ($Values)
    $result = @{}
    foreach ($key in $defaultSettings.Keys) {
        $value = $Values.$key
        if ($null -eq $value) { $value = $defaultSettings[$key] }
        if ($numericSettings[$key]) {
            $min, $max = $numericSettings[$key]
            if ("$value" -notmatch '^\d{1,4}$' -or [int] $value -lt $min -or [int] $value -gt $max) {
                throw "$key must be a whole number from $min to $max."
            }
            $value = [int] $value
        }
        elseif ($key -eq 'Service') {
            $value = ([string] $value).Trim()
            if ($value -notmatch '^[\w .@$()-]{0,128}$') { throw 'Enter an exact local service name, without wildcards.' }
        }
        elseif ($key -eq 'Theme') {
            if (!$palettes.ContainsKey($value)) { throw 'Choose a theme from the list.' }
        }
        elseif ($value -isnot [bool]) { throw "Invalid setting for $key." }
        $result[$key] = $value
    }
    if (!$result.ShowCPU -and !$result.ShowGPU -and !$result.ShowMemory -and !$result.ShowDrive) {
        throw 'Keep at least one overview widget visible.'
    }
    return $result
}

function Read-Preferences {
    $state.SettingsPath = Join-Path $state.DataPath 'preferences.json'
    $state.Settings = ConvertTo-Preferences $defaultSettings
    if (!$SelfTest -and [IO.File]::Exists($state.SettingsPath)) {
        try { $state.Settings = ConvertTo-Preferences ([IO.File]::ReadAllText($state.SettingsPath) | ConvertFrom-Json) }
        catch { $state.StartupNotice = "Using the default settings. $($_.Exception.Message)" }
    }
}

function Set-Preferences {
    $options = $state.Settings
    $palette = $palettes[$options.Theme]
    $keys = 'PageColor','RailColor','PanelColor','Mint','SelectedColor'
    for ($i = 0; $i -lt $keys.Count; $i++) {
        $window.Resources[$keys[$i]] = [Windows.Media.Brush] $palette[$i]
    }
    $window.Opacity = $options.Opacity / 100.0
    $window.Background = $window.Resources['PageColor']
    $ui.Table.RowBackground = $window.Resources['PanelColor']
    $ui.Table.AlternatingRowBackground = $window.Resources['RailColor']
    $signals.CpuPercent[1] = $palette[3]
    $count = 0
    foreach ($name in $state.Cards.Keys) {
        $visible = $options["Show$name"]
        $state.Cards[$name].Box.Visibility = if ($visible) { 'Visible' } else { 'Collapsed' }
        if ($visible) { $count++ }
    }
    $ui.MetricCards.Columns = $count
    $state.Cards.CPU.Arc.Stroke = $window.Resources['Mint']
    $state.Cards.CPU.Box.FindName('Symbol').Stroke = $window.Resources['Mint']
    $ui.ActivityLegend.Children[0].Fill = $window.Resources['Mint']
    $state.Plots[0].Legend.Children[0].Fill = $window.Resources['Mint']
    $state.Range = [int] $state.Range
    $state.Redraw = $true
}

function Initialize-Preferences {
    $state.Editors = @{}
    $scroll = [Windows.Controls.ScrollViewer]::new()
    $scroll.VerticalScrollBarVisibility = 'Auto'
    $body = [Windows.Controls.StackPanel]::new()
    $scroll.Content = $body
    $ui.Settings.Children.Add($scroll) | Out-Null
    $bar = [Windows.Controls.DockPanel]::new()
    $save = [Windows.Controls.Button]::new()
    $save.Content = 'Apply and save'
    $state.ApplySettings = $save
    [Windows.Controls.DockPanel]::SetDock($save, 'Right')
    $bar.Children.Add($save) | Out-Null
    $bar.Children.Add((New-Label 'Customize this Windows account' 19)) | Out-Null
    $bar.Margin = '0,0,16,6'
    $body.Children.Add($bar) | Out-Null

    $sections = [ordered] @{
        'Appearance and sampling' = [ordered] @{
            Theme = 'Color theme'; Interval = 'Refresh interval (1-10 seconds)'
            Opacity = 'Window opacity (55-100%)'; ExtraSensors = 'Query optional GPU and thermal sensors'
            Retain = 'Save numeric history and alert log locally'; TrayMinimize = 'Hide in the tray when minimized'
        }
        'Overview widgets' = [ordered] @{
            ShowCPU = 'Processor'; ShowMemory = 'Memory'; ShowGPU = 'Graphics'; ShowDrive = 'System drive'
        }
        'Alerts' = [ordered] @{
            CpuLimit = 'CPU at or above (%)'; CpuSeconds = 'Sustained CPU time (seconds)'
            MemoryLimit = 'Memory at or above (%)'; DiskFree = 'Drive space at or below (% free)'
            GpuLimit = 'GPU temperature at or above (C)'; CrashLimit = 'Crashes per app in 10 minutes'
            Service = 'Watch service name (optional)'; Notify = 'Desktop notifications'
            SecurityWatch = 'Watch firewall and failed sign-ins'; SignInLimit = 'Failed sign-ins in 10 min (1-100)'
        }
    }
    foreach ($section in $sections.Keys) {
        $box = [Windows.Controls.Border]::new()
        $box.Style = $window.Resources['Card']
        $box.Margin = '0,6,16,6'
        $dock = [Windows.Controls.DockPanel]::new()
        $title = New-Label $section 16 '#70E7CD'
        $title.Margin = '0,0,0,7'
        [Windows.Controls.DockPanel]::SetDock($title, 'Top')
        $dock.Children.Add($title) | Out-Null
        $grid = [Windows.Controls.Primitives.UniformGrid]::new()
        $grid.Columns = 2
        foreach ($key in $sections[$section].Keys) {
            $row = [Windows.Controls.DockPanel]::new()
            $row.Margin = '0,4,21,4'
            if ($key -eq 'Theme') {
                $editor = [Windows.Controls.ComboBox]::new()
                $editor.ItemsSource = @('Midnight','Cyberpunk','Matrix','Arctic')
                $editor.Width = 113
            }
            elseif ($defaultSettings[$key] -is [bool]) {
                $editor = [Windows.Controls.CheckBox]::new()
                $editor.VerticalAlignment = 'Center'
            }
            else {
                $editor = [Windows.Controls.TextBox]::new()
                $editor.Background = '#0D1626'
                $editor.BorderBrush = '#33455C'
                $editor.Foreground = 'White'
                $editor.CaretBrush = 'White'
                $editor.Width = if ($key -eq 'Service') { 125 } else { 72 }
            }
            $editor.Padding = '5,4'
            $editor.ToolTip = $sections[$section][$key]
            [Windows.Controls.DockPanel]::SetDock($editor, 'Right')
            $row.Children.Add($editor) | Out-Null
            $label = New-Label $sections[$section][$key] 13
            $label.TextWrapping = 'Wrap'
            $label.Margin = '0,0,8,0'
            $row.Children.Add($label) | Out-Null
            $grid.Children.Add($row) | Out-Null
            $state.Editors[$key] = $editor
        }
        $dock.Children.Add($grid) | Out-Null
        $box.Child = $dock
        $body.Children.Add($box) | Out-Null
    }
    $help = New-Label "Pulse saves one numeric reading per minute for up to 30 days of charts, plus the last 200 alerts. Disabling storage stops future writes. Existing files remain in $($state.DataPath). Gaming recordings are saved separately." 13 '#A6B7CE'
    $help.TextWrapping = 'Wrap'
    $help.Margin = '0,8,25,10'
    $body.Children.Add($help) | Out-Null
    $save.Add_Click({
        try {
            $values = @{}
            foreach ($key in $state.Editors.Keys) {
                $editor = $state.Editors[$key]
                $values[$key] = if ($key -eq 'Theme') { $editor.SelectedItem }
                    elseif ($editor -is [Windows.Controls.CheckBox]) { $editor.IsChecked }
                    else { $editor.Text }
            }
            $settings = ConvertTo-Preferences $values
            if (!$SelfTest) {
                [IO.Directory]::CreateDirectory($state.DataPath) | Out-Null
                [IO.File]::WriteAllText($state.SettingsPath, ($settings | ConvertTo-Json))
            }
            $state.Settings = $settings
            $state.NextWatch = $state.NextSample = 0
            $state.HighSince = $null
            $state.AlertFlags.Clear()
            Set-Preferences
            if ($state.Hud) { $state.Hud.Opacity = $state.Settings.Opacity / 100.0 }
            Show-Notice 'Settings applied. New thresholds take effect on the next reading.'
        }
        catch { Show-Notice $_.Exception.Message }
    })
}

function Show-Preferences {
    foreach ($key in $state.Editors.Keys) {
        $editor = $state.Editors[$key]
        if ($key -eq 'Theme') { $editor.SelectedItem = $state.Settings.Theme }
        elseif ($editor -is [Windows.Controls.CheckBox]) { $editor.IsChecked = $state.Settings[$key] }
        else { $editor.Text = $state.Settings[$key] }
    }
}
