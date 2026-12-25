## Offline snapshot checks using invented readings. No reports are saved.
& {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot '..\lib\Support.ps1')
    $sample = [pscustomobject] @{
        Timestamp = [datetime] '2026-01-01T12:00:00'
        ComputerName = 'PRIVATE-PC'; OsName = 'Example Windows'; UptimeSeconds = 90061
        SystemDriveTotalGB = 100; SystemDriveUsedGB = 60
        CpuPercent = 0; MemoryPercent = 20; DiskReadMBps = $null; DiskWriteMBps = 2
        DownloadMbps = 1; UploadMbps = 0
        AdapterRates = @([pscustomobject] @{ Name = 'PRIVATE-ADAPTER' })
    }
    $watch = [pscustomobject] @{
        CrashStatus = 'Available'; Crashes = @([pscustomobject] @{ Name = 'PRIVATE-APP'; Count = 2 })
        FailedCount = 3
    }
    $public = Get-SupportSnapshotText -Sample $sample -Watch $watch -Connectivity 'Online' -Sections @('System', 'Storage', 'Performance')
    if ($public -match 'PRIVATE-' -or $public -notmatch '40 GB free' -or $public -notmatch 'CPU: 0%') {
        throw 'Selected snapshot sections or zero values were incorrect.'
    }
    $full = Get-SupportSnapshotText -Sample $sample -Watch $watch -Connectivity 'Online' -Sections @('Identity', 'Network', 'Events')
    if ($full -notmatch 'PRIVATE-PC' -or $full -notmatch 'PRIVATE-ADAPTER' -or $full -notmatch '10 minutes: 2' -or $full -match 'PRIVATE-APP') {
        throw 'Snapshot identity, network or event counts were incorrect.'
    }
    $missing = Get-SupportSnapshotText -Sample $null -Watch $null -Sections @('System', 'Storage', 'Network', 'Performance', 'Events')
    if ($missing -notmatch 'Unavailable' -or $missing -notmatch 'No Pulse reading') { throw 'Missing values were not identified.' }
    $empty = Get-SupportSnapshotText -Sample $sample -Sections @()
    if ($empty -notmatch 'Select at least one section') { throw 'Empty selection was not handled.' }
    $notesOnly = Get-SupportSnapshotText -Sample $sample -Sections @() -Notes "Printer stopped`r`nStarted this morning"
    if ($notesOnly -notmatch 'Notes for IT:' -or $notesOnly -notmatch 'Printer stopped' -or
        $notesOnly -notmatch 'Started this morning' -or $notesOnly -match 'Select at least one') {
        throw 'Notes-only report was not rendered correctly.'
    }
    $noNotes = Get-SupportSnapshotText -Sample $sample -Sections @('System') -Notes '  '
    if ($noNotes -match 'Notes for IT:') { throw 'Blank notes should not be included.' }
    $safeNotes = Get-SupportSnapshotText -Sample $sample -Sections @() -Notes ("Issue`r`n" + [char] 0x1b + 'Details')
    if ($safeNotes.Contains([string] [char] 0x1b) -or $safeNotes -notmatch 'Issue\r\nDetails') {
        throw 'Notes did not preserve line breaks while removing a terminal control character.'
    }
    if ((Get-SupportSnapshotText -Sample $sample -Sections @('System') -Profile 'Newsroom') -match 'Newsroom') { throw 'Unselected workstation label leaked into the report.' }
    if ((Get-SupportSnapshotText -Sample $sample -Sections @('Profile') -Profile 'Newsroom') -notmatch 'Workstation label: Newsroom') { throw 'Selected workstation label missing.' }
    $tooLong = $false
    try { Get-SupportSnapshotText -Sample $sample -Notes ('x' * 2001) | Out-Null }
    catch [System.Management.Automation.ParameterBindingException] { $tooLong = $true }
    if (!$tooLong) { throw 'Notes exceeded the limit.' }

    ## Open the real modal offscreen with invented state, then exercise its
    ## checkbox events while WPF's modal dispatcher is running. No save dialog
    ## or Windows data provider is invoked.
    Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
    $appRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    $state = @{
        History = @($sample); Watch = $watch; DataPath = ''
        Connectivity = @{ Started = $false }; WorkstationProfile = 'Newsroom'
    }
    $SelfTest = $true
    $window = [Windows.Window]::new()
    $window.WindowStartupLocation = 'Manual'
    $window.Left = -32000
    $window.Top = -32000
    $window.ShowInTaskbar = $false
    $window.ShowActivated = $false
    $window.Show()
    $script:supportTestFailure = $null
    $script:supportTestCompleted = $false
    function Write-PulseError { param ($Category, $Exception, $Directory, [switch] $Disabled) $script:supportTestFailure = $Exception.ToString() }
    function Show-Notice { param ($Message) if (!$script:supportTestFailure) { $script:supportTestFailure = $Message } }
    function Import-Layout {
        param ($Name)
        if ($Name -ne 'Support') { throw 'Unexpected layout.' }
        [xml] $markup = Get-Content -LiteralPath (Join-Path $appRoot 'ui\Support.xaml') -Raw
        $reader = [System.Xml.XmlNodeReader]::new($markup)
        try { $script:supportTestDialog = [Windows.Markup.XamlReader]::Load($reader) }
        finally { $reader.Close() }
        $script:supportTestDialog.WindowStartupLocation = 'Manual'
        $script:supportTestDialog.Left = -32000
        $script:supportTestDialog.Top = -32000
        $script:supportTestDialog.ShowActivated = $false
        return $script:supportTestDialog
    }
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $timer.Add_Tick({
        $timer.Stop()
        try {
            $dialog = $script:supportTestDialog
            $preview = $dialog.FindName('Preview')
            if ($preview.Text -notmatch 'Example Windows' -or $preview.Text -match 'PRIVATE-PC') { throw 'Initial preview selection is incorrect.' }
            $dialog.FindName('Identity').IsChecked = $true
            if ($preview.Text -notmatch 'PRIVATE-PC') { throw 'Checking a section did not refresh the preview.' }
            $dialog.FindName('Profile').IsChecked = $true
            if ($preview.Text -notmatch 'Workstation label: Newsroom') { throw 'Workstation label selection did not update the preview.' }
            foreach ($name in 'Identity', 'Profile', 'System', 'Storage', 'Network', 'Performance', 'Events') {
                $dialog.FindName($name).IsChecked = $false
            }
            if ($dialog.FindName('Save').IsEnabled -or $preview.Text -notmatch 'Select at least one') { throw 'Empty selection did not disable saving.' }
            $dialog.FindName('Notes').Text = "Video froze`r`nAt 8 AM"
            if (!$dialog.FindName('Save').IsEnabled -or $preview.Text -notmatch 'Video froze' -or $preview.Text -notmatch 'At 8 AM') {
                throw 'Notes did not update the preview or enable saving.'
            }
            $dialog.FindName('Notes').Clear()
            if ($dialog.FindName('Save').IsEnabled -or $preview.Text -match 'Video froze') { throw 'Clearing notes did not update the preview.' }
            $script:supportTestCompleted = $true
        }
        catch { $script:supportTestFailure = $_.Exception.Message }
        finally { $dialog.Close() }
    })
    try {
        $timer.Start()
        Show-SupportSnapshot
        if ($script:supportTestFailure) { throw $script:supportTestFailure }
        if (!$script:supportTestCompleted) { throw 'Support modal did not complete its integration check.' }
    }
    finally { $timer.Stop(); $window.Close() }
    'Support snapshot selection, privacy, event counts and modal interaction passed.'
}
