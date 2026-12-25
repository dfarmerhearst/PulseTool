## The menu is also the page directory. Each entry holds its title,
## a Windows icon number, and (for lists) a matching Windows tool.
$pages = [ordered] @{
    Overview    = @('Overview',        0xE80F)
    Health      = @('Health center',   0xE95E, 'Windows Security')
    Performance = @('Performance',     0xE9D9)
    Sensors     = @('Sensors',         0xE9CA)
    Gaming      = @('Troubleshoot apps', 0xE7FC)
    Archive     = @('History',         0xE81C)
    Alerts      = @('Alerts',          0xEA8F, 'Alert settings')
    Processes   = @('Processes',       0xE9D2, 'Task Manager')
    Hardware    = @('Hardware',        0xE7F8, 'System Information')
    Storage     = @('Storage',         0xEDA2, 'Disk Management')
    DriveHealth = @('Drive health',    0xE9D9, 'Disk Management')
    USB         = @('USB devices',     0xE88E, 'Device Manager')
    UsbChanges  = @('USB activity',    0xE823, 'Device Manager')
    Devices     = @('Devices',         0xE772, 'Device Manager')
    Drivers     = @('Driver history',  0xE81C, 'Event Viewer')
    Power       = @('Power',           0xE945, 'Power options')
    Printers    = @('Printers',        0xE749, 'Printers')
    Jobs        = @('Print queue',     0xE8E9, 'Printers')
    Connectivity= @('Connectivity',    0xE968)
    Network     = @('Network adapters',0xE774, 'Network settings')
    Connections = @('Connections',     0xE839, 'Resource Monitor')
    WiFi        = @('Wi-Fi',           0xE701, 'Wi-Fi settings')
    Shares      = @('Local shares',    0xE8B7, 'Computer Management')
    Security    = @('Security',        0xEA18, 'Windows Security')
    Protection  = @('Protection',      0xE72E, 'Windows Security')
    Firewall    = @('Firewall policy', 0xE83D, 'Advanced firewall')
    SignIns     = @('Failed sign-ins', 0xE77B, 'Event Viewer')
    Maintenance = @('Maintenance',     0xE90F)
    Users       = @('Local accounts',  0xE77B, 'User accounts')
    Groups      = @('Local groups',    0xE716, 'Computer Management')
    Features    = @('Windows features',0xE710, 'Windows features')
    Software    = @('Applications',    0xE71D, 'Installed apps')
    Startup     = @('Startup',         0xE7E8, 'Startup apps')
    Services    = @('Services',        0xE713, 'Services')
    Tasks       = @('Scheduled tasks', 0xE823, 'Task Scheduler')
    Updates     = @('Updates',         0xE895, 'Windows Update')
    Events      = @('Event log',       0xE9D5, 'Event Viewer')
    Tools       = @('Windows tools',   0xE90F)
    Settings    = @('Settings',        0xE713)
}
$liveViews = @('Overview','Performance','Gaming','Sensors','Connectivity')
$adminViews = @('Health','Users','Groups','Features','Jobs','Drivers','USB','DriveHealth')
$defenseViews = @('Connections','Firewall','SignIns','WiFi','Shares','Protection')

