## Read-only test. Run from the project folder with:
## powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -STA -File .\tests\Network.Tests.ps1
## No actual ping, DNS query, firewall change, profile read or remote call.

& {
    $ErrorActionPreference = 'Stop'
    $SelfTest = $true
    $appRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
    . (Join-Path $appRoot 'lib\Charts.ps1')
    . (Join-Path $appRoot 'lib\Dashboard.ps1')
    . (Join-Path $appRoot 'lib\NetworkDefense.ps1')

    ## Replace operating system requests with anonymous examples.
    function Get-NetTCPConnection {
        [pscustomobject] @{
            OwningProcess = 0; State = 'Established'; LocalAddress = '::1'
            LocalPort = 4000; RemoteAddress = '2001:db8::1'; RemotePort = 80
        }
    }
    function Get-NetUDPEndpoint {
        [pscustomobject] @{ OwningProcess = 0; LocalAddress = '0.0.0.0'; LocalPort = 123 }
    }
    function Get-WinEvent {
        $sample = [datetime] '2026-01-01 11:45:00'
        foreach ($offset in 0, 15, 60) {
            [pscustomobject] @{ TimeCreated = $sample.AddMinutes(-$offset); Message = 'Sensitive detail' }
        }
    }
    function Get-CimInstance {
        param ($Namespace, $ClassName)
        if ($ClassName -eq 'Win32_EncryptableVolume') {
            [pscustomobject] @{ DriveLetter = 'C:'; ProtectionStatus = 1; ConversionStatus = 1 }
        }
        else {
            [pscustomobject] @{ AntivirusEnabled = $true; IsTamperProtected = $false; AMEngineVersion = 'Example' }
        }
    }
    function Get-SmbShare {
        [pscustomobject] @{
            Name = 'Example'; Special = $false; ShareType = 'Disk'; Path = 'C:\Example'
            SecurityDescriptor = 'D:(A;;FA;;;WD)'
        }
    }
    function New-Object {
        param ($ComObject)
        if ($ComObject -ne 'HNetCfg.FwPolicy2') { throw 'Unexpected COM request.' }
        $rule = [pscustomobject] @{
            Name = 'Example'; Enabled = $true; Direction = 1; Action = 1
            Protocol = 6; LocalPorts = '80'; Profiles = 3
        }
        $policy = [pscustomobject] @{ CurrentProfileTypes = 2; Rules = @($rule) }
        $policy | Add-Member ScriptMethod FirewallEnabled { $true }
        $policy | Add-Member ScriptMethod DefaultInboundAction { 0 }
        $policy | Add-Member ScriptMethod DefaultOutboundAction { 1 }
        $policy | Add-Member ScriptMethod BlockAllInboundTraffic { $false }
        return $policy
    }

    $sockets = @(Get-DefenseRows Connections)
    if ($sockets.Count -ne 2 -or $sockets[0].Remote -ne '[2001:db8::1]:80' -or $sockets[1].Remote) {
        throw 'Socket state or IPv6 formatting failed.'
    }
    $firewall = @(Get-DefenseRows Firewall)
    if ($firewall.Count -ne 4 -or $firewall[3].Profile -ne 'Domain, Private' -or $firewall[3].Action -ne 'Allow') {
        throw 'Firewall settings and rules failed.'
    }
    $failure = @(Get-DefenseRows SignIns)
    if ($failure.Count -ne 2 -or $failure[0].Failures -ne 2 -or ($failure | ConvertTo-Json) -match 'Sensitive') {
        throw 'Sign-in aggregation or privacy check failed.'
    }
    $protection = @(Get-DefenseRows Protection)
    if ($protection[-1].Details -ne 'Fully encrypted' -or $protection[0].Status -ne 'Enabled') {
        throw 'Protection summary failed.'
    }
    $wireless = @(ConvertFrom-WirelessReport @('Name : Wi-Fi', 'State : connected', 'SSID : Example', 'Signal : 94%', 'Profile : Hidden'))
    if ($wireless.Count -ne 1 -or $wireless[0].Signal -ne '94%' -or $wireless[0].ContainsKey('Profile')) {
        throw 'Wireless summary failed.'
    }
    if ((Get-DefenseRows Shares).Access -ne '1 allow / 0 deny') { throw 'Share ACL count failed.' }

    foreach ($text in 'example.test', '192.0.2.10', '2001:db8::10') { Get-ConnectionTarget $text | Out-Null }
    foreach ($text in '', '192.0.2.0/24', '224.0.0.1', '::', '192.0.2.1,192.0.2.2', 'one two', 'example.test:80', 'https://example.test') {
        $rejected = $false
        try { Get-ConnectionTarget $text | Out-Null }
        catch { $rejected = $true }
        if (!$rejected) { throw "Invalid diagnostic input accepted: $text" }
    }

    ## Build the page offscreen with two synthetic adapters.
    $ui = @{ Connectivity = [Windows.Controls.Grid]::new() }
    $window = [Windows.Window]::new()
    $window.Content = $ui.Connectivity
    $state = @{
        View = 'Connectivity'
        Clock = [Diagnostics.Stopwatch]::StartNew()
        Settings = @{ Interval = 2 }
        History = @()
    }
    for ($i = 0; $i -lt 12; $i++) {
        $state.History += [pscustomobject] @{
            Timestamp = (Get-Date).AddSeconds(-24 + 2 * $i)
            AdapterRates = @(
                [pscustomobject] @{ Name = 'Adapter A'; DownloadMbps = $i; UploadMbps = $i / 2 }
                [pscustomobject] @{ Name = 'Adapter B'; DownloadMbps = 100; UploadMbps = 10 }
            )
        }
    }
    Initialize-Connectivity
    $page = $state.Connectivity
    if (!$page.Started -or !$page.EventTimeline) { throw 'Session connection timeline was not initialized.' }
    $page.Manager = [pscustomobject] @{ IsConnected = $true; IsConnectedToInternet = $true }
    $ui.Connectivity.Measure([Windows.Size]::new(900, 650))
    $ui.Connectivity.Arrange([Windows.Rect]::new(0, 0, 900, 650))
    $ui.Connectivity.UpdateLayout()
    Show-Connectivity
    if ($page.Bandwidth.Tag.Samples.Count -ne 12 -or $page.Observations.Count -ne 1) { throw 'Missing telemetry.' }
    if ($page.Events.Count -ne 1 -or $page.Events[0].Message -notmatch 'Internet access') { throw 'Initial connection status was not recorded.' }
    $page.Manager.IsConnectedToInternet = $false
    $page.Manager.IsConnected = $false
    Add-ConnectivityStatus
    Add-ConnectivityStatus
    $page.Manager.IsConnectedToInternet = $true
    $page.Manager.IsConnected = $true
    Add-ConnectivityStatus
    if ($page.Events.Count -ne 3 -or (Get-ConnectionTimelineText) -notmatch 'Offline') { throw 'Connection changes were not recorded exactly once.' }
    Step-Adapter 1
    Update-Connectivity
    if ($page.Adapter.Text -ne 'Adapter B' -or $page.Down.Text -notmatch '100 Mbps') { throw 'Adapter switch failed.' }

    $page.Target.Text = 'example.test'
    Start-ConnectionTest 'Ping'
    if ($page.Mode -ne 'Idle' -or $page.Diagnostic.Text -notmatch 'off in self-test') { throw 'Self-test guard failed.' }
    ## Simulate a slow neighbor request: the click schedules a worker instead
    ## of querying Windows on the UI thread, then displays the returned rows.
    function Start-Work { param ($Kind, $Code, $Arguments, $View) $script:neighborRequest = $Kind }
    $script:neighborRequest = $null
    Show-LocalNeighbors
    if (!$page.NeighborBusy -or $script:neighborRequest -ne 'Neighbors') { throw 'Neighbor query was not scheduled.' }
    Update-Connectivity
    if ($page.Trace.IsEnabled -or $page.Monitor.IsEnabled -or $page.Neighbors.IsEnabled) { throw 'A diagnostic remained available during neighbor lookup.' }
    Complete-LocalNeighbors @([pscustomobject] @{ InterfaceAlias = 'Example'; IPAddress = '192.0.2.1'; LinkLayerAddress = '00-11-22-33-44-55'; State = 'Reachable' })
    if ($page.NeighborBusy -or $page.Diagnostic.Text -notmatch '192\.0\.2\.1') { throw 'Neighbor lookup did not display the result.' }
    Complete-LocalNeighbors @()
    if ($page.Diagnostic.Text -notmatch 'no usable') { throw 'Empty neighbor cache was not reported.' }
    ## Exercise the real worker handoff with invented rows, without querying
    ## Windows or contacting a network destination.
    . (Join-Path $appRoot 'lib\Workers.ps1')
    $state.Work = @{}
    $state.Workers = @{}
    $neighborScript = {
        param ($Root)
        Start-Sleep -Milliseconds 100
        [pscustomobject] @{ InterfaceAlias = 'Example'; IPAddress = '192.0.2.2'; LinkLayerAddress = '00-11-22-33-44-55'; State = 'Reachable' }
    }
    try {
        Show-LocalNeighbors
        $wait = [Diagnostics.Stopwatch]::StartNew()
        while ($state.Work.Neighbors -and $wait.Elapsed.TotalSeconds -lt 10) {
            Receive-Work 'Neighbors'
            Start-Sleep -Milliseconds 20
        }
        if ($state.Work.Neighbors -or $page.NeighborBusy -or $page.Diagnostic.Text -notmatch '192\.0\.2\.2') { throw 'Background neighbor handoff failed.' }
    }
    finally { Stop-Workers }
    Add-PingObservation 'Success' 0
    Add-PingObservation 'TimedOut' $null
    if ($page.Diagnostic.Text -notmatch '1 of 2 replies') { throw 'Missing ping and zero-latency distinction failed.' }
    if ((Get-ConnectionTimelineText) -notmatch 'No reply') { throw 'A user-started check result was missing from the timeline.' }
    for ($i = 0; $i -lt 220; $i++) { Add-ConnectionEvent "Example $i" }
    if ($page.Events.Count -ne 200 -or $page.Events[0].Message -ne 'Example 20') { throw 'Connection timeline is not bounded.' }
    $page.Mode = 'Ping'
    $state.View = 'Overview'
    Update-Connectivity
    if ($page.Mode -ne 'Idle') { throw 'Navigation left a test active.' }
    Stop-Connectivity
    Write-Output 'Passed the six local defense views, adapter switching, status history and offline diagnostic checks.'
}
