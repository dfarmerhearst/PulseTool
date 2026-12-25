## One reusable table displays the inventory pages. Rows are ordinary
## PowerShell objects. A property starting with _ is internal bookkeeping.
## Keep provider errors out of on-screen notices; some include private paths.
function Show-TableError {
    param ([System.Exception] $Exception, [string] $Message)

    if (!$SelfTest) { Write-PulseError -Category Operation -Exception $Exception -Directory $state.DataPath }
    Show-Notice $Message
}

## Advice is informational; no cleanup, restart, or security change is run.
function Get-AlertGuidance {
    param ([string] $Source, [string] $Status)
    if ($Status -eq 'Recovered') { return 'The latest check no longer reports this condition. Continue monitoring if the problem returns.' }
    switch ($Source) {
        'Storage' { 'Save your work and contact IT, or use Maintenance to review space on the named drive.' }
        'CPU' { 'Check the Processes page for busy applications and note when the slowdown occurs.' }
        'Memory' { 'Save your work and review memory use on the Processes page; contact IT if it stays high.' }
        'GPU temperature' { 'Check ventilation and the Sensors page. Contact IT if temperature remains high.' }
        'Service watch' { 'Check the named service and contact IT before making a change.' }
        'Firewall policy' { 'Contact IT to review the active Windows Firewall profile and local policy.' }
        'Failed sign-ins' { 'Contact IT if the failures are unexpected; failed attempts can also be caused by a mistyped password.' }
        'Application crashes' { 'Note the application and time, and include them in a support snapshot for IT.' }
        'Windows updates' { 'Open Windows Update to check the current status and coordinate installation with IT.' }
        default { 'Review the details and contact IT if the issue continues.' }
    }
}

function Get-VisibleColumns {
    param ($Row)

    foreach ($property in $Row.PSObject.Properties) {
        if (!$property.Name.StartsWith('_') -and $property.Name -notin 'Cores', 'AdapterRates') { $property.Name }
    }
}

## The Windows Update page is refreshed on demand. The offline cache can be
## incomplete, so an empty or unavailable result must not imply compliance.
function Update-PendingUpdatesBanner {
    param ([object[]] $Rows)
    if (!$ui.UpdateWarning -or !$ui.UpdateWarningText) { return }
    $summary = @($Rows | Where-Object { $_._PendingStatus -in 'Pending', 'None', 'Unavailable' } | Select-Object -First 1)
    if (!$summary.Count) { $ui.UpdateWarning.Visibility = 'Collapsed'; return }
    $item = $summary[0]
    $ui.UpdateWarning.Visibility = 'Visible'
    switch ($item._PendingStatus) {
        'Pending' {
            $count = [int] $item._PendingCount
            $quantity = if ($item._PendingPartial) { "at least $count" } else { [string] $count }
            $ui.UpdateWarningText.Text = "Pending updates: Windows' local cache reports $quantity applicable update(s) not installed. Open Windows Update to verify current availability."
            Set-AlertState 'UpdatesPending' 'Windows updates' $true "Windows' local cache reported $quantity applicable update(s) not installed. Open Windows Update to verify."
        }
        'None' {
            $ui.UpdateWarningText.Text = 'No pending updates returned by the local cache. Open Windows Update for the current status.'
            Set-AlertState 'UpdatesPending' 'Windows updates' $false 'No applicable uninstalled updates were returned by the latest local cache check.'
        }
        default { $ui.UpdateWarningText.Text = 'Pending update status is unavailable. Open Windows Update to check.' }
    }
}