## A fixed directory of Windows consoles and Settings pages. The keys are
## button labels. Paths are never read from process names or inventory rows.
$toolDirectory = [ordered] @{
    'Performance & diagnostics' = [ordered] @{
        'Task Manager'       = @('Taskmgr.exe',              'Apps and resource use')
        'Resource Monitor'   = @('resmon.exe',               'Disk, memory and network I/O')
        'Performance Monitor'= @('perfmon.msc',              'Detailed performance counters')
        'System Information' = @('msinfo32.exe',             'Hardware and software report')
        'Event Viewer'       = @('eventvwr.msc',             'Full Windows event logs')
        'DirectX diagnostics'= @('dxdiag.exe',               'Display and audio drivers')
    }
    'Hardware & storage' = [ordered] @{
        'Device Manager'     = @('devmgmt.msc',              'Devices and drivers')
        'Disk Management'    = @('diskmgmt.msc',             'Partitions and volumes')
        'Storage settings'   = @('ms-settings:storagesense', 'Space and temporary files')
        'Power options'      = @('powercfg.cpl',             'Power plans and sleep')
        'Printers'           = @('ms-settings:printers',     'Printers, queues and scanners')
        'Display settings'   = @('ms-settings:display',      'Resolution, scaling and HDR')
        'Sound'              = @('ms-settings:sound',        'Inputs, outputs and volume')
        'Bluetooth'          = @('ms-settings:bluetooth',    'Connected accessories')
        'Optimize Drives'    = @('dfrgui.exe',               'Drive maintenance schedules')
    }
    'Apps & administration' = [ordered] @{
        'Installed apps'     = @('ms-settings:appsfeatures', 'Modify or remove applications')
        'Startup apps'       = @('ms-settings:startupapps',  'Apps that launch at sign-in')
        'Default apps'       = @('ms-settings:defaultapps',  'Choose file associations')
        'Services'           = @('services.msc',             'Service state and startup type')
        'Task Scheduler'     = @('taskschd.msc',             'Triggers, actions and history')
        'Computer Management'= @('compmgmt.msc',             'Local management consoles')
        'Accounts'           = @('ms-settings:yourinfo',     'Your profile and sign-in')
        'User accounts'      = @('netplwiz.exe',             'Manage local accounts')
        'Windows features'   = @('OptionalFeatures.exe',     'Turn Windows features on or off')
        'Edit variables'     = @('rundll32.exe',             'Environment variable editor')
        'Date and time'      = @('ms-settings:dateandtime',  'Clock and time zone')
        'Environment'        = @('SystemPropertiesAdvanced.exe', 'Performance and variables')
    }
    'Network, security & recovery' = [ordered] @{
        'Network settings'   = @('ms-settings:network-status', 'Network status and properties')
        'Wi-Fi settings'     = @('ms-settings:network-wifi', 'Choose a wireless network in Windows')
        'Network adapters'   = @('ncpa.cpl',                   'Local network connections')
        'Windows Security'   = @('windowsdefender:',           'Protection and device health')
        'Firewall'           = @('firewall.cpl',               'Firewall and app permissions')
        'Advanced firewall'  = @('WF.msc',                    'Local rules and monitoring')
        'Data usage'         = @('ms-settings:datausage',      'Usage by application')
        'Sign-in options'    = @('ms-settings:signinoptions',  'Manage device sign-in')
        'Privacy'            = @('ms-settings:privacy',        'Device and app permissions')
        'Windows Update'     = @('ms-settings:windowsupdate',  'Update settings and history')
        'Backup'             = @('ms-settings:backup',         'Windows backup options')
        'System Protection'  = @('SystemPropertiesProtection.exe', 'System restore points')
        'Recovery'           = @('ms-settings:recovery',       'Recovery and repair options')
    }
}

function Open-SystemTool {
    param ([string] $Name)

    try {
        $target = $null
        foreach ($group in $toolDirectory.Values) {
            if ($group.Contains($Name)) { $target = $group[$Name][0]; break }
        }
        if (!$target) { throw 'Unknown tool.' }
        if ($target -notmatch '^(ms-settings:|windowsdefender:)') {
            $target = Join-Path ([Environment]::SystemDirectory) $target
            if (!(Test-Path -LiteralPath $target -PathType Leaf)) {
                throw 'This tool is unavailable in this edition of Windows.'
            }
        }

        ## Let Windows open its own console. No user-entered commands run here.
        $info = [Diagnostics.ProcessStartInfo]::new()
        $info.FileName = $target
        if ($Name -eq 'Edit variables') {
            $library = Join-Path ([Environment]::SystemDirectory) 'sysdm.cpl'
            $info.Arguments = '"' + $library + '",EditEnvironmentVariables'
        }
        $info.UseShellExecute = $true
        [Diagnostics.Process]::Start($info) | Out-Null
    }
    catch { Show-Notice 'Cannot open this Windows tool. It may be unavailable on this computer.' }
}

