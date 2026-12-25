## Local Windows diagnostics for Pulse
##
## The first six views only read this computer. Even a remote IP in the
## Connections table comes from Windows' own socket list. It is never probed.
## Only the buttons on Connectivity can start a lookup or a one-host ping.

function Format-SocketAddress {
    param ([string] $Address, [int] $Port)

    ## Brackets distinguish the end of an IPv6 address from its port.
    if ($Address.Contains(':')) { return "[$Address]:$Port" }
    return "$Address" + ':' + $Port
}

function Get-ConnectionRows {
    ## Windows can release a socket or reuse a PID while we read these lists.
    ## Show the best available process label, never interpret it as identity.
    $names = @{}
    foreach ($app in [Diagnostics.Process]::GetProcesses()) {
        try { $names[$app.Id] = $app.ProcessName }
        catch { continue }
        finally { $app.Dispose() }
    }

    foreach ($protocol in 'TCP', 'UDP') {
        try {
            $sockets = if ($protocol -eq 'TCP') {
                Get-NetTCPConnection -ErrorAction Stop
            }
            else { Get-NetUDPEndpoint -ErrorAction Stop }
        }
        catch {
            [pscustomobject] @{
                Application = 'Windows socket list'
                PID         = $null
                Protocol    = $protocol
                State       = 'Unavailable'
                Local       = 'Try Resource Monitor or check your Windows permissions.'
                Remote      = ''
            }
            continue
        }

        foreach ($socket in $sockets) {
            $ownerId = [int] $socket.OwningProcess
            $appName = $names[$ownerId]
            if ($ownerId -eq 0) { $appName = 'No current owner' }
            elseif (!$appName) { $appName = 'Unknown or exited' }

            ## UDP endpoints have no persistent peer, and a listening socket
            ## has yet to accept a connection. Keep Remote blank in both cases.
            $remote = ''
            $status = 'Bound'
            if ($protocol -eq 'TCP') {
                $status = [string] $socket.State
                if ($socket.RemotePort -gt 0) {
                    $remote = Format-SocketAddress $socket.RemoteAddress $socket.RemotePort
                }
            }

            [pscustomobject] @{
                Application = $appName
                PID         = $ownerId
                Protocol    = $protocol
                State       = $status
                Local       = Format-SocketAddress $socket.LocalAddress $socket.LocalPort
                Remote      = $remote
            }
        }
    }
}

function Get-FirewallRows {
    ## Windows Firewall exposes a local, read-only view through these
    ## properties. Read profile defaults and enabled inbound rules separately.
    $policy = $null
    $profiles = [ordered] @{ Domain = 1; Private = 2; Public = 4 }
    $actions = @('Block', 'Allow')
    $protocols = @{ 6 = 'TCP'; 17 = 'UDP'; 1 = 'ICMPv4'; 58 = 'ICMPv6'; 256 = 'Any' }
    try {
        $policy = New-Object -ComObject HNetCfg.FwPolicy2 -ErrorAction Stop
        foreach ($name in $profiles.Keys) {
            $id = $profiles[$name]
            $enabled = if ($policy.FirewallEnabled($id)) { 'Enabled' } else { 'Disabled' }
            $activity = if ($policy.CurrentProfileTypes -band $id) { 'Active' } else { 'Inactive' }
            $inbound = $actions[[int] $policy.DefaultInboundAction($id)]
            $outbound = $actions[[int] $policy.DefaultOutboundAction($id)]
            $override = if ($policy.BlockAllInboundTraffic($id)) { '  All inbound traffic blocked.' }
            [pscustomobject] @{
                Policy   = 'Profile defaults'
                Profile  = $name
                Action   = $enabled
                Protocol = ''
                Ports    = ''
                Details  = "$activity profile. Inbound $inbound / outbound $outbound.$override"
            }
        }

        ## A rule is only a configuration entry. Profile, program and address
        ## restrictions can change whether it applies to a particular packet.
        foreach ($rule in $policy.Rules) {
            if (!$rule.Enabled -or $rule.Direction -ne 1) { continue }
            $profileNames = foreach ($name in $profiles.Keys) {
                if ($rule.Profiles -band $profiles[$name]) { $name }
            }
            $number = [int] $rule.Protocol
            $protocol = if ($protocols[$number]) { $protocols[$number] } else { [string] $number }
            $ports = if ($number -in 6, 17) { [string] $rule.LocalPorts } else { '' }
            $details = @('Enabled inbound rule')
            if ($rule.ApplicationName) { $details += "App $($rule.ApplicationName)" }
            if ($rule.ServiceName) { $details += "Service $($rule.ServiceName)" }
            if ($rule.RemoteAddresses) { $details += "Sources $($rule.RemoteAddresses)" }
            [pscustomobject] @{
                Policy   = [string] $rule.Name
                Profile  = $profileNames -join ', '
                Action   = $actions[[int] $rule.Action]
                Protocol = $protocol
                Ports    = $ports
                Details  = $details -join '  /  '
            }
        }
    }
    catch {
        [pscustomobject] @{
            Policy = 'Windows Firewall'; Profile = ''; Action = 'Unavailable'
            Protocol = ''; Ports = ''
            Details = 'Windows could not read all profile and rule settings. Open Firewall to check local policy.'
        }
    }
    finally {
        if ($policy -and [Runtime.InteropServices.Marshal]::IsComObject($policy)) {
            [void] [Runtime.InteropServices.Marshal]::ReleaseComObject($policy)
        }
    }
}