function Request-Table {
    ## Clear the selection while refreshing. This prevents an old selection
    ## from being used after the user has already changed pages.
    $state.Rows = @()
    if ($ui.UpdateWarning) { $ui.UpdateWarning.Visibility = 'Collapsed' }
    $state.FilterAfter = $null
    $state.TableRequest = $state.View
    $ui.Table.ItemsSource = $null
    $ui.Table.Columns.Clear()
    $ui.Breakdown.Children.Clear()
    $ui.Breakdown.Visibility = 'Collapsed'
    $ui.RowActions.Children.Clear()
    $ui.SelectionDetails.Visibility = 'Collapsed'
    $ui.SelectionTitle.Text = 'Select a row to see its details'
    $ui.Related.Children.Clear()
    $ui.Related.Visibility = 'Collapsed'
    $ui.RowCount.Text = 'Reading Windows...'
    $ui.EmptyTable.Text = 'Loading ' + $pages[$state.View][0].ToLower() + '...'
    $ui.EmptyTable.Visibility = 'Visible'
    $ui.Export.IsEnabled = $false
}

function Show-Table {
    param ([object[]] $Rows)

    $state.Rows = @($Rows)
    $state.TableTime = Get-Date
    if ($state.View -eq 'Updates') { Update-PendingUpdatesBanner $state.Rows }
    $ui.Table.Columns.Clear()
    if ($state.Rows.Count) {
        $state.Columns = @(Get-VisibleColumns $state.Rows[0])

        ## A star width shares available space with other columns. Give long
        ## entries more room. The reader can resize or reorder any column.
        $cellStyle = [Windows.Style]::new([Windows.Controls.TextBlock])
        $cellStyle.Setters.Add([Windows.Setter]::new([Windows.Controls.TextBlock]::TextTrimmingProperty, [Windows.TextTrimming]::CharacterEllipsis))
        foreach ($name in $state.Columns) {
            $weight = switch ($name) {
                { $_ -in 'PID','ID','Jobs' } { 76; break }
                { $_ -in 'Default','Threads','Handles','Used %' } { 98; break }
                { $_ -in 'Started','Time' } { 186; break }
                { $_ -in 'Details','Description','Path','Message','Command' } { 310; break }
                { $_ -in 'Component','Application','Device','Display name','Item','Adapter','Name','Check','Printer' } { 200; break }
                { $_ -in 'Driver','Source','Memory (MB)','CPU time (s)','Publisher','Controls' } { 151; break }
                default { 110 }
            }
            $column = [Windows.Controls.DataGridTextColumn]::new()
            $column.Header = $name
            $column.Binding = [Windows.Data.Binding]::new($name)
            $column.SortMemberPath = $name
            if ($name -in 'Status', 'State', 'Level', 'Controls') {
                $column.ElementStyle = New-StatusStyle $name $cellStyle
            }
            else { $column.ElementStyle = $cellStyle }
            $column.Width = [Windows.Controls.DataGridLength]::new($weight, 'Star')
            $column.MinWidth = [math]::Ceiling($weight * 0.86)
            $ui.Table.Columns.Add($column)
        }
    }
    Show-Breakdown
    Set-RowFilter
}

