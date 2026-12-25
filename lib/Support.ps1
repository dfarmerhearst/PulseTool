## Remove terminal control characters while preserving readable note text.
function ConvertTo-SafeSupportNotes {
    param ([AllowEmptyString()] [string] $Text)
    return $Text -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]', ''
}

## Build a text report only from Pulse's existing readings and watches. This
## function performs no network queries and can be used with sample data.
function Get-SupportSnapshotText {
    param (
        $Sample, $Watch, [string] $Connectivity,
        [ValidateSet('Identity', 'Profile', 'System', 'Storage', 'Network', 'Performance', 'Events')]
        [string[]] $Sections = @(),
        [ValidateLength(0, 2000)] [string] $Notes = '',
        [ValidateLength(0, 80)] [string] $Profile = ''
    )

    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add('Pulse support snapshot')
    if ($Sample -and $Sample.Timestamp) { $lines.Add('Reading time: ' + $Sample.Timestamp.ToString('yyyy-MM-dd HH:mm:ss zzz')) }
    else { $lines.Add('No Pulse reading is available yet.') }
    $lines.Add('')
    if ('Identity' -in $Sections) {
        $value = if ($Sample.ComputerName) { $Sample.ComputerName } else { 'Unavailable' }
        $lines.Add("Computer name: $value")
    }
    if ('Profile' -in $Sections) {
        $value = if ($Profile) { $Profile } else { 'Not set' }
        $lines.Add("Workstation label: $value")
    }
    if ('System' -in $Sections) {
        $os = if ($Sample.OsName) { $Sample.OsName } else { 'Unavailable' }
        $uptime = if ($null -ne $Sample.UptimeSeconds) {
            $duration = [TimeSpan]::FromSeconds([double] $Sample.UptimeSeconds)
            '{0} days {1} hours {2} minutes' -f [math]::Floor($duration.TotalDays), $duration.Hours, $duration.Minutes
        } else { 'Unavailable' }
        $lines.Add("Windows: $os")
        $lines.Add("Uptime: $uptime")
    }
    if ('Storage' -in $Sections) {
        if ($null -ne $Sample.SystemDriveTotalGB -and $null -ne $Sample.SystemDriveUsedGB) {
            $free = [math]::Max(0, [math]::Round($Sample.SystemDriveTotalGB - $Sample.SystemDriveUsedGB, 2))
            $lines.Add(('System drive: {0} GB free of {1} GB (rounded)' -f $free, $Sample.SystemDriveTotalGB))
        } else { $lines.Add('System drive space: Unavailable') }
    }
    if ('Network' -in $Sections) {
        $status = if ($Connectivity) { $Connectivity } else { 'Unavailable' }
        $lines.Add("Connectivity: $status")
        $adapters = @($Sample.AdapterRates | Where-Object { $_.Name } | Select-Object -ExpandProperty Name -Unique)
        if ($adapters.Count) { $lines.Add('Adapters with sampled traffic: ' + ($adapters -join ', ')) }
        else { $lines.Add('Adapters with sampled traffic: Unavailable') }
    }
    if ('Performance' -in $Sections) {
        foreach ($metric in @(@('CPU', 'CpuPercent', '%'), @('Memory', 'MemoryPercent', '%'),
                              @('Disk read', 'DiskReadMBps', ' MB/s'), @('Disk write', 'DiskWriteMBps', ' MB/s'),
                              @('Network download', 'DownloadMbps', ' Mbps'), @('Network upload', 'UploadMbps', ' Mbps'))) {
            $value = $Sample.($metric[1])
            $text = if ($null -eq $value) { 'Unavailable' } else { [string] $value + $metric[2] }
            $lines.Add(('{0}: {1}' -f $metric[0], $text))
        }
    }
    if ('Events' -in $Sections) {
        if ($Watch -and $Watch.CrashStatus -eq 'Available') {
            $crashes = 0
            foreach ($entry in @($Watch.Crashes)) { if ($entry) { $crashes += [int] $entry.Count } }
            $lines.Add("Application error events in the last 10 minutes: $crashes (up to 200 checked)")
        } else { $lines.Add('Application error events: Unavailable') }
        if ($Watch -and $null -ne $Watch.FailedCount) {
            $lines.Add("Failed sign-in events in the last 10 minutes: $($Watch.FailedCount) (up to 100 checked)")
        } else { $lines.Add('Failed sign-in events: Unavailable') }
    }
    ## Text can be pasted from other programs. Keep ordinary tabs and line
    ## breaks, but omit terminal control characters from exported reports.
    $Notes = ConvertTo-SafeSupportNotes $Notes
    if (![string]::IsNullOrWhiteSpace($Notes)) {
        $lines.Add('')
        $lines.Add('Notes for IT:')
        $lines.Add($Notes.Trim())
    }
    elseif (!$Sections.Count) { $lines.Add('Select at least one section or enter notes to include.') }
    return $lines -join [Environment]::NewLine
}

