## Local administration snapshots. All changes to accounts, optional features
## and print jobs happen in Windows' own dialogs, with Windows permissions.

function Get-UsbInventory {
    $devices = Get-CimInstance Win32_PnPEntity -Filter "Present = TRUE AND DeviceID LIKE 'USB%'" -OperationTimeoutSec 6 -ErrorAction Stop
    foreach ($device in $devices) {
        [pscustomobject] @{
            Device = [string] $device.Name
            Class = [string] $device.PNPClass
            Manufacturer = [string] $device.Manufacturer
            Status = [string] $device.Status
            ## Keep the unique hardware instance ID out of reports.
            _Key = $device.DeviceID
        }
    }
}

function Get-DriverChanges {
    ## Windows records device configuration events in its PnP log. Look
    ## for named fields in the XML, since message text is language specific.
    $filter = @{ LogName = 'Microsoft-Windows-Kernel-PnP/Configuration'; Id = 400 }
    try { $events = Get-WinEvent -FilterHashtable $filter -MaxEvents 250 -ErrorAction Stop }
    catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') { return }
        throw 'Driver event history is unavailable. Check Event Viewer or use Devices for current versions.'
    }
    foreach ($event in $events) {
        $data = @{}
        $entry = [xml] $event.ToXml()
        foreach ($item in $entry.Event.EventData.Data) { $data[$item.Name] = $item.InnerText }
        [pscustomobject] @{
            Time = $event.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')
            Driver = $data.DriverName
            Version = $data.DriverVersion
            Provider = $data.DriverProvider
            Device = $data.DeviceDescription
            'Driver date' = $data.DriverDate
        }
    }
}

## These checks observe the local machine. They do not contact a test host,
## start services or change Windows settings. Each result is independently
## unavailable when Windows cannot supply it.
function Get-ReadinessConnectivity {
    $manager = $null
    try {
        $managerType = [type]::GetTypeFromCLSID([guid] 'DCB00C01-570F-4A9B-8D69-199FDBA5723B')
        $manager = [Activator]::CreateInstance($managerType)
        if ($manager.IsConnectedToInternet) { return 'Internet' }
        if ($manager.IsConnected) { return 'Local' }
        return 'Offline'
    }
    catch { return 'Unavailable' }
    finally {
        if ($manager -and [Runtime.InteropServices.Marshal]::IsComObject($manager)) {
            [void] [Runtime.InteropServices.Marshal]::ReleaseComObject($manager)
        }
    }
}

function Get-ReadinessService {
    param ([string] $Name)

    $service = $null
    try {
        $service = [System.ServiceProcess.ServiceController]::new($Name)
        $service.Refresh()
        return [string] $service.Status
    }
    catch { return 'Unavailable' }
    finally { if ($service) { $service.Dispose() } }
}

function Get-ReadinessRestart {
    $parents = @(
        @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing'; Marker = 'RebootPending' },
        @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update'; Marker = 'RebootRequired' }
    )
    $unknown = $false
    foreach ($entry in $parents) {
        $parent = $null
        $marker = $null
        try {
            $parent = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($entry.Path, $false)
            if (!$parent) { $unknown = $true; continue }
            $marker = $parent.OpenSubKey($entry.Marker, $false)
            if ($marker) { return 'Pending' }
        }
        catch { $unknown = $true }
        finally {
            if ($marker) { $marker.Dispose() }
            if ($parent) { $parent.Dispose() }
        }
    }
    if ($unknown) { return 'Unavailable' }
    return 'None found'
}