function Get-FailureRows {
    ## Only retain timestamps for event 4625. A sign-in failure can be a
    ## typing mistake, an expired password or a service needing attention.
    ## Group by local hour with the UTC offset to distinguish DST changes.
    $filter = @{ LogName = 'Security'; Id = 4625; StartTime = (Get-Date).AddHours(-24) }
    try {
        $times = @(Get-WinEvent -FilterHashtable $filter -MaxEvents 2001 -ErrorAction Stop |
            ForEach-Object { $_.TimeCreated })
    }
    catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') {
            $times = @()
        }
        else {
            [pscustomobject] @{
                Hour = 'Last 24 hours'; Failures = $null; First = ''; Latest = ''
                Details = 'Security log unavailable. Check Event Viewer or run Pulse as administrator.'
            }
            return
        }
    }
    if (!$times.Count) {
        [pscustomobject] @{
            Hour = 'Last 24 hours'; Failures = 0; First = ''; Latest = ''
            Details = 'No event 4625 records found. Audit settings and log retention determine what is recorded.'
        }
        return
    }

    $detail = 'Local Security log, event 4625, last 24 hours.'
    if ($times.Count -gt 2000) {
        $detail += ' Limited to 2,000 newest records.'
        $times = $times[0..1999]
    }
    $hours = $times | Group-Object { $_.ToString('yyyy-MM-dd HH:00 zzz') }
    foreach ($hour in ($hours | Sort-Object { $_.Group[0] } -Descending)) {
        [pscustomobject] @{
            Hour     = $hour.Name
            Failures = $hour.Count
            First    = $hour.Group[-1].ToString('HH:mm:ss')
            Latest   = $hour.Group[0].ToString('HH:mm:ss')
            Details  = $detail
        }
    }
}

function New-DefenseRow {
    param ($Area, $Check, $Status, $Details)

    [pscustomobject] @{
        Area    = $Area
        Check   = $Check
        Status  = [string] $Status
        Details = [string] $Details
    }
}

function Get-ProtectionRows {
    ## Scope these results to Microsoft Defender. A different antivirus
    ## provider can be active. Windows Security lists registered providers.
    try {
        $defender = Get-CimInstance -Namespace 'root\Microsoft\Windows\Defender' -ClassName MSFT_MpComputerStatus -ErrorAction Stop
        if (!$defender) { throw 'No Defender status available.' }
        $checks = [ordered] @{
            AntivirusEnabled             = 'Antivirus'
            RealTimeProtectionEnabled    = 'Real-time protection'
            BehaviorMonitorEnabled       = 'Behavior monitoring'
            NISEnabled                   = 'Network inspection'
            IsTamperProtected            = 'Tamper protection'
        }
        foreach ($key in $checks.Keys) {
            $flag = $defender.$key
            $status = if ($null -eq $flag) { 'Unavailable' } elseif ($flag) { 'Enabled' } else { 'Disabled' }
            New-DefenseRow 'Defender' $checks[$key] $status "Engine $($defender.AMEngineVersion)"
        }

        $signature = $defender.AntivirusSignatureLastUpdated
        $label = if ($signature) { $signature.ToString('yyyy-MM-dd HH:mm') } else { 'Unavailable' }
        New-DefenseRow 'Defender' 'Signature update' $label "Version $($defender.AntivirusSignatureVersion)"
        foreach ($kind in 'Quick', 'Full') {
            $field = $kind + 'ScanEndTime'
            $end = $defender.$field
            $label = if ($end -and $end.Year -gt 1601) { $end.ToString('yyyy-MM-dd HH:mm') } else { 'Unavailable' }
            New-DefenseRow 'Defender' "$kind scan" $label 'Last recorded completion time'
        }
    }
    catch {
        New-DefenseRow 'Defender' 'Provider status' 'Unavailable' 'Check Windows Security for antivirus provider details.'
    }

    ## Request protection and conversion state only. This never asks for
    ## passwords, recovery material, key protectors or key identifiers.
    try {
        $location = 'root\CIMV2\Security\MicrosoftVolumeEncryption'
        $volumes = Get-CimInstance -Namespace $location -ClassName Win32_EncryptableVolume -Property DriveLetter,ProtectionStatus,ConversionStatus -ErrorAction Stop
        if (!$volumes) { throw 'No supported volumes.' }
        $states = @('Fully decrypted', 'Fully encrypted', 'Encrypting', 'Decrypting', 'Encryption paused', 'Decryption paused')
        foreach ($volume in $volumes) {
            $drive = if ($volume.DriveLetter) { $volume.DriveLetter } else { 'Volume without letter' }
            $status = switch ($volume.ProtectionStatus) { 0 { 'Disabled' } 1 { 'Enabled' } default { 'Unknown' } }
            $conversion = $volume.ConversionStatus
            $detail = if ($null -ne $conversion -and $conversion -in 0..5) { $states[[int] $conversion] } else { 'Conversion status unknown' }
            New-DefenseRow 'BitLocker' "$drive protection" $status $detail
        }
    }
    catch {
        New-DefenseRow 'BitLocker' 'Volume status' 'Unavailable' 'Check Windows edition, volume support and administrator permissions.'
    }
}