function Show-SupportSnapshot {
    try {
        $dialog = Import-Layout 'Support'
        $dialog.Resources.MergedDictionaries.Add($window.Resources)
        $dialog.Owner = $window
        $dialog.Height = [math]::Max($dialog.MinHeight, [math]::Min($dialog.Height, [Windows.SystemParameters]::WorkArea.Height - 20))
        $preview = $dialog.FindName('Preview')
        $status = $dialog.FindName('Status')
        $dialog.FindName('ProfileLabel').Text = [string] $state.WorkstationProfile
        ## Keep checkbox discovery and change handlers on the same list so a
        ## newly added report section cannot be displayed without refreshing.
        $sectionNames = @('Identity', 'Profile', 'System', 'Storage', 'Network', 'Performance', 'Events')
        $refresh = {
            $sections = @(foreach ($name in $sectionNames) {
                if ($dialog.FindName($name).IsChecked) { $name }
            })
            $sample = if ($state.History.Count) { $state.History[-1] } else { $null }
            $connectivity = if ($state.Connectivity -and $state.Connectivity.Started) { $state.Connectivity.Access.Text }
                            elseif ($state.Watch -and $state.Watch.Connectivity) { $state.Watch.Connectivity }
                            else { $null }
            $notes = $dialog.FindName('Notes').Text
            $reportNotes = ConvertTo-SafeSupportNotes $notes
            $preview.Text = Get-SupportSnapshotText -Sample $sample -Watch $state.Watch -Connectivity $connectivity -Sections $sections -Notes $notes -Profile ([string] $state.WorkstationProfile)
            $dialog.FindName('Save').IsEnabled = $sections.Count -gt 0 -or ![string]::IsNullOrWhiteSpace($reportNotes)
            $status.Text = 'The saved file will contain exactly the preview above.'
        }
        foreach ($name in $sectionNames) {
            $dialog.FindName($name).Add_Checked($refresh)
            $dialog.FindName($name).Add_Unchecked($refresh)
        }
        $dialog.FindName('Notes').Add_TextChanged($refresh)
        $dialog.FindName('SaveProfile').Add_Click({
            try {
                if ($SelfTest) { throw 'Saving is disabled in self-test mode.' }
                $state.WorkstationProfile = Save-WorkstationProfile $state.DataPath ($dialog.FindName('ProfileLabel').Text)
                & $refresh
                $status.Text = 'Workstation label saved locally. Select it above to include it in the report.'
            }
            catch {
                $status.Text = 'Could not save the label. Use up to 80 characters on one line and check access to the Pulse data folder.'
            }
        })
        $dialog.FindName('Compare').Add_Click({ Show-SnapshotComparison -Owner $dialog })
        $dialog.FindName('Save').Add_Click({
            try {
                $save = [Microsoft.Win32.SaveFileDialog]::new()
                $save.Title = 'Save support snapshot locally'
                $save.FileName = 'Pulse-Support-{0:yyyyMMdd-HHmmss}.txt' -f (Get-Date)
                $save.Filter = 'Text file (*.txt)|*.txt'
                $save.DefaultExt = '.txt'
                $save.OverwritePrompt = $true
                if ($save.ShowDialog($dialog)) {
                    [IO.File]::WriteAllText($save.FileName, $preview.Text, [Text.Encoding]::UTF8)
                    $status.Text = 'Report saved. Review it before sharing.'
                }
            }
            catch {
                Write-PulseError -Category Operation -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
                $status.Text = 'Could not save the report. Check the destination and try again.'
            }
        })
        & $refresh
        $dialog.ShowDialog() | Out-Null
    }
    catch {
        Write-PulseError -Category Interface -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
        Show-Notice 'Could not open the support snapshot. Check the Pulse files and try again.'
    }
}