function Get-HealthRows {
    param ($Reading, $Settings)

    ## Each check shows what was observed and where to investigate it.
    ## The hidden page key is a navigation target, never a command.
    function New-Check {
        param ($Name, $Status, $Finding, $Advice, $Page)
        [pscustomobject] @{
            Check = $Name
            Status = $Status
            Finding = $Finding
            'Next step' = $Advice
            _Page = $Page
        }
    }

    $checks = @(
        @('Processor','CpuPercent', $Settings.CpuLimit, '%','Processes','Sort processes and review busy applications.'),
        @('Physical memory','MemoryPercent', $Settings.MemoryLimit, '%','Processes','Review the largest working sets.'),
        @('GPU temperature','GpuTemp', $Settings.GpuLimit, ' C','Sensors','Inspect temperature, fan and load together.')
    )
    foreach ($check in $checks) {
        $property = $check[1]
        $value = $Reading.$property
        $status = if ($null -eq $value) { 'Unavailable' } elseif ($value -ge $check[2]) { 'Review' } else { 'OK' }
        $finding = if ($null -eq $value) { 'No reading yet' } else { "$value$($check[3])  /  threshold $($check[2])$($check[3])" }
        New-Check $check[0] $status $finding $check[5] $check[4]
    }

    ## Only use a watched-drive sample that matches the current setting. A
    ## pending worker may still return a reading for the previous selection.
    $driveName = if ($Settings.WatchDrive) { $Settings.WatchDrive } else { $env:SystemDrive }
    $diskUnit = if ($Settings.DiskUnit -eq 'GB') { 'GB' } else { 'Percent' }
    $free = $null
    if ($Reading.WatchDrive -and $Reading.WatchDrive -eq $driveName) {
        $free = if ($diskUnit -eq 'GB') { $Reading.WatchDriveFreeGB } else { $Reading.WatchDriveFreePercent }
    }
    elseif (!$Settings.WatchDrive -and !$Reading.WatchDrive) {
        ## Older samples can lack watched-drive fields. They describe only
        ## the system drive and must not be reused for a selected drive.
        if ($diskUnit -eq 'GB' -and $null -ne $Reading.SystemDriveTotalGB -and $null -ne $Reading.SystemDriveUsedGB) {
            $free = [math]::Round($Reading.SystemDriveTotalGB - $Reading.SystemDriveUsedGB, 2)
        }
        elseif ($diskUnit -eq 'Percent' -and $null -ne $Reading.SystemDrivePercent) {
            $free = [math]::Round(100 - $Reading.SystemDrivePercent, 1)
        }
    }
    $diskStatus = if ($null -eq $free) { 'Unavailable' } elseif ($free -le $Settings.DiskFree) { 'Review' } else { 'OK' }
    $diskLabel = if ($Settings.WatchDrive) { 'Watched drive' } else { 'System drive' }
    $unitLabel = if ($diskUnit -eq 'GB') { 'GB' } else { '%' }
    $diskFinding = if ($null -eq $free) { "$driveName free space unavailable" }
                   else { "$driveName  /  $free$unitLabel free  /  threshold $($Settings.DiskFree)$unitLabel" }
    New-Check $diskLabel $diskStatus $diskFinding 'Inspect space use before choosing files to recycle.' 'Maintenance'

    foreach ($row in (Get-InventorySecurity)) {
        $result = switch ($row.Status) {
            'Disabled' { 'Review' }
            'Enabled' { 'OK' }
            default { 'Unavailable' }
        }
        New-Check "$($row.Area) / $($row.Check)" $result "$($row.Status)  $($row.Details)" 'Check the active provider and your own policies in Windows Security.' 'Security'
    }
    try {
        foreach ($disk in (Get-PhysicalDisk -ErrorAction Stop)) {
            $status = if ($disk.HealthStatus -eq 'Healthy') { 'OK' } else { 'Review' }
            New-Check 'Disk health' $status "$($disk.FriendlyName)  /  $($disk.HealthStatus)" 'Inspect device health and backup status.' 'DriveHealth'
        }
    }
    catch { New-Check 'Disk health' 'Unavailable' 'No physical disk data' 'Inspect local drives in Storage.' 'Storage' }

    ## Uptime is informational: a long-running machine is not itself a fault.
    if ($null -ne $Reading.UptimeSeconds -and $Reading.UptimeSeconds -ge 0) {
        $uptime = [TimeSpan]::FromSeconds([double] $Reading.UptimeSeconds)
        $duration = '{0}d {1}h {2}m' -f [math]::Floor($uptime.TotalDays), $uptime.Hours, $uptime.Minutes
        New-Check 'Uptime' 'Info' $duration 'A restart can interrupt active work; save work and coordinate before restarting.' 'Updates'
    }
    else { New-Check 'Uptime' 'Unavailable' 'No uptime reading' 'Refresh or check Task Manager.' 'Updates' }

    switch (Get-ReadinessRestart) {
        'Pending' { New-Check 'Windows servicing' 'Review' 'A restart marker is present' 'Save your work, check Windows Update and coordinate a restart when ready.' 'Updates' }
        'None found' { New-Check 'Windows servicing' 'OK' 'No servicing restart marker found' 'Other software can still require a restart.' 'Updates' }
        default { New-Check 'Windows servicing' 'Unavailable' 'Restart markers could not all be read' 'Check Windows Update for restart status.' 'Updates' }
    }

    switch (Get-ReadinessConnectivity) {
        'Internet' { New-Check 'Network readiness' 'OK' 'Windows reports internet access' 'Use Connectivity to check a specific destination.' 'Connectivity' }
        'Local' { New-Check 'Network readiness' 'Review' 'Windows reports local access only' 'Use Connectivity to check a specific destination.' 'Connectivity' }
        'Offline' { New-Check 'Network readiness' 'Review' 'Windows reports no network connection' 'Check the adapter and network connection.' 'Connectivity' }
        default { New-Check 'Network readiness' 'Unavailable' 'Windows network status unavailable' 'Check Network settings.' 'Network' }
    }

    if ($Settings.Service) {
        foreach ($serviceName in @($Settings.Service -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
            $serviceStatus = Get-ReadinessService $serviceName
            $status = if ($serviceStatus -eq 'Running') { 'OK' } elseif ($serviceStatus -eq 'Unavailable') { 'Unavailable' } else { 'Review' }
            New-Check 'Watched service' $status "$serviceName  /  $serviceStatus" 'Review the service status in Services. Watched names are set in Settings.' 'Services'
        }
    }
    else {
        New-Check 'Watched service' 'Unavailable' 'No service configured' 'Enter an optional service name in Settings.' 'Settings'
    }
}

function Get-AdminRows {
    param (
        [Parameter(Mandatory)]
        [ValidateSet('Health', 'USB', 'Drivers', 'Users', 'Groups', 'Features', 'Jobs', 'DriveHealth')]
        [string] $View,
        $Reading,
        $Settings
    )

    switch ($View) {
        'Health' {
            Get-HealthRows $Reading $Settings | Sort-Object @{ Expression = { @('Review','Unavailable','OK','Info').IndexOf($_.Status) } }
        }
        'USB' { Get-UsbInventory | Sort-Object Device }
        'Drivers' { Get-DriverChanges }
        'Users' {
            foreach ($user in (Get-CimInstance Win32_UserAccount -Filter 'LocalAccount=True')) {
                [pscustomobject] @{
                    Account = $user.Name
                    Status = if ($user.Disabled) { 'Disabled' } elseif ($user.Lockout) { 'Locked' } else { 'Enabled' }
                    'Full name' = [string] $user.FullName
                    'Password required' = $user.PasswordRequired
                    Description = $user.Description
                }
            }
        }
        'Groups' {
            $groups = Get-CimInstance Win32_Group -Filter 'LocalAccount=True'
            foreach ($group in $groups) {
                try {
                    $list = @(Get-LocalGroupMember -SID $group.SID -ErrorAction Stop)
                    $members = if ($list.Count) { $list.Name -join ', ' } else { 'No members' }
                }
                catch { $members = 'Membership unavailable with this account or shell' }
                [pscustomobject] @{ Group = $group.Name; Members = $members; Description = $group.Description }
            }
        }
        'Features' {
            foreach ($feature in (Get-CimInstance Win32_OptionalFeature | Sort-Object Name)) {
                $status = switch ($feature.InstallState) {
                    1 { 'Enabled' }
                    2 { 'Disabled' }
                    3 { 'Absent' }
                    default { 'Unknown' }
                }
                [pscustomobject] @{ Feature = $feature.Name; Status = $status; Description = $feature.Caption }
            }
        }
        'Jobs' {
            foreach ($job in (Get-CimInstance Win32_PrintJob)) {
                ## No document names or content are needed to find stalled jobs.
                [pscustomobject] @{
                    Printer = $job.Name -replace ',\s*\d+$',''
                    Job = $job.JobId
                    Status = if ($job.JobStatus) { $job.JobStatus } else { $job.Status }
                    Pages = $job.TotalPages
                    Printed = $job.PagesPrinted
                    Submitted = $job.TimeSubmitted
                }
            }
        }
        'DriveHealth' {
            foreach ($disk in (Get-PhysicalDisk -ErrorAction Stop)) {
                $details = $null
                try { $details = Get-StorageReliabilityCounter -PhysicalDisk $disk -ErrorAction Stop }
                catch { Write-Verbose 'This driver does not expose reliability data.' }
                [pscustomobject] @{
                    Drive = $disk.FriendlyName
                    Status = [string] $disk.HealthStatus
                    'Temp (C)' = if ($details.Temperature -gt 0) { $details.Temperature } else { $null }
                    'Wear %' = $details.Wear
                    Hours = $details.PowerOnHours
                    'Read errors' = $details.ReadErrorsUncorrected
                    'Write errors' = $details.WriteErrorsUncorrected
                    Details = if ($details) { 'Driver reliability counters. Errors shown are uncorrected.' } else { 'Additional counters unavailable. Check vendor support and permissions.' }
                }
            }
        }
    }
}

function Get-WatchSnapshot {
    param ([string] $ServiceName, [bool] $SecurityWatch)

    ## Recheck only local status. A failure to query a source is different
    ## from a complete list containing zero devices, services or crashes.
    $devices = $null
    $serviceStates = @()
    $failures = @()
    $crashStatus = 'Available'
    try { $devices = @(Get-UsbInventory) } catch { $devices = $null }
    foreach ($name in @($ServiceName -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
        $serviceStates += [pscustomobject] @{ Name = $name; Status = Get-ReadinessService $name }
    }
    try {
        $filter = @{ LogName = 'Application'; Id = 1000; ProviderName = 'Application Error'; StartTime = (Get-Date).AddMinutes(-10) }
        $events = Get-WinEvent -FilterHashtable $filter -MaxEvents 200 -ErrorAction Stop
        $failures = @($events | ForEach-Object {
            if ($_.Properties.Count) { [string] $_.Properties[0].Value }
        } | Group-Object | Select-Object Name, Count)
    }
    catch {
        if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { $crashStatus = 'Unavailable' }
    }
    ## Only count local log entries. Never store names, addresses or any
    ## credential data in this watch. An unreadable log means unknown.
    $failedCount = $disabledProfiles = $null
    if ($SecurityWatch) {
        try {
            $audits = @{ LogName = 'Security'; Id = 4625; StartTime = (Get-Date).AddMinutes(-10) }
            $failedCount = @(Get-WinEvent -FilterHashtable $audits -MaxEvents 100 -ErrorAction Stop).Count
        }
        catch {
            if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') { $failedCount = 0 }
        }
        $policy = $null
        try {
            $policy = New-Object -ComObject HNetCfg.FwPolicy2 -ErrorAction Stop
            $profiles = @{ Domain = 1; Private = 2; Public = 4 }
            $disabledProfiles = @(foreach ($name in $profiles.Keys) {
                $profileID = $profiles[$name]
                if (($policy.CurrentProfileTypes -band $profileID) -and !$policy.FirewallEnabled($profileID)) { $name }
            })
        }
        catch { $disabledProfiles = $null }
        finally { if ($policy) { [void] [Runtime.InteropServices.Marshal]::ReleaseComObject($policy) } }
    }
    [pscustomobject] @{
        Service = $ServiceName
        Services = $serviceStates
        Connectivity = Get-ReadinessConnectivity
        Devices = $devices
        Crashes = $failures
        CrashStatus = $crashStatus
        FailedCount = $failedCount
        DisabledProfiles = $disabledProfiles
    }
}
