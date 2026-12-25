## Synthetic comparison tests: no real system data or network access.
& {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot '..\lib\Comparison.ps1')
    $sample = [pscustomobject] @{
        Timestamp = [datetime] '2026-01-01T12:00:00'; ComputerName = 'TEST-PC'
        SystemDrive = 'C:'; SystemDriveTotalGB = 100; SystemDriveUsedGB = 80; MemoryPercent = 45
    }
    $watch = [pscustomobject] @{
        Service = 'A; B'; Connectivity = 'Local'
        Services = @([pscustomobject] @{ Name = 'A'; Status = 'Running' }, [pscustomobject] @{ Name = 'B'; Status = 'Stopped' })
    }
    $before = New-ComparisonSnapshot $sample $watch 'A; B'
    $sample.Timestamp = $sample.Timestamp.AddHours(1)
    $sample.SystemDriveUsedGB = 85
    $sample.MemoryPercent = 60
    $watch.Connectivity = 'Internet'
    $watch.Services[1].Status = 'Running'
    $after = New-ComparisonSnapshot $sample $watch 'A; B'
    $text = Get-SnapshotComparisonText $before $after
    if ($text -notmatch '20 to 15 GB' -or $text -notmatch '45% to 60%' -or
        $text -notmatch 'Local to Internet' -or $text -notmatch 'Service B: Stopped to Running') {
        throw 'The comparison did not show the expected changes.'
    }
    $roundTrip = ConvertFrom-Json -InputObject (ConvertTo-Json -InputObject $before -Depth 5)
    if ((Get-SnapshotComparisonText $roundTrip $after) -ne $text) { throw 'Baseline JSON did not round-trip.' }
    $other = $after.PSObject.Copy(); $other.Computer = 'OTHER-PC'
    if ((Get-SnapshotComparisonText $before $other) -notmatch 'Computer names differ') { throw 'Different computers were compared as the same machine.' }
    $stale = New-ComparisonSnapshot $sample $watch 'Different'
    if ($stale.ServicesAvailable -or (Get-SnapshotComparisonText $before $stale) -notmatch 'Watched services: unavailable') {
        throw 'An outdated service configuration was treated as current.'
    }
    $missing = $after.PSObject.Copy(); $missing.FreeGB = $null; $missing.MemoryPercent = $null
    if ((Get-SnapshotComparisonText $before $missing) -notmatch 'no space comparison' -or
        (Get-SnapshotComparisonText $before $missing) -notmatch 'Memory used: unavailable') {
        throw 'Unavailable data was treated as a measurement.'
    }
    $bad = $after.PSObject.Copy(); $bad.MemoryPercent = 150
    $rejected = $false
    try { Assert-ComparisonSnapshot $bad } catch { $rejected = $true }
    if (!$rejected) { throw 'Invalid baseline measurement was accepted.' }
    $badTimestamp = $after.PSObject.Copy(); $badTimestamp.Timestamp = $after.Timestamp + "`n"
    $rejected = $false
    try { Assert-ComparisonSnapshot $badTimestamp } catch { $rejected = $true }
    if (!$rejected) { throw 'A baseline timestamp containing a control character was accepted.' }
    $badComputer = $after.PSObject.Copy(); $badComputer.Computer = 'TEST-PC' + [char] 0x7f
    $rejected = $false
    try { Assert-ComparisonSnapshot $badComputer } catch { $rejected = $true }
    if (!$rejected) { throw 'A baseline computer name containing a control character was accepted.' }

    ## Exercise the real WPF comparison button against invented state.
    Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
    $appRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    $state = @{ History = @($sample); Watch = $watch; Settings = @{ Service = 'A; B' }; DataPath = '' }
    $SelfTest = $true
    $window = [Windows.Window]::new()
    $window.WindowStartupLocation = 'Manual'; $window.Left = -32000; $window.Top = -32000
    $window.ShowInTaskbar = $false; $window.ShowActivated = $false; $window.Show()
    $script:comparisonFailure = $null; $script:comparisonDone = $false
    function Write-PulseError { param ($Category, $Exception, $Directory, [switch] $Disabled) $script:comparisonFailure = $Exception.ToString() }
    function Show-Notice { param ($Message) if (!$script:comparisonFailure) { $script:comparisonFailure = $Message } }
    function Import-Layout {
        param ($Name)
        if ($Name -ne 'Comparison') { throw 'Unexpected layout.' }
        [xml] $markup = Get-Content -LiteralPath (Join-Path $appRoot 'ui\Comparison.xaml') -Raw
        $reader = [System.Xml.XmlNodeReader]::new($markup)
        try { $script:comparisonDialog = [Windows.Markup.XamlReader]::Load($reader) }
        finally { $reader.Close() }
        $script:comparisonDialog.WindowStartupLocation = 'Manual'
        $script:comparisonDialog.Left = -32000; $script:comparisonDialog.Top = -32000
        $script:comparisonDialog.ShowActivated = $false
        return $script:comparisonDialog
    }
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $timer.Add_Tick({
        $timer.Stop()
        try {
            $script:comparisonDialog.Tag = $before
            $button = $script:comparisonDialog.FindName('Refresh')
            $button.IsEnabled = $true
            $button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            if ($script:comparisonDialog.FindName('Results').Text -notmatch '20 to 15 GB') { throw 'Comparison button did not update results.' }
            $script:comparisonDone = $true
        }
        catch { $script:comparisonFailure = $_.Exception.Message }
        finally { $script:comparisonDialog.Close() }
    })
    try {
        $timer.Start(); Show-SnapshotComparison -Owner $window
        if ($script:comparisonFailure) { throw $script:comparisonFailure }
        if (!$script:comparisonDone) { throw 'Comparison modal did not complete.' }
    }
    finally { $timer.Stop(); $window.Close() }
    'Snapshot comparison, service states, missing data, and baseline validation passed.'
}
