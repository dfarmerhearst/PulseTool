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
        @('System drive','SystemDrivePercent', (100 - $Settings.DiskFree), '% used','Maintenance','Inspect space use before choosing files to recycle.'),
        @('GPU temperature','GpuTemp', $Settings.GpuLimit, ' C','Sensors','Inspect temperature, fan and load together.')
    )
    foreach ($check in $checks) {
        $property = $check[1]
        $value = $Reading.$property
        $status = if ($null -eq $value) { 'Unavailable' } elseif ($value -ge $check[2]) { 'Review' } else { 'OK' }
        $finding = if ($null -eq $value) { 'No reading yet' } else { "$value$($check[3])  /  threshold $($check[2])$($check[3])" }
        New-Check $check[0] $status $finding $check[5] $check[4]
    }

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

    $reboot = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
              (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
    if ($reboot) {
        New-Check 'Windows servicing' 'Review' 'A restart marker is present' 'Check Windows Update and schedule a restart when ready.' 'Updates'
    }
    else {
        New-Check 'Windows servicing' 'OK' 'No servicing restart marker found' 'Check Windows Update for pending updates.' 'Updates'
    }
}

function Get-AdminRows {
    param ($View, $Reading, $Settings)

    switch ($View) {
        'Health' {
            Get-HealthRows $Reading $Settings | Sort-Object @{ Expression = { @('Review','Unavailable','OK').IndexOf($_.Status) } }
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
    $serviceState = $null
    $failures = @()
    $crashStatus = 'Available'
    try { $devices = @(Get-UsbInventory) } catch { $devices = $null }
    if ($ServiceName) {
        try {
            $service = [System.ServiceProcess.ServiceController]::new($ServiceName)
            $serviceState = [string] $service.Status
        }
        catch { $serviceState = 'Unavailable' }
        finally { if ($service) { $service.Dispose() } }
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
        ServiceState = $serviceState
        Devices = $devices
        Crashes = $failures
        CrashStatus = $crashStatus
        FailedCount = $failedCount
        DisabledProfiles = $disabledProfiles
    }
}