function Set-RowFilter {
    $state.FilterAfter = $null
    $term = $ui.Search.Text.Trim()
    if ($term) {
        ## Search literally, so names containing [ ] or * work as expected.
        $filtered = @(foreach ($row in $state.Rows) {
            foreach ($key in $state.Columns) {
                $value = [string] $row.$key
                if ([string]::IsNullOrEmpty($value)) { continue }
                if ($value.IndexOf($term, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $row
                    break
                }
            }
        })
    }
    else { $filtered = $state.Rows }

    $ui.Table.ItemsSource = $filtered
    $ui.RowCount.Text = '{0} of {1}   /   {2:HH:mm:ss}' -f $filtered.Count, $state.Rows.Count, $state.TableTime
    $ui.Export.IsEnabled = $filtered.Count -gt 0
    $ui.EmptyTable.Visibility = if ($filtered.Count) { 'Collapsed' } else { 'Visible' }
    $ui.EmptyTable.Text = if ($state.Rows.Count) { 'No rows match this filter.' } else { 'No entries were reported by Windows.' }
    if (!$state.Rows.Count) {
        if ($state.View -eq 'UsbChanges') {
            $ui.EmptyTable.Text = if ($null -eq $state.UsbBaseline) { 'Waiting for a readable USB device list.' } else { 'No USB changes detected. Pulse checks every 30 seconds while live.' }
        }
        if ($state.View -eq 'Alerts') {
            $ui.EmptyTable.Text = 'No alerts recorded. Customize thresholds or select a service in Settings.'
            if ($state.Watch) {
                $watch = $state.Watch
                $ui.EmptyTable.Text += [Environment]::NewLine + 'Crash log   /   ' + $watch.CrashStatus
                if ($watch.Service) { $ui.EmptyTable.Text += [Environment]::NewLine + "$($watch.Service)   /   $($watch.ServiceState)" }
                if ($state.Settings.SecurityWatch) {
                    $failures = if ($null -eq $watch.FailedCount) { 'Log unavailable' } else { "$($watch.FailedCount) in 10 min" }
                    $firewall = if ($null -eq $watch.DisabledProfiles) { 'Unavailable' } else { 'Monitoring active profiles' }
                    $ui.EmptyTable.Text += [Environment]::NewLine + "Failed sign-ins   /   $failures"
                    $ui.EmptyTable.Text += [Environment]::NewLine + "Firewall   /   $firewall"
                }
            }
        }
    }
}

function Show-Selection {
    $row = $ui.Table.SelectedItem
    $ui.Related.Children.Clear()
    $ui.Related.Visibility = 'Collapsed'
    $ui.RowActions.Children.Clear()
    $ui.SelectionDetails.Visibility = 'Collapsed'
    $ui.SelectionTitle.Text = 'Select a row to see its details'
    if (!$row) { return }

    $first = $state.Columns[0]
    $ui.SelectionTitle.Text = [string] $row.$first
    $lines = foreach ($key in $state.Columns) { "$key    $($row.$key)" }
    if ($state.View -eq 'Alerts') {
        $lines += ''
        $lines += 'Suggested next step    ' + (Get-AlertGuidance $row.Source $row.Status)
    }
    $ui.SelectionDetails.Text = $lines -join [Environment]::NewLine
    $ui.SelectionDetails.Visibility = 'Visible'
    $ui.SelectionDetails.ScrollToHome()

    $copy = New-Button 'Copy details' 'Link'
    $copy.Add_Click({
        try {
            [Windows.Clipboard]::SetText($ui.SelectionDetails.Text)
            $this.Content = 'Copied'
        }
        catch { Show-TableError $_.Exception 'Clipboard unavailable. Try again.' }
    })
    $ui.RowActions.Children.Add($copy) | Out-Null
    if ($state.View -eq 'Health' -and $row._Page) {
        $review = New-Button ('Open ' + $pages[$row._Page][0]) 'Link'
        $review.Tag = $row._Page
        $review.Add_Click({ Show-Page $this.Tag })
        $ui.RowActions.Children.Add($review) | Out-Null
    }
    if ($state.View -eq 'Services') { Show-ServiceLinks $row.Name }
    if ($state.View -in 'Printers', 'Jobs') { Add-QueueLink $row.Printer }
    if ($state.View -eq 'WiFi') {
        ## Windows owns the network selection and any credential prompt.
        ## Pulse does not receive passwords or issue a connection command.
        $changeWifi = New-Button 'Change Wi-Fi in Windows' 'Link'
        $changeWifi.ToolTip = 'Open Windows Wi-Fi settings to choose a network and enter a password if required.'
        $changeWifi.Add_Click({ Open-SystemTool 'Wi-Fi settings' })
        $ui.RowActions.Children.Add($changeWifi) | Out-Null
    }
    if ($state.View -eq 'Network') { Add-NetworkAdapterSettingsLink $row }
    if ($state.View -eq 'Groups') {
        $manage = New-Button 'User accounts' 'Link'
        $manage.Add_Click({ Open-SystemTool 'User accounts' })
        $ui.RowActions.Children.Add($manage) | Out-Null
    }

    ## The data layer repeats every eligibility check just before executing.
    ## Hiding a button here is for usability, not a permissions check.
    $actions = [ordered] @{}
    if ($state.View -eq 'Processes' -and $row.Path -and $row._StartTicks -and $row.PID -ne $PID) {
        $actions['CloseWindow'] = 'Request close'
    }
    if ($state.View -eq 'Services') {
        if ($row.Controls -eq 'Start') { $actions['StartService'] = 'Start' }
        if ($row.Controls -eq 'Stop / Restart') {
            $actions['RestartService'] = 'Restart'
            $actions['StopService'] = 'Stop'
        }
    }
    if ($state.View -eq 'Tasks') {
        if ($row.Controls -eq 'Run / Disable') { $actions['RunTask'] = 'Run' }
        if ($row.Controls -match 'Disable') { $actions['DisableTask'] = 'Disable' }
        if ($row.Controls -eq 'Enable') { $actions['EnableTask'] = 'Enable' }
    }
    if ($state.View -eq 'Power' -and $row.Category -eq 'Power plan' -and $row.Status -eq 'Available') {
        $actions['ActivatePlan'] = 'Activate plan'
    }

    foreach ($key in $actions.Keys) {
        $button = [Windows.Controls.Button]::new()
        $button.Content = $actions[$key]
        $button.Tag = $key
        $button.Margin = '8,0,0,0'
        $button.Padding = '11,5'
        $button.Add_Click({ Confirm-Operation $this.Tag $this.Content })
        $ui.RowActions.Children.Add($button) | Out-Null
    }
}

function Show-ServiceLinks {
    param ($Name)

    ## The service controller reads direct dependencies on this computer.
    ## Clicking a related service only selects it in our snapshot.
    try {
        $controller = [System.ServiceProcess.ServiceController]::new($Name)
        $groups = [ordered] @{
            'Requires' = $controller.ServicesDependedOn
            'Used by' = $controller.DependentServices
        }
        foreach ($title in $groups.Keys) {
            foreach ($service in $groups[$title]) {
                $link = New-Button "$title  $([char]0x2192)  $($service.ServiceName)" 'Link'
                $link.Tag = $service.ServiceName
                $link.Add_Click({
                    $target = $this.Tag
                    $ui.Search.Clear()
                    Set-RowFilter
                    foreach ($item in $state.Rows) {
                        if ($item.Name -eq $target) {
                            $ui.Table.SelectedItem = $item
                            $ui.Table.ScrollIntoView($item)
                            break
                        }
                    }
                })
                $ui.Related.Children.Add($link) | Out-Null
                $service.Dispose()
            }
        }
        if ($ui.Related.Children.Count) { $ui.Related.Visibility = 'Visible' }
    }
    catch { $ui.SelectionDetails.AppendText([Environment]::NewLine + 'Dependency list unavailable.') }
    finally { if ($controller) { $controller.Dispose() } }
}

function Add-QueueLink {
    param ($Printer)

    ## Open only a verified local queue. Network printers can be managed
    ## from the Printers settings shortcut above the table.
    if ($Printer -notmatch '^[\w .()#-]{1,150}$') { return }
    $queue = New-Button 'Open queue' 'Link'
    $queue.Tag = $Printer
    $queue.Add_Click({
        try {
            $name = $this.Tag
            $rootKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Print\Printers'
            if (!(Test-Path -LiteralPath (Join-Path $rootKey $name))) { throw 'Select a local printer.' }
            $folder = [Environment]::SystemDirectory
            $program = Join-Path $folder 'rundll32.exe'
            $library = Join-Path $folder 'printui.dll'
            $arguments = '"' + $library + '",PrintUIEntry /o /n "' + $name + '"'
            Start-Process -FilePath $program -ArgumentList $arguments
        }
        catch { Show-TableError $_.Exception 'Could not open the local print queue. Check the printer and try again.' }
    })
    $ui.RowActions.Children.Add($queue) | Out-Null
}

function Confirm-Operation {
    param (
        [ValidateSet('CloseWindow', 'StartService', 'StopService', 'RestartService', 'RunTask', 'EnableTask', 'DisableTask', 'ActivatePlan')]
        [string] $Action,
        [string] $Label
    )

    $row = $ui.Table.SelectedItem
    if (!$row -or $state.Work.Operation) { return }

    $target = $row.Name
    $explanation = switch ($state.View) {
        'Power' {
            $target = $row.Item
            'This changes your active power plan, which can affect performance, battery life and sleep settings.'
        }
        'Processes' {
            $target = "$target (PID $($row.PID))"
            'Save your work first. Windows will ask the main window to close normally.'
        }
        'Services' {
            'This can interrupt features that use the service. A restart may leave the service stopped if it cannot start again.'
        }
        'Tasks' {
            $target = $row.Path + $target
            'Running a task executes its configured actions. Enabling or disabling it affects future triggers.'
        }
        default { return }
    }

    $prompt = @("$Label $target on this computer?", '', $explanation) -join [Environment]::NewLine
    $answer = [Windows.MessageBox]::Show($window, $prompt, 'Confirm action', 'YesNo', 'Warning', 'No')
    if ($answer -ne 'Yes') { return }

    try {
        Start-Work 'Operation' $operationScript @($appRoot, $Action, $row) $state.View
        $ui.RowActions.IsEnabled = $false
        Show-Notice "Waiting for Windows to finish the request for $target..."
    }
    catch { Show-TableError $_.Exception 'Could not start the selected action. Refresh and try again.' }
}

function ConvertTo-ReportRow {
    param ($Row, [string[]] $Columns)

    $fields = [ordered] @{}
    foreach ($name in $Columns) {
        $value = $Row.$name
        ## A program name or event message could look like a spreadsheet
        ## formula. Keep such strings as text when opened in a spreadsheet.
        if ($value -is [string] -and $value -match '^\s*[=+@-]|^[\t\r\n]') {
            $value = "'" + $value
        }
        if ($value -is [datetime]) { $value = $value.ToString('o') }
        $fields[$name] = $value
    }
    [pscustomobject] $fields
}

function Export-Report {
    try {
        if ($state.View -eq 'Archive') { $data = $state.ArchiveData }
        elseif ($state.View -in $liveViews) {
            $data = $state.History.ToArray()
        }
        else {
            ## The Items collection reflects the displayed filter and order.
            $data = @($ui.Table.Items)
        }
        if (!$data.Count) { return }
        $columns = @(Get-VisibleColumns $data[0])
        $dialog = [Microsoft.Win32.SaveFileDialog]::new()
        $dialog.Title = 'Save report locally. Check for private details before sharing.'
        $dialog.FileName = 'Pulse-{0}-{1:yyyyMMdd-HHmmss}.csv' -f $state.View, (Get-Date)
        $dialog.Filter = 'CSV report (*.csv)|*.csv'
        $dialog.DefaultExt = '.csv'
        $dialog.OverwritePrompt = $true
        if (!$dialog.ShowDialog($window)) { return }

        ## A byte order mark helps Windows spreadsheet readers detect UTF-8.
        $encoding = if ($PSVersionTable.PSVersion.Major -ge 6) { 'utf8BOM' } else { 'UTF8' }
        $data | ForEach-Object { ConvertTo-ReportRow $_ $columns } |
            Export-Csv -LiteralPath $dialog.FileName -NoTypeInformation -Encoding $encoding -ErrorAction Stop
        Show-Notice "Saved $($data.Count) readings or rows in $($dialog.FileName)"
    }
    catch { Show-TableError $_.Exception 'Could not save the report. Check the destination and try again.' }
}