function ConvertFrom-WirelessReport {
    param ([string[]] $Lines)

    ## Keep a short allowlist of connection properties. Windows localizes
    ## the labels. If they do not match, use the adapter-only fallback below.
    $keys = 'Name', 'State', 'SSID', 'Signal', 'Radio type', 'Channel', 'Authentication', 'Cipher', 'Band'
    $record = $null
    foreach ($line in $Lines) {
        if ($line -notmatch '^\s*([^:]+?)\s*:\s*(.*?)\s*$') { continue }
        $key = $Matches[1]
        $value = $Matches[2]
        if ($key -notin $keys) { continue }
        if ($key -eq 'Name') {
            if ($record) { $record }
            $record = @{}
        }
        if ($record) { $record[$key] = $value }
    }
    if ($record) { $record }
}

function Get-WirelessRows {
    ## Only query the current interfaces. No scans, network enumeration,
    ## saved profiles or credentials are needed to see the signal level.
    $wireless = @([Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() |
        Where-Object { $_.NetworkInterfaceType -eq 'Wireless80211' })
    if (!$wireless.Count) {
        [pscustomobject] @{
            Adapter = 'Wi-Fi'; Status = 'Unavailable'; Network = ''; Signal = ''; Radio = ''; Channel = ''
            Details = 'Windows did not report a wireless adapter.'
        }
        return
    }
    $records = @()
    try {
        $netsh = Join-Path ([Environment]::SystemDirectory) 'netsh.exe'
        $lines = & $netsh wlan show interfaces 2>$null
        if ($LASTEXITCODE -eq 0) { $records = @(ConvertFrom-WirelessReport $lines) }
    }
    catch { Write-Verbose 'The wireless connection report is unavailable.' }
    foreach ($record in $records) {
        $details = @($record.Band, $record.Authentication, $record.Cipher) | Where-Object { $_ }
        [pscustomobject] @{
            Adapter = $record.Name
            Status  = $record.State
            Network = $record.SSID
            Signal  = $record.Signal
            Radio   = $record.'Radio type'
            Channel = $record.Channel
            Details = $details -join '  /  '
        }
    }
    if (!$records.Count) {
        foreach ($adapter in $wireless) {
            [pscustomobject] @{
                Adapter = $adapter.Name; Status = [string] $adapter.OperationalStatus
                Network = ''; Signal = ''; Radio = ''; Channel = ''
                Details = 'Only adapter state is available. Check WLAN service, Windows location permissions and language support.'
            }
        }
    }
}

function Get-ShareRows {
    ## Ask this PC's SMB server for its own shares. Read the local security
    ## descriptor without translating any account identifiers into names.
    try {
        $shares = Get-SmbShare -ErrorAction Stop
        foreach ($share in $shares) {
            $access = 'Unavailable'
            $detail = 'Share permissions only. File and folder permissions can impose more restrictions.'
            if ($share.SecurityDescriptor) {
                try {
                    $acl = [Security.AccessControl.RawSecurityDescriptor]::new([string] $share.SecurityDescriptor).DiscretionaryAcl
                    if ($null -ne $acl) {
                        $allow = 0
                        $deny = 0
                        foreach ($entry in $acl) {
                            if ($entry.AceQualifier -eq 'AccessAllowed') { $allow++ }
                            if ($entry.AceQualifier -eq 'AccessDenied') { $deny++ }
                        }
                        $access = "$allow allow / $deny deny"
                    }
                }
                catch { Write-Verbose 'Cannot read this share permission list.' }
            }
            [pscustomobject] @{
                Share   = $share.Name
                Kind    = if ($share.Special) { 'Special' } else { [string] $share.ShareType }
                Path    = [string] $share.Path
                Access  = $access
                Details = $detail
            }
        }
    }
    catch {
        ## The local registry persists ordinary file shares. It does not
        ## include every administrative share and cannot show effective ACLs.
        $key = Get-Item 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Shares' -ErrorAction SilentlyContinue
        if (!$key -or !$key.ValueCount) { throw 'SMB share details unavailable. Check Computer Management and your permissions.' }
        foreach ($name in $key.GetValueNames()) {
            $values = $key.GetValue($name)
            $path = @($values | Where-Object { $_ -like 'Path=*' } | Select-Object -First 1)
            [pscustomobject] @{
                Share = $name; Kind = 'Configured'; Path = ($path -join '') -replace '^Path=', ''
                Access = 'Unavailable'; Details = 'Saved configuration only. Check Computer Management for active shares.'
            }
        }
    }
}

function Get-DefenseRows {
    param (
        [Parameter(Mandatory)]
        [ValidateSet('Connections', 'Firewall', 'SignIns', 'Protection', 'WiFi', 'Shares')]
        [string] $View
    )

    switch ($View) {
        'Connections' { Get-ConnectionRows | Sort-Object Application, PID, Protocol }
        'Firewall'    { Get-FirewallRows }
        'SignIns'     { Get-FailureRows }
        'Protection'  { Get-ProtectionRows }
        'WiFi'        { Get-WirelessRows }
        'Shares'      { Get-ShareRows | Sort-Object Share }
    }
}

## Live connectivity, local history and opt-in diagnostics

function Initialize-Connectivity {
    $layout = Import-Layout 'Connectivity'
    $ui.Connectivity.Children.Add($layout) | Out-Null

    $page = @{
        Names        = @()
        Selected     = ''
        Observations = [Collections.Generic.List[object]]::new()
        Events       = [Collections.Generic.List[object]]::new()
        Probes       = [Collections.Generic.List[object]]::new()
        LastStatus   = -5000
        Redraw       = $true
        Started      = $true
        Mode         = 'Idle'
        TraceBusy    = $false
        NeighborBusy = $false
    }
    $state.Connectivity = $page

    $names = @('AppHistory', 'AppRates', 'Access', 'AccessDot', 'Timeline', 'TimelineHint',
               'Adapter', 'Down', 'Up', 'SampleTime', 'Previous', 'Next', 'Position', 'Bandwidth',
               'Monitor', 'Resolve', 'Trace', 'Neighbors', 'Target', 'Hint', 'Diagnostic', 'Latency', 'EmptyLatency',
               'SavedTargets', 'SaveTarget', 'RemoveTarget', 'EventTimeline')
    foreach ($key in $names) { $page[$key] = $layout.FindName($key) }

    if (!$SelfTest) {
        try { foreach ($target in @(Read-SavedTargets $state.DataPath)) { [void] $page.SavedTargets.Items.Add($target) } }
        catch { Set-DiagnosticText 'Saved destinations could not be read. You can enter a host manually.' }
    }

    ## Each of the 120 slots represents one five-second observation.
    for ($i = 0; $i -lt 120; $i++) {
        $slot = [Windows.Controls.Border]::new()
        $slot.Margin = '1,0'
        $slot.CornerRadius = '2'
        $slot.Background = '#28364B'
        $page.Timeline.Children.Add($slot) | Out-Null
    }

    $signals['PingMs'] = @('Latency', '#AD96FF', ' ms')
    Enable-ChartInspection $page.Bandwidth
    Enable-ChartInspection $page.Latency
    $layout.Add_SizeChanged({ $state.Connectivity.Redraw = $true })
    $page.Previous.Add_Click({ Step-Adapter -Direction -1 })
    $page.Next.Add_Click({ Step-Adapter -Direction 1 })
    $page.AppHistory.Add_Click({ Open-SystemTool 'Data usage' })
    $page.AppRates.Add_Click({ Open-SystemTool 'Resource Monitor' })
    $page.EventTimeline.Add_Click({ Show-ConnectionTimeline })
    $page.Target.Add_TextChanged({
        $state.Connectivity.Hint.Visibility = if ($this.Text.Length) { 'Collapsed' } else { 'Visible' }
    })
    $page.Resolve.Add_Click({ Start-ConnectionTest 'DNS' })
    $page.Monitor.Add_Click({
        if ($state.Connectivity.Mode -eq 'Idle') { Start-ConnectionTest 'Ping' }
        else { Stop-ConnectionTest 'Stopped. No further requests will be sent.' }
    })
    $page.Trace.Add_Click({ Start-TraceRoute })
    $page.Neighbors.Add_Click({ Show-LocalNeighbors })
    $page.SavedTargets.Add_SelectionChanged({
        if ($state.Connectivity.SavedTargets.SelectedItem) {
            $state.Connectivity.Target.Text = [string] $state.Connectivity.SavedTargets.SelectedItem
        }
    })
    $page.SaveTarget.Add_Click({ Update-SavedDestination 'Save' })
    $page.RemoveTarget.Add_Click({ Update-SavedDestination 'Remove' })
}

## Session-only events avoid filling disk or repeatedly recording each ping.
## Only Windows status changes and user-requested diagnostic transitions are kept.
function Add-ConnectionEvent {
    param ([string] $Message, [datetime] $Timestamp = (Get-Date))
    $events = $state.Connectivity.Events
    $events.Add([pscustomobject] @{ Timestamp = $Timestamp; Message = $Message })
    while ($events.Count -gt 200) { $events.RemoveAt(0) }
}

function Get-ConnectionTimelineText {
    $events = $state.Connectivity.Events
    $lines = @('Windows status is observed while Pulse is open and monitoring is live.',
               'Gaps, blocked ping and local-only access do not identify an outage cause.',
               'These session entries can contain the destinations you checked.', '')
    if (!$events.Count) { $lines += 'No connection events have been observed yet.' }
    else {
        foreach ($entry in $events) { $lines += ('{0:yyyy-MM-dd HH:mm:ss}  /  {1}' -f $entry.Timestamp, $entry.Message) }
    }
    return $lines -join [Environment]::NewLine
}

function Show-ConnectionTimeline {
    $dialog = [Windows.Window]::new()
    $dialog.Title = 'Pulse | Connection timeline'
    $dialog.Owner = $window
    $dialog.WindowStartupLocation = 'CenterOwner'
    $dialog.Width = 760; $dialog.Height = 520
    $dialog.MinWidth = 400; $dialog.MinHeight = 300
    $panel = [Windows.Controls.DockPanel]::new()
    $panel.Margin = '14'
    $refresh = [Windows.Controls.Button]::new()
    $refresh.Content = 'Refresh timeline'; $refresh.Padding = '10,6'; $refresh.Margin = '0,0,0,8'
    [Windows.Controls.DockPanel]::SetDock($refresh, 'Top')
    [void] $panel.Children.Add($refresh)
    $text = [Windows.Controls.TextBox]::new()
    $text.IsReadOnly = $true; $text.AcceptsReturn = $true; $text.TextWrapping = 'Wrap'
    $text.VerticalScrollBarVisibility = 'Auto'; $text.Text = Get-ConnectionTimelineText
    [void] $panel.Children.Add($text)
    $refresh.Add_Click({ $text.Text = Get-ConnectionTimelineText })
    $dialog.Content = $panel
    [void] $dialog.ShowDialog()
}

function Update-SavedDestination {
    param ([ValidateSet('Save', 'Remove')] [string] $Action)
    $page = $state.Connectivity
    try {
        if ($SelfTest) { throw 'Saving destinations is unavailable in self-test mode.' }
        $targets = @($page.SavedTargets.Items | ForEach-Object { [string] $_ })
        if ($Action -eq 'Save') {
            $destination = (Get-ConnectionTarget $page.Target.Text).Name
            if ($destination -notin $targets) { $targets += $destination }
        }
        else {
            $selected = [string] $page.SavedTargets.SelectedItem
            if (!$selected) { throw 'Select a saved destination to remove.' }
            $targets = @($targets | Where-Object { $_ -ne $selected })
        }
        if ($targets.Count -gt 10) { throw 'Save at most 10 destinations.' }
        Save-SavedTargets $state.DataPath $targets
        $page.SavedTargets.Items.Clear()
        foreach ($target in $targets) { [void] $page.SavedTargets.Items.Add($target) }
        Set-DiagnosticText 'Saved destinations updated. Select one to check it.'
    }
    catch [System.ArgumentException] { Set-DiagnosticText 'Enter one valid host or IP address.' }
    catch { Set-DiagnosticText 'Could not update saved destinations. Check the entry and Pulse data folder.' }
}

function Step-Adapter {
    param ([int] $Direction)

    $page = $state.Connectivity
    $count = $page.Names.Count
    if ($count -lt 2) { return }
    $current = [array]::IndexOf($page.Names, $page.Selected)
    $page.Selected = $page.Names[($current + $Direction + $count) % $count]
    $page.Redraw = $true
}

function Show-AdapterHistory {
    $page = $state.Connectivity
    $last = if ($state.History.Count) { $state.History[-1] }
    $page.LastReading = $last.Timestamp
    $page.Names = @($last.AdapterRates | Where-Object { $_.Name } | Select-Object -ExpandProperty Name | Sort-Object -Unique)
    $count = $page.Names.Count
    $page.Previous.IsEnabled = $page.Next.IsEnabled = $count -gt 1
    if (!$count) {
        $page.Adapter.Text = 'Waiting for active adapter counters'
        $page.Down.Text = $page.Up.Text = $page.Position.Text = $page.SampleTime.Text = ''
        $page.Bandwidth.Children.Clear()
        $page.Bandwidth.Tag = $null
        $page.Bandwidth.ToolTip = $null
        return
    }
    if ($page.Selected -notin $page.Names) { $page.Selected = $page.Names[0] }
    $index = [array]::IndexOf($page.Names, $page.Selected)
    $page.Position.Text = '{0} of {1}' -f ($index + 1), $count
    $page.Adapter.Text = $page.Selected
    $page.Adapter.ToolTip = $page.Selected

    ## Use only this interface's own readings. A missing sample breaks the
    ## line rather than showing a zero when the adapter disappears.
    $start = $last.Timestamp.AddMinutes(-1)
    $samples = @(foreach ($item in $state.History) {
        if ($item.Timestamp -lt $start) { continue }
        $match = $null
        foreach ($rate in $item.AdapterRates) {
            if ($rate.Name -eq $page.Selected) { $match = $rate; break }
        }
        [pscustomobject] @{
            Timestamp = $item.Timestamp
            DownloadMbps = $match.DownloadMbps
            UploadMbps = $match.UploadMbps
        }
    })
    $page.Down.Text = 'Download  ' + (Format-Reading $samples[-1].DownloadMbps ' Mbps' '0.###')
    $page.Up.Text = 'Upload  ' + (Format-Reading $samples[-1].UploadMbps ' Mbps' '0.###')
    $page.SampleTime.Text = '1 min  /  {0:HH:mm:ss}' -f $last.Timestamp
    Show-Chart $page.Bandwidth @('DownloadMbps', 'UploadMbps') $samples -WindowSeconds 60
}

function Add-ConnectivityStatus {
    ## Network List Manager gives the OS's current opinion. Reading this
    ## property never starts a connection to a server chosen by Pulse.
    $page = $state.Connectivity
    $label = 'Status unknown'
    $color = '#8293A9'
    try {
        if (!$page.Manager) {
            $managerType = [type]::GetTypeFromCLSID([guid] 'DCB00C01-570F-4A9B-8D69-199FDBA5723B')
            $page.Manager = [Activator]::CreateInstance($managerType)
        }
        if ($page.Manager.IsConnectedToInternet) { $label = 'Internet access'; $color = '#4DE3BA' }
        elseif ($page.Manager.IsConnected) { $label = 'Local access only'; $color = '#FFC478' }
        else { $label = 'Offline'; $color = '#FF8EAD' }
    }
    catch { Write-Verbose 'Network List Manager is unavailable.' }

    $page.Access.Text = "Windows reports   /   $label"
    $page.AccessDot.Fill = $color
    $time = Get-Date
    $now = $state.Clock.ElapsedMilliseconds
    $history = $page.Observations
    ## Insert muted slots after a long sleep so the history cannot imply
    ## connectivity while the computer was sleeping or Pulse was paused.
    if ($history.Count) {
        $gap = [math]::Min(120, [int] [math]::Floor(($now - $page.LastStatus) / 5000) - 1)
        if ($gap -gt 0) { Add-ConnectionEvent 'Monitoring gap: status was not observed continuously.' $time; $page.LastObservedStatus = $null }
        for ($j = 0; $j -lt $gap; $j++) { $history.Add($null) }
    }
    if ($page.LastObservedStatus -ne $label) {
        Add-ConnectionEvent "Windows reports: $label." $time
        $page.LastObservedStatus = $label
    }
    $history.Add(@{ Color = $color; Hint = ('{0:HH:mm:ss}  /  {1}' -f $time, $label) })
    $page.LastStatus = $now
    while ($history.Count -gt 120) { $history.RemoveAt(0) }
    for ($i = 0; $i -lt $history.Count; $i++) {
        $slot = $page.Timeline.Children[120 - $history.Count + $i]
        $record = $history[$i]
        $slot.Background = if ($record) { $record.Color } else { '#28364B' }
        $slot.ToolTip = if ($record) { $record.Hint } else { 'No observation' }
    }
    $page.TimelineHint.Text = '10 min   /   Green  Internet     Amber  local only     Pink  offline     Gray  unknown    /    {0:HH:mm:ss}' -f $time
}

function Test-PingAddress {
    param ([Net.IPAddress] $Address)

    ## Avoid unspecified, broadcast and multicast destinations. The tool
    ## is for checking one known endpoint under the operator's control.
    if (!$Address) { return $false }
    if ($Address.IsIPv4MappedToIPv6) { $Address = $Address.MapToIPv4() }
    if ($Address.AddressFamily -eq 'InterNetworkV6') {
        return !$Address.IsIPv6Multicast -and !$Address.Equals([Net.IPAddress]::IPv6Any)
    }
    $bytes = $Address.GetAddressBytes()
    return $bytes[0] -gt 0 -and $bytes[0] -lt 224 -and $bytes[3] -ne 255
}

function Get-ConnectionTarget {
    param ([string] $Text)

    ## Accept exactly one host or IP. A URL, command, list, range or CIDR
    ## block is never passed on to the Windows name resolver.
    $name = $Text.Trim()
    $address = $null
    if ([Net.IPAddress]::TryParse($name, [ref] $address)) {
        if ($address.AddressFamily -eq 'InterNetwork' -and $address.ToString() -ne $name) {
            throw 'Enter the full dotted IPv4 address.'
        }
        if (!(Test-PingAddress $address)) { throw 'Choose one unicast destination.' }
    }
    else {
        $label = '[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?'
        if (!$name -or $name.Length -gt 253 -or $name -match '^[0-9.]+$' -or $name -notmatch "^$label(?:\.$label)*\.?$") {
            throw 'Enter one DNS name or IP address without a URL, port or range.'
        }
    }
    return @{ Name = $name; Address = $address }
}

function Set-DiagnosticText {
    param ($Message)
    $state.Connectivity.Diagnostic.Text = $Message
    $state.Connectivity.Diagnostic.ToolTip = $Message
}

function Get-LocalNeighborRows {
    ## The worker reads the existing cache. No network scan is performed.
    Get-NetNeighbor -ErrorAction Stop |
        Where-Object { $_.LinkLayerAddress -and $_.State -notin 'Incomplete', 'Unreachable' } |
        Sort-Object InterfaceAlias, IPAddress |
        Select-Object InterfaceAlias, IPAddress, LinkLayerAddress, State
}

function Show-LocalNeighbors {
    $page = $state.Connectivity
    if ($page.NeighborBusy -or $page.TraceBusy -or $page.Mode -ne 'Idle' -or $state.Paused -or $state.View -ne 'Connectivity') { return }
    try {
        $page.NeighborBusy = $true
        Set-DiagnosticText 'Reading the local neighbor cache...'
        Start-Work 'Neighbors' $neighborScript @($appRoot) 'Connectivity'
    }
    catch {
        $page.NeighborBusy = $false
        Set-DiagnosticText 'Windows could not start the local neighbor query.'
    }
}

function Complete-LocalNeighbors {
    param ([object[]] $Rows)

    $state.Connectivity.NeighborBusy = $false
    if (!$Rows.Count) {
        Set-DiagnosticText 'Windows has no usable local neighbor-cache entries right now.'
        return
    }
    $limit = 30
    $lines = @('Windows local neighbor cache  /  IP address  /  hardware address  /  state')
    foreach ($row in ($Rows | Select-Object -First $limit)) {
        $lines += ('{0}  /  {1}  /  {2}  /  {3}' -f $row.InterfaceAlias, $row.IPAddress, $row.LinkLayerAddress, $row.State)
    }
    if ($Rows.Count -gt $limit) { $lines += "Showing $limit of $($Rows.Count) cached entries." }
    Set-DiagnosticText ($lines -join "`r`n")
}

function Start-TraceRoute {
    $page = $state.Connectivity
    if ($page.TraceBusy -or $page.NeighborBusy -or $page.Mode -ne 'Idle' -or $state.View -ne 'Connectivity' -or $state.Paused) { return }
    try { $destination = Get-ConnectionTarget $page.Target.Text }
    catch { Set-DiagnosticText 'Enter one DNS name or unicast IP address without a URL, port or range.'; return }
    if ($SelfTest) { Set-DiagnosticText 'Network requests are off in self-test mode.'; return }
    try {
        $page.TraceBusy = $true
        $page.Trace.IsEnabled = $false
        Set-DiagnosticText "Tracing one route to $($destination.Name) (up to 12 hops)..."
        Start-Work 'Trace' $traceScript @($destination.Name) 'Connectivity'
        Add-ConnectionEvent "Trace requested: $($destination.Name)."
    }
    catch {
        $page.TraceBusy = $false
        Set-DiagnosticText 'Windows could not start the trace. Try again.'
    }
}

function Complete-TraceRoute {
    param ([string] $Output)

    $page = $state.Connectivity
    $page.TraceBusy = $false
    $page.Trace.IsEnabled = !$state.Paused
    if ($Output) { Set-DiagnosticText $Output }
    else { Set-DiagnosticText 'Trace route returned no output. The destination or network may block traceroute.' }
    Add-ConnectionEvent 'Trace ended; see diagnostic results for details.'
}

function Stop-ConnectionTest {
    param ($Message)

    $page = $state.Connectivity
    ## Release the ping handle. Any outstanding DNS lookup can finish in
    ## Windows but its result cannot trigger a ping after the user stops.
    if ($page.Mode -ne 'Idle') {
        $summary = if ($Message) { [string] $Message } else { 'Stopped.' }
        if ($summary.Length -gt 512) { $summary = $summary.Substring(0, 512) + '...' }
        Add-ConnectionEvent "$($page.Mode) check ended: $summary"
    }
    if ($page.Pinger) { $page.Pinger.Dispose() }
    $page.Pinger = $null
    $page.Lookup = $null
    $page.Reply = $null
    $page.Address = $null
    $page.Mode = 'Idle'
    $page.Monitor.Content = 'Start ping'
    $page.Resolve.IsEnabled = $page.Target.IsEnabled = $true
    if ($Message) { Set-DiagnosticText $Message }
}

function Start-ConnectionTest {
    param ([ValidateSet('DNS', 'Ping')] [string] $Mode)

    $page = $state.Connectivity
    if ($page.Mode -ne 'Idle' -or $page.NeighborBusy -or $page.TraceBusy -or $state.View -ne 'Connectivity') { return }
    try { $destination = Get-ConnectionTarget $page.Target.Text }
    catch { Stop-ConnectionTest 'Enter one DNS name or unicast IP address without a URL, port or range.'; return }
    if ($Mode -eq 'DNS' -and $destination.Address) { Stop-ConnectionTest 'Resolve DNS expects a name. Start ping accepts an address.'; return }
    if ($SelfTest) { Stop-ConnectionTest 'Network requests are off in self-test mode.'; return }
    try {
        $page.Mode = $Mode
        $page.LastPingStatus = $null
        Add-ConnectionEvent "$Mode check requested: $($destination.Name)."
        $page.Resolve.IsEnabled = $page.Target.IsEnabled = $false
        $page.Monitor.Content = 'Stop'
        $page.Probes.Clear()
        $page.Latency.Children.Clear()
        $page.Latency.Tag = $null
        $page.Latency.ToolTip = $null
        $page.EmptyLatency.Visibility = 'Visible'
        $page.EmptyLatency.Text = 'Waiting for a result'
        $page.Address = $destination.Address
        $page.NextPing = 0

        ## Task-based .NET APIs do the waiting off the WPF thread. The timer
        ## below only reads a result when IsCompleted becomes true.
        if (!$page.Address) {
            Set-DiagnosticText "Resolving $($destination.Name)..."
            $page.Lookup = [Net.Dns]::GetHostAddressesAsync($destination.Name)
            $page.LookupDeadline = $state.Clock.ElapsedMilliseconds + 8000
        }
        else { Set-DiagnosticText "Testing $($page.Address)..." }
    }
    catch { Stop-ConnectionTest 'The connection test could not start. Check the destination and try again.' }
}

function Show-PingHistory {
    $page = $state.Connectivity
    if (!$page.Probes.Count) { return }
    $page.EmptyLatency.Visibility = 'Collapsed'
    Show-Chart $page.Latency @('PingMs') $page.Probes.ToArray() -WindowSeconds 180 -GapSeconds 6
}

function Add-PingObservation {
    param ($Status, $Duration)

    $page = $state.Connectivity
    $pingState = if ($null -ne $Duration) { 'Reply received' } else { 'No reply' }
    if ($page.LastPingStatus -ne $pingState) {
        Add-ConnectionEvent "Ping $($page.Address): $pingState."
        $page.LastPingStatus = $pingState
    }
    $probes = $page.Probes
    $probes.Add([pscustomobject] @{ Timestamp = Get-Date; PingMs = $Duration })
    while ($probes.Count -gt 60 -or ($probes[-1].Timestamp - $probes[0].Timestamp).TotalSeconds -gt 180) {
        $probes.RemoveAt(0)
    }
    $received = @($probes | Where-Object { $null -ne $_.PingMs })
    $summary = if ($received.Count) {
        $average = ($received | Measure-Object -Property PingMs -Average).Average
        'Average {0:0.#} ms' -f $average
    }
    else { 'Some hosts block ping' }
    $latest = if ($null -ne $Duration) { "$Duration ms" } else { $Status }
    $text = "$($page.Address)   /   $latest   /   $summary   /   $($received.Count) of $($probes.Count) replies"
    Set-DiagnosticText $text
    Show-PingHistory
}

function Update-ConnectionTest {
    $page = $state.Connectivity
    if ($page.Mode -eq 'Idle') { return }
    if ($state.View -ne 'Connectivity' -or $state.Paused) {
        Stop-ConnectionTest 'Test stopped. Start a new test to resume.'
        return
    }
    $now = $state.Clock.ElapsedMilliseconds
    try {
        if ($page.Lookup) {
            if (!$page.Lookup.IsCompleted) {
                if ($now -gt $page.LookupDeadline) { Stop-ConnectionTest 'Name lookup timed out.' }
                return
            }
            $addresses = @($page.Lookup.GetAwaiter().GetResult())
            $page.Lookup = $null
            if (!$addresses.Count) { throw 'No addresses were returned.' }
            if ($page.Mode -eq 'DNS') {
                Add-ConnectionEvent 'DNS lookup returned addresses; see diagnostic results.'
                Stop-ConnectionTest ('DNS addresses   /   ' + ($addresses -join ', '))
                $page.EmptyLatency.Text = 'DNS lookup complete'
                return
            }

            ## Resolve only once per test. If a hostname has many addresses,
            ## use one eligible address and keep it fixed for this graph.
            $page.Address = $addresses | Where-Object { Test-PingAddress $_ } | Select-Object -First 1
            if (!$page.Address) { throw 'No unicast address was available.' }
        }
        if ($page.Reply) {
            if (!$page.Reply.IsCompleted) { return }
            $reply = $page.Reply.GetAwaiter().GetResult()
            $page.Reply = $null
            $duration = if ($reply.Status -eq 'Success') { $reply.RoundtripTime }
            Add-PingObservation $reply.Status $duration
        }
        if ($page.Mode -eq 'Ping' -and $now -ge $page.NextPing) {
            if (!$page.Pinger) { $page.Pinger = [Net.NetworkInformation.Ping]::new() }
            $page.Reply = $page.Pinger.SendPingAsync([Net.IPAddress] $page.Address, 1500)
            $page.NextPing = $now + 3000
        }
    }
    catch { Stop-ConnectionTest 'The connection test failed. Check the destination and try again.' }
}

function Show-Connectivity {
    $page = $state.Connectivity
    $page.Started = $true
    $page.Redraw = $true
    Update-Connectivity
}

function Update-Connectivity {
    $page = $state.Connectivity
    if (!$page -or !$page.Started) { return }
    Update-ConnectionTest
    if (!$state.Paused -and $state.Clock.ElapsedMilliseconds - $page.LastStatus -ge 5000) {
        Add-ConnectivityStatus
    }
    if ($state.View -ne 'Connectivity') { return }

    $page.Monitor.IsEnabled = $page.Resolve.IsEnabled = !$state.Paused -and !$page.TraceBusy -and !$page.NeighborBusy
    $page.Trace.IsEnabled = !$state.Paused -and !$page.TraceBusy -and !$page.NeighborBusy -and $page.Mode -eq 'Idle'
    $page.Neighbors.IsEnabled = !$state.Paused -and !$page.TraceBusy -and !$page.NeighborBusy -and $page.Mode -eq 'Idle'
    $page.SavedTargets.IsEnabled = $page.SaveTarget.IsEnabled = $page.RemoveTarget.IsEnabled =
        !$state.Paused -and !$page.TraceBusy -and !$page.NeighborBusy -and $page.Mode -eq 'Idle'
    if ($page.Mode -ne 'Idle') { $page.Resolve.IsEnabled = $false }
    $timestamp = if ($state.History.Count) { $state.History[-1].Timestamp }
    if ($page.Redraw -or $page.LastReading -ne $timestamp) { Show-AdapterHistory }
    if ($page.Redraw) { Show-PingHistory }
    $page.Redraw = $false
}

function Stop-Connectivity {
    if (!$state.Connectivity) { return }
    Stop-ConnectionTest
    if ($state.Connectivity.Manager -and [Runtime.InteropServices.Marshal]::IsComObject($state.Connectivity.Manager)) {
        [void] [Runtime.InteropServices.Marshal]::ReleaseComObject($state.Connectivity.Manager)
        $state.Connectivity.Manager = $null
    }
}
