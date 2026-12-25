## Live measurements for this computer, with no network calls or system changes.
##
## Load this file once in the sampling runspace. Each call to Get-SystemSample
## compares the new counters with the previous ones. Get-TopProcesses reads
## the results of that same comparison without asking Windows a second time.

$script:SensorState = @{
    Machine      = $null
    Previous     = $null
    TopProcesses = @()
    PowerCheck   = [datetime]::MinValue
    Battery      = $null
    Probes       = @{}
    NextProbe    = [datetime]::MinValue
    NextThermal  = [datetime]::MinValue
}

function Read-LocalSensor {
    param([string] $Query)

    ## CIM is Windows' management interface. A missing driver, a restricted
    ## account or a disabled counter can hide one sensor. Leave its value blank
    ## so the other panels keep working. Zero would mean a real idle reading.
    try {
        Get-CimInstance -Query $Query -OperationTimeoutSec 3 -ErrorAction Stop
    }
    catch {
        return
    }
}

function Get-SensorMachine {
    ## Hardware names rarely change. Cache them instead of querying every tick.
    $os = Read-LocalSensor 'SELECT Caption, LastBootUpTime FROM Win32_OperatingSystem'
    $cpu = Read-LocalSensor 'SELECT Name FROM Win32_Processor'
    $gpu = Read-LocalSensor 'SELECT Name FROM Win32_VideoController'
    $pc = Read-LocalSensor 'SELECT Manufacturer, Model FROM Win32_ComputerSystem'

    ## The registry also holds useful labels when Windows blocks CIM access.
    if (-not $cpu) {
        $cpuKey = 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0'
        $cpuLabel = Get-ItemPropertyValue $cpuKey -Name ProcessorNameString -ErrorAction SilentlyContinue
    }
    else {
        $cpuLabel = @($cpu.Name | Select-Object -Unique) -join ', '
    }

    if (-not $pc) {
        $bios = Get-ItemProperty 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' -ErrorAction SilentlyContinue
        $pc = @{ Manufacturer = $null; Model = $null }
        if ($bios) {
            $pc.Manufacturer = $bios.SystemManufacturer
            $pc.Model = $bios.SystemProductName
        }
    }

    if ($gpu) {
        $gpuLabel = @($gpu.Name | Select-Object -Unique) -join ', '
    }
    else {
        $displayClass = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
        $displays = Get-ChildItem $displayClass -ErrorAction SilentlyContinue |
            Where-Object { $_.PSChildName -match '^\d{4}$' } |
            ForEach-Object { $_.GetValue('DriverDesc') } |
            Select-Object -Unique
        $gpuLabel = $displays -join ', '
    }

    if ($os) {
        $osLabel = $os.Caption
    }
    else {
        $windows = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
        $osLabel = if ($windows) { "Windows (build $($windows.CurrentBuildNumber))" } else { 'Windows' }
    }

    ## ComputerInfo wraps the Windows physical memory API in both PowerShell
    ## editions. It is quicker than querying the operating system on each tick.
    try {
        Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction Stop
        $memory = [Microsoft.VisualBasic.Devices.ComputerInfo]::new()
    }
    catch {
        $memory = $null
    }

    return @{
        CpuName      = if ($cpuLabel) { $cpuLabel.Trim() } else { $null }
        GpuName      = if ($gpuLabel) { $gpuLabel } else { $null }
        OsName       = $osLabel
        Manufacturer = $pc.Manufacturer
        Model        = $pc.Model
        BootTime     = if ($os) { $os.LastBootUpTime } else { $null }
        Memory       = $memory
    }
}