function Update-Menu {
    ## Searching temporarily opens any group with matches.
    $query = $ui.MenuSearch.Text.Trim()
    $ui.MenuHint.Visibility = if ($query) { 'Collapsed' } else { 'Visible' }
    foreach ($group in $state.Groups.Keys) {
        $heading = $state.Groups[$group]
        $open = [bool] $query -or $group -eq $state.ActiveGroup
        $arrow = if ($open) { [char]0x2212 } else { '+' }
        $heading.Content = "$arrow     $group"
        $heading.Foreground = if ($open) { $window.Resources['Mint'] } else { '#A6B6CB' }
        $found = $false
        foreach ($key in $state.Menu.Keys) {
            if ($state.Section[$key] -ne $group) { continue }
            $alias = if ($key -eq 'Tools') { 'environment variables accounts default apps startup control panel' }
            $text = "$group $($pages[$key][0]) $key $alias"
            $visible = $open -and $text.IndexOf($query, [StringComparison]::OrdinalIgnoreCase) -ge 0
            $state.Menu[$key].Visibility = if ($visible) { 'Visible' } else { 'Collapsed' }
            if ($visible) { $found = $true }
        }
        $heading.Visibility = if ($query -and !$found) { 'Collapsed' } else { 'Visible' }
    }
}

function Initialize-Navigation {
    $sections = @{
        Overview = 'Monitor'
        Hardware = 'Hardware'
        Connectivity = 'Network'
        Security = 'Security'
        Maintenance = 'Administration'
        Software = 'Software'
        Updates = 'Windows'
    }

    $state.Groups = @{}
    $state.Section = @{}
    $state.ActiveGroup = 'Monitor'
    foreach ($key in $pages.Keys) {
        if ($key -eq 'Settings') {
            $state.Menu.Settings = $ui.GoSettings
            $ui.GoSettings.Add_Click({ Show-Page 'Settings' })
            continue
        }
        if ($sections[$key]) {
            $section = $sections[$key]
            $heading = New-Button $section
            $heading.Margin = '0,5,0,1'
            $heading.FontSize = 13
            $heading.FontWeight = 'SemiBold'
            $heading.HorizontalContentAlignment = 'Left'
            $heading.Tag = $section
            $heading.Add_Click({
                $state.ActiveGroup = if ($state.ActiveGroup -eq $this.Tag) { '' } else { $this.Tag }
                $ui.MenuSearch.Clear()
                Update-Menu
            })
            $state.Groups[$section] = $heading
            $ui.Navigation.Children.Add($heading) | Out-Null
        }
        $state.Section[$key] = $section

        $content = [Windows.Controls.StackPanel]::new()
        $content.Orientation = 'Horizontal'
        $icon = [Windows.Controls.TextBlock]::new()
        $icon.Style = $window.Resources['Icon']
        $icon.Width = 30
        $icon.Text = [char] $pages[$key][1]
        $content.Children.Add($icon) | Out-Null
        $text = [Windows.Controls.TextBlock]::new()
        $text.Text = $pages[$key][0]
        $text.VerticalAlignment = 'Center'
        $content.Children.Add($text) | Out-Null

        $button = New-Button $content
        $button.HorizontalContentAlignment = 'Left'
        $button.Padding = '17,4,4,4'
        $button.Margin = '0,1,0,1'
        $button.Height = 34
        $button.Tag = $key
        $button.Add_Click({ Show-Page $this.Tag })
        $state.Menu[$key] = $button
        $ui.Navigation.Children.Add($button) | Out-Null
    }
    $ui.MenuSearch.Add_TextChanged({ Update-Menu })
    $ui.MenuSearch.Add_KeyDown({
        param ($sender, $keyEvent)
        if ($keyEvent.Key -eq 'Escape') { $sender.Clear() }
        if ($keyEvent.Key -eq 'Return') {
            foreach ($key in $pages.Keys) {
                if ($key -ne 'Settings' -and $state.Menu[$key].Visibility -eq 'Visible') {
                    Show-Page $key
                    break
                }
            }
        }
    })

    ## Each system tool gets a short description so you can choose a console
    ## by what you want to do, even if you have never used it before.
    foreach ($section in $toolDirectory.Keys) {
        $heading = New-Label $section 17
        $heading.FontWeight = 'SemiBold'
        $heading.Margin = '0,3,0,9'
        $ui.ToolGroups.Children.Add($heading) | Out-Null
        $grid = [Windows.Controls.Primitives.UniformGrid]::new()
        $grid.Columns = 3
        $grid.Margin = '-5,0,5,16'
        foreach ($name in $toolDirectory[$section].Keys) {
            $description = $toolDirectory[$section][$name][1]
            $text = [Windows.Controls.StackPanel]::new()
            $text.Children.Add((New-Label $name 15)) | Out-Null
            $text.Children.Add((New-Label $description 13 '#9EADC3')) | Out-Null
            $button = [Windows.Controls.Button]::new()
            $button.HorizontalContentAlignment = 'Left'
            $button.Margin = '5'
            $button.Padding = '15,13'
            $button.Content = $text
            $button.ToolTip = "Open $name"
            $button.Tag = $name
            $button.Add_Click({ Open-SystemTool $this.Tag })
            $grid.Children.Add($button) | Out-Null
        }
        $ui.ToolGroups.Children.Add($grid) | Out-Null
    }
    $ui.OpenNative.Add_Click({
        if ($state.View -eq 'Alerts') { Show-Page 'Settings' }
        else { Open-SystemTool $pages[$state.View][2] }
    })
}

