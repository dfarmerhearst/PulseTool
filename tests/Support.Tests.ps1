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

    ## Open the real modal offscreen with invented state, then exercise its
    ## checkbox events while WPF's modal dispatcher is running. No save dialog
    ## or Windows data provider is invoked.
    Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
    $appRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    $state = @{
        History = @($sample); Watch = $watch; DataPath = ''
        Connectivity = @{ Started = $false }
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
            foreach ($name in 'Identity', 'System', 'Storage', 'Network', 'Performance', 'Events') {
                $dialog.FindName($name).IsChecked = $false
            }
            if ($dialog.FindName('Save').IsEnabled -or $preview.Text -notmatch 'Select at least one') { throw 'Empty selection did not disable saving.' }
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