function Get-SensorCounters {
    ## Raw counters are running totals. Read them quickly and calculate rates
    ## ourselves, instead of making each sensor wait for a separate interval.
    $cpu = $null
    $cores = [ordered] @{}
    $processors = Read-LocalSensor 'SELECT Name, PercentProcessorTime, ProcessorFrequency, Timestamp_Sys100NS FROM Win32_PerfRawData_Counters_ProcessorInformation'
    foreach ($processor in ($processors | Sort-Object @{ Expression = {
        if ($_.Name -match '^(\d+),(\d+)$') { 1000 * [int] $Matches[1] + [int] $Matches[2] }
        else { -1 }
    } })) {
        if ($processor.Name -eq '_Total') { $cpu = $processor }
        elseif ($processor.Name -match '^\d+,\d+$') { $cores[$processor.Name] = $processor }
    }
    $disk = Read-LocalSensor "SELECT DiskReadBytesPerSec, DiskWriteBytesPerSec, Timestamp_Sys100NS FROM Win32_PerfRawData_PerfDisk_PhysicalDisk WHERE Name = '_Total'"
    $gpu = Read-LocalSensor 'SELECT Name, RunningTime, Timestamp_Sys100NS FROM Win32_PerfRawData_GPUPerformanceCounters_GPUEngine'

    $engines = @{}
    foreach ($entry in $gpu) {
        $engines[$entry.Name] = $entry.RunningTime
    }

    ## Compare the same interface on each pass. Connecting a new adapter should
    ## never put all the traffic from its lifetime onto one point in the chart.
    $adapters = @{}
    $adapterNames = @{}
    try {
        $interfaces = [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()
        foreach ($adapter in $interfaces) {
            if ($adapter.OperationalStatus -ne 'Up' -or $adapter.NetworkInterfaceType -in 'Loopback', 'Tunnel') {
                continue
            }

            try {
                $adapters[$adapter.Id] = $adapter.GetIPStatistics()
                $adapterNames[$adapter.Id] = $adapter.Name
            }
            catch {
                ## The adapter may have disconnected since enumeration.
                continue
            }
        }
    }
    catch {
        $adapters = @{}
    }

    ## A process ID can be recycled. Its start time distinguishes a newly
    ## launched program from the one that previously occupied that ID.
    $processes = @{}
    $running = [System.Diagnostics.Process]::GetProcesses()
    foreach ($process in $running) {
        try {
            if ($process.Id -eq 0) { continue }  ## Skip the system idle process.
            $elapsed = $process.TotalProcessorTime
            $started = $process.StartTime
            if ($null -eq $elapsed -or $null -eq $started) { continue }
            $key = "$($process.Id):$($started.Ticks)"
            $processes[$key] = @{
                Id         = $process.Id
                Name       = $process.ProcessName
                CpuSeconds = $elapsed.TotalSeconds
                MemoryMB   = [math]::Round($process.WorkingSet64 / 1MB, 1)
            }
        }
        catch {
            ## A process can exit during a read, or be protected by Windows.
            continue
        }
        finally {
            $process.Dispose()
        }
    }

    return @{
        Cpu          = $cpu
        Cores        = $cores
        AdapterNames = $adapterNames
        Disk         = $disk
        GpuTimestamp = if ($gpu) { $gpu[0].Timestamp_Sys100NS } else { $null }
        Engines      = $engines
        Adapters     = $adapters
        Processes    = $processes
        ProcessCount = $running.Count
        Seconds      = [System.Diagnostics.Stopwatch]::GetTimestamp() / [System.Diagnostics.Stopwatch]::Frequency
    }
}

function Get-BusiestGpuPercent {
    param($Before, $After)

    ## Each GPU engine (3D, copy, video, etc.) works independently. Sum the
    ## processes sharing each engine, then display the busiest engine. Adding
    ## different engines together could otherwise produce more than 100%.
    if (-not $Before.GpuTimestamp -or $After.GpuTimestamp -le $Before.GpuTimestamp) { return }

    $duration = $After.GpuTimestamp - $Before.GpuTimestamp
    $usage = @{}
    foreach ($name in $After.Engines.Keys) {
        if (-not $Before.Engines.ContainsKey($name)) { continue }
        $change = $After.Engines[$name] - $Before.Engines[$name]
        if ($change -lt 0) { continue }
        $engine = $name -replace '^pid_\d+_', ''
        $usage[$engine] += $change
    }

    if ($usage.Count -gt 0) {
        $peak = ($usage.Values | Measure-Object -Maximum).Maximum
        return [math]::Min(100.0, [math]::Round(100 * $peak / $duration, 1))
    }
}

function Get-TopProcesses {
    ## The runspace keeps these six rows in memory until the next sample.
    $script:SensorState.TopProcesses
}

function Get-DeviceProbes {
    param ($Now, [bool] $ExtraSensors)

    ## Some device drivers are more expensive to query than the built-in
    ## counters. Reuse their last readings for a few seconds between polls.
    $cache = $script:SensorState
    if ($Now -ge $cache.NextProbe -or $cache.ExtraSensors -ne $ExtraSensors) {
        $cache.NextProbe = $Now.AddSeconds(4)
        $cache.ExtraSensors = $ExtraSensors
        $cache.Probes = @{}
        $utility = Join-Path ([Environment]::SystemDirectory) 'nvidia-smi.exe'
        if ($ExtraSensors -and (Test-Path -LiteralPath $utility -PathType Leaf)) {
            try {
                $query = '--query-gpu=temperature.gpu,memory.used,memory.total,power.draw,fan.speed,clocks.current.graphics'
                $output = @(& $utility $query '--format=csv,noheader,nounits' 2>$null)
                if ($LASTEXITCODE -eq 0 -and $output.Count) {
                    ## Match the first card throughout the session. Unsupported
                    ## fields are left blank, including fanless adapter speeds.
                    $names = 'GpuTemp','VramUsedMB','VramTotalMB','GpuWatts','FanPercent','GpuClockMHz'
                    $values = $output[0].Split(',')
                    for ($i = 0; $i -lt $names.Count; $i++) {
                        if ($values[$i] -match '^\s*(\d+(\.\d+)?)\s*$') {
                            $cache.Probes[$names[$i]] = [double] $Matches[1]
                        }
                    }
                }
            }
            catch { Write-Verbose 'The NVIDIA provider is unavailable.' }
        }
    }
    if ($Now -ge $cache.NextThermal -or $cache.ThermalEnabled -ne $ExtraSensors) {
        $cache.ThermalEnabled = $ExtraSensors
        $cache.NextThermal = $Now.AddSeconds(20)
        $cache.CpuTemp = $cache.CpuWatts = $cache.ZoneTemp = $null
        try {
            $utility = Join-Path ([Environment]::SystemDirectory) 'powercfg.exe'
            $active = & $utility /GETACTIVESCHEME 2>$null
            if ($active -match '\((.+)\)\s*$') { $cache.ActivePlan = $Matches[1] }
        }
        catch { $cache.ActivePlan = $null }
        if ($ExtraSensors) {
            try {
                $zones = Get-CimInstance -Namespace root\wmi -ClassName MSAcpi_ThermalZoneTemperature -OperationTimeoutSec 2 -ErrorAction Stop
                foreach ($zone in $zones) {
                    $temp = [math]::Round($zone.CurrentTemperature / 10 - 273.15, 1)
                    if ($temp -ge 0 -and $temp -lt 200 -and $temp -gt $cache.ZoneTemp) { $cache.ZoneTemp = $temp }
                }
            }
            catch { Write-Verbose 'ACPI temperatures are unavailable.' }
            ## Use an already running LibreHardwareMonitor provider if present.
            ## A firmware zone is never substituted for a CPU package sensor.
            try {
                $sensors = Get-CimInstance -Namespace root\LibreHardwareMonitor -ClassName Sensor -OperationTimeoutSec 2 -ErrorAction Stop
                foreach ($sensor in $sensors) {
                    if ($null -eq $sensor.Value -or $sensor.Name -ne 'CPU Package') { continue }
                    if ($sensor.SensorType -eq 'Temperature') { $cache.CpuTemp = [double] $sensor.Value }
                    if ($sensor.SensorType -eq 'Power') { $cache.CpuWatts = [double] $sensor.Value }
                }
            }
            catch { Write-Verbose 'No optional CPU sensor provider.' }
        }
    }
}

function Get-SystemSample {
    param ([bool] $ExtraSensors = $true, [string] $WatchDrive = '')
    $state = $script:SensorState
    if (-not $state.Previous) {
        ## The first reading supplies a baseline. Gather names while the
        ## counters advance, then wait only for the rest of a quarter second.
        $state.Previous = Get-SensorCounters
        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        $state.Machine = Get-SensorMachine
        $remaining = 250 - $timer.ElapsedMilliseconds
        if ($remaining -gt 0) {
            Start-Sleep -Milliseconds $remaining
        }
    }

    $machine = $state.Machine
    $before = $state.Previous
    $now = Get-SensorCounters
    $state.Previous = $now
    $seconds = $now.Seconds - $before.Seconds
    Get-DeviceProbes (Get-Date) $ExtraSensors
    $probes = $state.Probes
    ## Calculate before building the row. Windows PowerShell 5.1 can
    ## misread an inline if without an else inside a hashtable.
    $vramPercent = $null
    if ($probes.VramTotalMB -gt 0 -and $null -ne $probes.VramUsedMB) {
        $vramPercent = [math]::Round($probes.VramUsedMB * 100 / $probes.VramTotalMB, 1)
    }

    ## Set up the complete result first. Missing sensors stay null.
    $sample = [pscustomobject] @{
        Timestamp          = Get-Date
        ComputerName       = $env:COMPUTERNAME
        Manufacturer       = $machine.Manufacturer
        Model              = $machine.Model
        OsName             = $machine.OsName
        CpuName            = $machine.CpuName
        GpuName            = $machine.GpuName
        SystemDrive        = $env:SystemDrive
        ProcessCount       = $now.ProcessCount
        CpuPercent         = $null
        CpuGHz             = $null
        GpuPercent         = Get-BusiestGpuPercent $before $now
        MemoryUsedGB       = $null
        MemoryTotalGB      = $null
        MemoryPercent      = $null
        SystemDriveUsedGB  = $null
        SystemDriveTotalGB = $null
        SystemDrivePercent = $null
        WatchDrive         = if ($WatchDrive) { $WatchDrive } else { $env:SystemDrive }
        WatchDriveFreeGB   = $null
        WatchDriveFreePercent = $null
        DiskReadMBps       = $null
        DiskWriteMBps      = $null
        DownloadMbps       = $null
        UploadMbps         = $null
        UptimeSeconds      = $null
        BatteryPercent     = $null
        Cores              = @()
        AdapterRates       = @()
        GpuTemp            = $probes.GpuTemp
        GpuWatts           = $probes.GpuWatts
        FanPercent         = $probes.FanPercent
        GpuClockMHz        = $probes.GpuClockMHz
        VramTotalMB        = $probes.VramTotalMB
        VramUsedMB         = $probes.VramUsedMB
        VramPercent        = $vramPercent
        CpuTemp            = $state.CpuTemp
        CpuWatts           = $state.CpuWatts
        ZoneTemp           = $state.ZoneTemp
        ActivePlan         = $state.ActivePlan
    }

    if ([Environment].GetProperty('TickCount64')) {
        $sample.UptimeSeconds = [math]::Floor([Environment]::TickCount64 / 1000)
    }
    elseif ($machine.BootTime) {
        ## UTC avoids an hour of drift across a daylight saving transition.
        $uptime = $sample.Timestamp.ToUniversalTime() - $machine.BootTime.ToUniversalTime()
        $sample.UptimeSeconds = [math]::Floor($uptime.TotalSeconds)
    }

    if ($sample.Timestamp -ge $state.PowerCheck) {
        $battery = Read-LocalSensor 'SELECT EstimatedChargeRemaining FROM Win32_Battery'
        $state.Battery = if ($battery) { $battery[0].EstimatedChargeRemaining }
        $state.PowerCheck = $sample.Timestamp.AddMinutes(1)
    }
    $sample.BatteryPercent = $state.Battery
    $sample.Cores = @(foreach ($name in $now.Cores.Keys) {
        $current = $now.Cores[$name]
        $old = $before.Cores[$name]
        if ($null -eq $old) { continue }
        $duration = $current.Timestamp_Sys100NS - $old.Timestamp_Sys100NS
        $idle = $current.PercentProcessorTime - $old.PercentProcessorTime
        if ($duration -gt 0 -and $idle -ge 0) {
            [pscustomobject] @{
                Name = $name
                CpuPercent = [math]::Max(0.0, [math]::Round(100 * (1 - $idle / $duration), 1))
            }
        }
    })

    ## Windows reports this raw processor counter as IDLE time, despite its
    ## name. Subtract the idle fraction from 1 to obtain the busy fraction.
    if ($now.Cpu -and $before.Cpu) {
        $interval = $now.Cpu.Timestamp_Sys100NS - $before.Cpu.Timestamp_Sys100NS
        $idle = $now.Cpu.PercentProcessorTime - $before.Cpu.PercentProcessorTime
        if ($interval -gt 0 -and $idle -ge 0) {
            $busy = 100 * (1 - $idle / $interval)
            $sample.CpuPercent = [math]::Max(0.0, [math]::Round($busy, 1))
        }
        if ($now.Cpu.ProcessorFrequency -gt 0) {
            $sample.CpuGHz = [math]::Round($now.Cpu.ProcessorFrequency / 1000, 2)
        }
    }

    ## Disk rates are decimal megabytes per second, across all physical disks.
    ## Sys100NS uses 100-nanosecond units, so one second is 10 million ticks.
    if ($now.Disk -and $before.Disk) {
        $interval = ($now.Disk.Timestamp_Sys100NS - $before.Disk.Timestamp_Sys100NS) / 10000000
        $read = $now.Disk.DiskReadBytesPerSec - $before.Disk.DiskReadBytesPerSec
        $written = $now.Disk.DiskWriteBytesPerSec - $before.Disk.DiskWriteBytesPerSec
        if ($interval -gt 0 -and $read -ge 0 -and $written -ge 0) {
            $sample.DiskReadMBps = [math]::Round($read / $interval / 1000000, 3)
            $sample.DiskWriteMBps = [math]::Round($written / $interval / 1000000, 3)
        }
    }

    ## Network speed uses decimal megabits per second. A byte is eight bits.
    $received = 0
    $sent = 0
    $matched = 0
    foreach ($id in $now.Adapters.Keys) {
        if (-not $before.Adapters.ContainsKey($id)) { continue }
        $down = $now.Adapters[$id].BytesReceived - $before.Adapters[$id].BytesReceived
        $up = $now.Adapters[$id].BytesSent - $before.Adapters[$id].BytesSent
        if ($down -lt 0 -or $up -lt 0) { continue }
        $received += $down
        $sent += $up
        if ($seconds -gt 0) {
            $sample.AdapterRates += [pscustomobject] @{
                Name = $now.AdapterNames[$id]
                DownloadMbps = [math]::Round($down * 8 / $seconds / 1000000, 3)
                UploadMbps = [math]::Round($up * 8 / $seconds / 1000000, 3)
                Timestamp = $sample.Timestamp
            }
        }
        $matched++
    }
    if ($matched -gt 0 -and $seconds -gt 0) {
        $sample.DownloadMbps = [math]::Round($received * 8 / $seconds / 1000000, 3)
        $sample.UploadMbps = [math]::Round($sent * 8 / $seconds / 1000000, 3)
    }

    ## PowerShell's 1GB is 1,073,741,824 bytes, matching how Windows reports
    ## capacity. Compute percentages before rounding for display.
    $total = $null
    $free = $null
    if ($machine.Memory) {
        $total = $machine.Memory.TotalPhysicalMemory
        $free = $machine.Memory.AvailablePhysicalMemory
    }
    if (-not $total -or $null -eq $free) {
        $memory = Read-LocalSensor 'SELECT TotalVisibleMemorySize, FreePhysicalMemory FROM Win32_OperatingSystem'
        if ($memory) {
            $total = $memory.TotalVisibleMemorySize * 1KB
            $free = $memory.FreePhysicalMemory * 1KB
        }
    }
    if ($total -gt 0 -and $null -ne $free) {
        $sample.MemoryTotalGB = [math]::Round($total / 1GB, 2)
        $sample.MemoryUsedGB = [math]::Round(($total - $free) / 1GB, 2)
        $sample.MemoryPercent = [math]::Round(100 * ($total - $free) / $total, 1)
    }

    try {
        $drive = [System.IO.DriveInfo]::new($sample.SystemDrive)
        $size = $drive.TotalSize
        $used = $size - $drive.TotalFreeSpace
        $sample.SystemDriveTotalGB = [math]::Round($size / 1GB, 2)
        $sample.SystemDriveUsedGB = [math]::Round($used / 1GB, 2)
        $sample.SystemDrivePercent = [math]::Round(100 * $used / $size, 1)
    }
    catch {
        ## Leave the system drive blank when its capacity is unavailable.
    }

    ## Only fixed local volumes are watched. Missing or inaccessible drives
    ## stay unavailable; do not turn an unknown value into a zero-space alert.
    try {
        if ($sample.WatchDrive -notmatch '^[A-Za-z]:$') { throw 'Invalid drive letter.' }
        $watched = [System.IO.DriveInfo]::new($sample.WatchDrive)
        if ($watched.DriveType -ne [IO.DriveType]::Fixed -or !$watched.IsReady) { throw 'Drive unavailable.' }
        $total = $watched.TotalSize
        if ($total -le 0) { throw 'Drive capacity unavailable.' }
        $sample.WatchDriveFreeGB = [math]::Round($watched.TotalFreeSpace / 1GB, 2)
        $sample.WatchDriveFreePercent = [math]::Round(100 * $watched.TotalFreeSpace / $total, 1)
    }
    catch { }

    ## CPU seconds can advance on several cores at once. Normalize to the
    ## whole computer so a single busy thread is only one share of the CPU.
    $available = $seconds * [Environment]::ProcessorCount
    $rows = foreach ($key in $now.Processes.Keys) {
        if (-not $before.Processes.ContainsKey($key) -or $available -le 0) { continue }
        $process = $now.Processes[$key]
        $difference = $process.CpuSeconds - $before.Processes[$key].CpuSeconds
        if ($difference -lt 0) { continue }
        [pscustomobject] @{
            Name       = $process.Name
            Id         = $process.Id
            MemoryMB   = $process.MemoryMB
            CpuPercent = [math]::Min(100.0, [math]::Round(100 * $difference / $available, 1))
        }
    }
    $state.TopProcesses = @($rows | Sort-Object CpuPercent, MemoryMB -Descending | Select-Object -First 6)
    return $sample
}