function Show-Page {
    param ([string] $View)

    if (!$pages.Contains($View)) { return }
    if ($state.Section[$View]) { $state.ActiveGroup = $state.Section[$View] }
    $ui.MenuSearch.Clear()
    Update-Menu

    foreach ($key in $state.Menu.Keys) {
        $button = $state.Menu[$key]
        if ($key -eq $View) {
            $button.Background = $window.Resources['SelectedColor']
            $button.Foreground = $window.Resources['Mint']
            $button.FontWeight = 'SemiBold'
        }
        else {
            $button.Background = 'Transparent'
            $button.Foreground = '#B1BED1'
            $button.FontWeight = 'Normal'
        }
    }

    $state.View = $View
    $state.FilterAfter = $null
    $state.TableRequest = $null
    $ui.Notice.Visibility = 'Collapsed'
    $ui.PageTitle.Text = $pages[$View][0]
    $tablePage = $pages[$View].Count -gt 2
    $ui.ExpectedApps.Visibility = if ($View -eq 'Software') { 'Visible' } else { 'Collapsed' }
    $panel = if ($tablePage) { 'Inventory' } else { $View }
    foreach ($name in 'Overview', 'Performance', 'Inventory', 'Tools', 'Sensors', 'Gaming', 'Archive', 'Maintenance', 'Connectivity', 'Settings') {
        $ui[$name].Visibility = if ($name -eq $panel) { 'Visible' } else { 'Collapsed' }
    }

    $livePage = $View -in $liveViews
    $ui.Pause.Visibility = if ($livePage) { 'Visible' } else { 'Collapsed' }
    $ui.Export.Visibility = if ($tablePage -or $View -in 'Overview','Performance','Sensors','Archive') { 'Visible' } else { 'Collapsed' }
    $ui.Refresh.Visibility = if ($tablePage -or $livePage -or $View -eq 'Archive') { 'Visible' } else { 'Collapsed' }
    $ui.Export.IsEnabled = $livePage -and $state.History.Count -gt 0
    Update-LiveStatus
    switch ($View) {
        'Archive' { Request-Archive }
        'Gaming' { Show-Gaming }
        'Connectivity' { Show-Connectivity }
        'Maintenance' { Show-Maintenance }
        'Settings' { Show-Preferences }
    }

    if ($tablePage) {
        $ui.OpenNative.Content = $pages[$View][2] + '  ' + [char] 0x2197
        Request-Table
        $ui.Search.Clear()
    }
    $state.Redraw = $true
}
