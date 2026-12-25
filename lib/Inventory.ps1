## Inventory.ps1
## The dashboard calls Get-InventoryRows at the bottom of this file.
## Each function returns ordinary objects. Their property names become column
## headings. Keeping the data separate from WPF also makes it easy to inspect
## one view in a PowerShell window. From the app folder, try these two lines.
##
##   . .\lib\Inventory.ps1
##   Get-InventoryRows -View Storage | Format-Table

function Format-InventorySize {
    param ($Bytes)

    ## PowerShell's 1GB is 1,073,741,824 bytes. GiB is the matching unit.
    if ($null -eq $Bytes) { return '' }
    if ($Bytes -ge 1TB) { return '{0:N2} TiB' -f ($Bytes / 1TB) }
    if ($Bytes -ge 1GB) { return '{0:N1} GiB' -f ($Bytes / 1GB) }
    return '{0:N0} MiB' -f ($Bytes / 1MB)
}

function New-HardwareRow {
    param ($Category, $Component, $Details, $Status)

    [pscustomobject]@{
        Category  = $Category
        Component = "$Component".Trim()
        Details   = "$Details".Trim()
        Status    = if ($Status) { $Status } else { 'Unknown' }
    }
}

function Get-InventoryDrivers {
    ## On PCs where Windows blocks device queries, we can still show the local
    ## driver records. An installed driver alone cannot tell us device health.
    $classes = Get-ChildItem -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Class'
    foreach ($class in $classes) {
        $name = $class.GetValue('Class')
        if (-not $name) { continue }

        $entries = Get-ChildItem -LiteralPath $class.PSPath -ErrorAction SilentlyContinue
        foreach ($entry in $entries) {
            if ($entry.PSChildName -notmatch '^\d{4}$') { continue }
            $description = $entry.GetValue('DriverDesc')
            if (-not $description) { continue }

            [pscustomobject]@{
                Class        = $name
                Device       = $description
                Status       = 'Driver record'
                Manufacturer = $entry.GetValue('ProviderName')
                Driver       = $entry.GetValue('DriverVersion')
            }
        }
    }
}

function Get-GraphicsSensors {
    ## Some NVIDIA drivers install a small reporting utility with Windows.
    ## Query the fixed system path only when the user opens Hardware or
    ## presses F5. Other graphics cards still have the regular Windows rows.
    $utility = Join-Path ([Environment]::SystemDirectory) 'nvidia-smi.exe'
    if (!(Test-Path -LiteralPath $utility -PathType Leaf)) { return }

    try {
        $query = '--query-gpu=name,temperature.gpu,memory.used,memory.total,power.draw,fan.speed,driver_version'
        $lines = & $utility $query '--format=csv,noheader,nounits' 2>$null
        if ($LASTEXITCODE -ne 0) { return }
        $headers = 'Name', 'Temperature', 'Used', 'Total', 'Watts', 'Fan', 'Driver'
        foreach ($gpu in ($lines | ConvertFrom-Csv -Header $headers)) {
            ## Not every card exposes every sensor. Keep a reported zero
            ## (for example, a stopped fan) and skip unsupported values.
            $values = @()
            if ($gpu.Temperature -match '^\s*(\d+)\s*$') { $values += "$($Matches[1]) C" }
            if ($gpu.Used -match '^\s*\d+\s*$' -and $gpu.Total -match '^\s*\d+\s*$') {
                $values += "VRAM $($gpu.Used.Trim()) / $($gpu.Total.Trim()) MiB"
            }
            if ($gpu.Watts -match '^\s*(\d+(?:\.\d+)?)\s*$') { $values += "$($Matches[1]) W" }
            if ($gpu.Fan -match '^\s*(\d+)\s*$') { $values += "Fan $($Matches[1])%" }
            if ($gpu.Driver -match '^\s*([\d.]+)\s*$') { $values += "Driver $($Matches[1])" }
            if ($values.Count) {
                New-HardwareRow 'GPU sensors' $gpu.Name ($values -join '  /  ') 'Snapshot'
            }
        }
    }
    catch { Write-Verbose 'The optional graphics sensor query was unavailable.' }
}

## The following snapshot shows screens Windows currently has on the desktop
## and present audio endpoints; it never changes the default device or volume.
function Get-DesktopScreens {
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    [Windows.Forms.Screen]::AllScreens
}

function Get-DisplayAudioRows {
    try {
        $screens = @(Get-DesktopScreens)
        if (!$screens.Count) { throw 'No desktop screens returned.' }
        foreach ($screen in $screens) {
            $label = if ($screen.Primary) { 'Primary desktop display' } else { 'Desktop display' }
            $bounds = $screen.Bounds
            $detail = '{0} x {1} desktop pixels / {2}-bit color / position {3}, {4}' -f
                $bounds.Width, $bounds.Height, $screen.BitsPerPixel, $bounds.X, $bounds.Y
            New-HardwareRow 'Display' $label $detail 'Active'
        }
    }
    catch { New-HardwareRow 'Display' 'Desktop displays' 'Windows could not enumerate current desktop displays.' 'Unavailable' }

    try {
        $endpoints = @(Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction Stop)
        if (!$endpoints.Count) {
            New-HardwareRow 'Audio' 'Audio endpoints' 'Windows returned no present audio endpoints.' 'None reported'
        }
        foreach ($endpoint in $endpoints) {
            $name = if ($endpoint.FriendlyName) { $endpoint.FriendlyName } else { 'Unnamed endpoint' }
            $status = if ($endpoint.Status) { [string] $endpoint.Status } else { 'Unknown' }
            New-HardwareRow 'Audio' $name 'Present Windows audio endpoint; default device and volume are not reported.' $status
        }
    }
    catch { New-HardwareRow 'Audio' 'Audio endpoints' 'Windows could not enumerate present audio endpoints.' 'Unavailable' }
}

function Get-InventoryHardware {
    ## CIM is the Windows interface for reading system and device information.
    ## Each class describes a type of component. A laptop may have several
    ## graphics processors and a desktop may have no battery at all.
    $version = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    if ($version.CurrentBuildNumber) {
        $build = "Build $($version.CurrentBuildNumber).$($version.UBR)"
        $edition = "$($version.EditionID) $($version.DisplayVersion)"
        New-HardwareRow 'Windows' $edition $build 'Installed'
    }
    Get-GraphicsSensors
    Get-DisplayAudioRows
    try {
        $pc = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
    }
    catch {
        ## The registry also carries several firmware values on locked-down PCs.
        $bios = Get-ItemProperty -LiteralPath 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS'
        $cpu = Get-ItemProperty -LiteralPath 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -Name ProcessorNameString
        New-HardwareRow 'Computer' $bios.SystemProductName $bios.SystemManufacturer 'Registry'
        New-HardwareRow 'Processor' $cpu.ProcessorNameString "$([Environment]::ProcessorCount) logical processors" 'Registry'
        try {
            Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction Stop
            $memory = [Microsoft.VisualBasic.Devices.ComputerInfo]::new()
            $total = Format-InventorySize $memory.TotalPhysicalMemory
            New-HardwareRow 'Memory' 'System total' "$total visible to Windows" 'Reported'
        }
        catch {
            New-HardwareRow 'Memory' 'System total' 'Windows could not read physical memory.' 'Unavailable'
        }
        New-HardwareRow 'Mainboard' $bios.BaseBoardProduct $bios.BaseBoardManufacturer 'Registry'
        New-HardwareRow 'Firmware' $bios.BIOSVersion "$($bios.BIOSVendor)  $($bios.BIOSReleaseDate)" 'Registry'
        foreach ($driver in Get-InventoryDrivers) {
            if ($driver.Class -in 'Display', 'Monitor', 'MEDIA', 'Battery') {
                New-HardwareRow $driver.Class $driver.Device $driver.Driver $driver.Status
            }
        }
        New-HardwareRow 'Inventory' 'Live hardware details' 'Windows could not read the CIM hardware classes.' 'Unavailable'
        return
    }

    New-HardwareRow 'Computer' $pc.Model $pc.Manufacturer $pc.Status
    $total = Format-InventorySize $pc.TotalPhysicalMemory
    New-HardwareRow 'Memory' 'System total' "$total visible to Windows" 'Reported'

    ## SMBIOS supplies a numeric memory type. Leave unfamiliar types unlabeled.
    $memoryType = @{
        20 = 'DDR'; 21 = 'DDR2'; 24 = 'DDR3'; 26 = 'DDR4'; 34 = 'DDR5'
        27 = 'LPDDR'; 28 = 'LPDDR2'; 29 = 'LPDDR3'; 30 = 'LPDDR4'; 35 = 'LPDDR5'
    }
    $classes = @(
        'Win32_Processor', 'Win32_PhysicalMemory', 'Win32_BaseBoard', 'Win32_BIOS',
        'Win32_VideoController', 'Win32_DesktopMonitor', 'Win32_SoundDevice', 'Win32_Battery'
    )
    foreach ($class in $classes) {
        try {
            $components = Get-CimInstance -ClassName $class -ErrorAction Stop
        }
        catch {
            New-HardwareRow 'Inventory' $class 'Windows could not read this class.' 'Unavailable'
            continue
        }

        foreach ($part in $components) {
            switch ($class) {
                'Win32_Processor' {
                    $info = '{0} cores / {1} logical processors / {2:N2} GHz max' -f
                        $part.NumberOfCores, $part.NumberOfLogicalProcessors, ($part.MaxClockSpeed / 1000)
                    New-HardwareRow 'Processor' $part.Name $info $part.Status
                }
                'Win32_PhysicalMemory' {
                    $type = $memoryType[[int]$part.SMBIOSMemoryType]
                    $info = "$(Format-InventorySize $part.Capacity) $type  $($part.Manufacturer)  $($part.PartNumber)"
                    if ($part.ConfiguredClockSpeed) { $info += "  $($part.ConfiguredClockSpeed) MT/s" }
                    New-HardwareRow 'Memory' $part.DeviceLocator $info $part.Status
                }
                'Win32_BaseBoard' {
                    New-HardwareRow 'Mainboard' $part.Product $part.Manufacturer $part.Status
                }
                'Win32_BIOS' {
                    $info = $part.Manufacturer
                    if ($part.ReleaseDate) { $info += '  ' + $part.ReleaseDate.ToString('yyyy-MM-dd') }
                    New-HardwareRow 'Firmware' $part.SMBIOSBIOSVersion $info $part.Status
                }
                'Win32_VideoController' {
                    $info = "Driver $($part.DriverVersion)"
                    if ($part.CurrentHorizontalResolution) {
                        $info += "  $($part.CurrentHorizontalResolution) x $($part.CurrentVerticalResolution)"
                    }
                    if ($part.CurrentRefreshRate -gt 1) { $info += "  $($part.CurrentRefreshRate) Hz" }
                    New-HardwareRow 'Graphics' $part.Name $info $part.Status
                }
                'Win32_DesktopMonitor' {
                    New-HardwareRow 'Display' $part.Name $part.MonitorManufacturer $part.Status
                }
                'Win32_SoundDevice' {
                    New-HardwareRow 'Audio' $part.Name $part.Manufacturer $part.Status
                }
                'Win32_Battery' {
                    $info = $part.Description
                    if ($null -ne $part.EstimatedChargeRemaining) { $info = "$($part.EstimatedChargeRemaining)% remaining" }
                    New-HardwareRow 'Battery' $part.Name $info $part.Status
                }
            }
        }
    }

    ## ACPI zones are firmware sensors. A zone could be near a CPU, the
    ## case or another part. Never relabel it as a CPU core temperature.
    try {
        $zones = Get-CimInstance -Namespace 'root\wmi' -ClassName MSAcpi_ThermalZoneTemperature -OperationTimeoutSec 3 -ErrorAction Stop
        foreach ($zone in $zones) {
            if ($zone.CurrentTemperature -le 0) { continue }
            $degrees = $zone.CurrentTemperature / 10.0 - 273.15
            if ($degrees -lt -50 -or $degrees -gt 200) { continue }
            $label = '{0:N1} C (firmware thermal zone)' -f $degrees
            New-HardwareRow 'Temperature' $zone.InstanceName $label 'Reported'
        }
    }
    catch {
        ## Many desktops expose no ACPI thermal values to a standard account.
        New-HardwareRow 'Temperature' 'ACPI zones' 'Firmware sensors were unavailable to this account.' 'Unavailable'
    }
}

function Get-InventoryStorage {
    ## Volumes store files. Disks are the underlying hardware. Multiple volumes
    ## can share a disk, so adding both sets of sizes would count data twice.
    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        if ($drive.DriveType -notin 'Fixed', 'Removable', 'CDRom', 'Ram') { continue }
        try {
            if (-not $drive.IsReady) { continue }
            $size = $drive.TotalSize
            $free = $drive.TotalFreeSpace
            $label = $drive.VolumeLabel
            $format = $drive.DriveFormat
        }
        catch {
            ## Removable media can disappear between the list and the read.
            continue
        }

        [pscustomobject]@{
            Kind         = 'Volume'
            Device       = "$($drive.Name) $label".Trim()
            Capacity     = Format-InventorySize $size
            'Free space' = Format-InventorySize $free
            'Used %'     = if ($size -gt 0) { [math]::Round(100 * (1 - $free / $size), 1) } else { $null }
            Status       = 'Ready'
            Details      = "$format  $($drive.DriveType)"
        }
    }

    try {
        $disks = Get-PhysicalDisk -ErrorAction Stop
    }
    catch {
        [pscustomobject]@{
            Kind         = 'Disk'
            Device       = 'Physical disks'
            Capacity     = ''
            'Free space' = ''
            'Used %'     = $null
            Status       = 'Unavailable'
            Details      = 'Windows could not read physical disk health.'
        }
        return
    }
    foreach ($disk in $disks) {
        $detail = "$($disk.BusType)  $($disk.MediaType)"
        ## A drive or its controller may expose only a subset of these
        ## reliability counters. Keep the health row even if this call fails.
        try {
            $health = Get-StorageReliabilityCounter -PhysicalDisk $disk -ErrorAction Stop
            if ($health.Temperature -gt 0 -and $health.Temperature -lt 200) {
                $detail += "  /  $($health.Temperature) C"
            }
            if ($health.PowerOnHours -gt 0) { $detail += "  /  $($health.PowerOnHours) hours on" }
            if ($health.Wear -gt 0 -and $health.Wear -le 100) { $detail += "  /  $($health.Wear)% wear" }
        }
        catch { Write-Verbose 'No additional drive counters were available.' }
        [pscustomobject]@{
            Kind         = 'Disk'
            Device       = "$($disk.DeviceId)  $($disk.FriendlyName)"
            Capacity     = Format-InventorySize $disk.Size
            'Free space' = ''
            'Used %'     = $null
            Status       = [string]$disk.HealthStatus
            Details      = $detail
        }
    }
}

## The adapter type is Windows' classification; virtual adapters can also
## report Ethernet. Keep unknown types visible using their Windows name.
function Get-NetworkAdapterTypeLabel {
    param ([string] $Type)

    switch ($Type) {
        { $_ -in 'Ethernet', 'GigabitEthernet', 'FastEthernetT', 'FastEthernetFx', 'Ethernet3Megabit' } { 'Ethernet'; break }
        'Wireless80211' { 'Wi-Fi'; break }
        default { if ($Type) { $Type } else { 'Unknown' } }
    }
}

function Get-InventoryNetwork {
    ## The .NET network API reads local configuration without probing hosts or
    ## resolving names. Link speed is the adapter rate, not current traffic.
    $interfaces = [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()
    foreach ($adapter in $interfaces) {
        if ($adapter.NetworkInterfaceType -eq 'Loopback') { continue }
        $speed = ''
        $mac = ''
        $ipv4 = $ipv6 = $gateway = $dns = ''
        $status = [string]$adapter.OperationalStatus
        try {
            $config = $adapter.GetIPProperties()
            $ipv4 = ($config.UnicastAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' } |
                ForEach-Object { $_.Address.IPAddressToString }) -join ', '
            $ipv6 = ($config.UnicastAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetworkV6' } |
                ForEach-Object { $_.Address.IPAddressToString }) -join ', '
            $gateway = ($config.GatewayAddresses | ForEach-Object { $_.Address.IPAddressToString }) -join ', '
            $dns = ($config.DnsAddresses | ForEach-Object { $_.IPAddressToString }) -join ', '
            $mac = [BitConverter]::ToString($adapter.GetPhysicalAddress().GetAddressBytes())
            if ($status -eq 'Up' -and $adapter.Speed -gt 0) {
                if ($adapter.Speed -ge 1000000000) { $speed = '{0:0.##} Gbps' -f ($adapter.Speed / 1000000000) }
                else { $speed = '{0:0.##} Mbps' -f ($adapter.Speed / 1000000) }
            }
        }
        catch { $status += ' (partial)' }

        [pscustomobject]@{
            Adapter     = $adapter.Name
            Type        = Get-NetworkAdapterTypeLabel ([string] $adapter.NetworkInterfaceType)
            Status      = $status
            Speed       = $speed
            IPv4        = $ipv4
            Gateway     = $gateway
            DNS         = $dns
            MAC         = $mac
            IPv6        = $ipv6
            Description = $adapter.Description
        }
    }
}

function Get-InventoryDevices {
    ## A Plug and Play ID links each current device to its installed driver.
    ## Read only the driver version, leaving unrelated registry data alone.
    $control = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet'
    try {
        $devices = Get-CimInstance -ClassName Win32_PnPEntity -Filter 'Present = TRUE' -ErrorAction Stop
    }
    catch {
        $devices = $null
    }
    if (-not $devices) {
        Get-InventoryDrivers
        return
    }
    foreach ($device in $devices) {
        $version = ''
        try {
            $key = [Microsoft.Win32.Registry]::GetValue("$control\Enum\$($device.DeviceID)", 'Driver', $null)
            if ($key) {
                $version = [Microsoft.Win32.Registry]::GetValue("$control\Control\Class\$key", 'DriverVersion', '')
            }
        }
        catch { $version = 'Unavailable' }

        [pscustomobject]@{
            Class        = $device.PNPClass
            Device       = if ($device.Name) { $device.Name } else { $device.Description }
            Status       = if ($device.ConfigManagerErrorCode) { "Code $($device.ConfigManagerErrorCode)" } else { $device.Status }
            Manufacturer = $device.Manufacturer
            Driver       = $version
        }
    }
}

function Get-InventoryPackagedApps {
    ## AppsFolder is the Windows shell's list of launchable apps for this
    ## user. Asking for names and versions here avoids opening an app or
    ## starting a second PowerShell session to load the Appx module.
    $packagePattern = '^(?<Name>[^_]+)_(?<Version>\d+\.\d+\.\d+\.\d+)_'
    $shell = $null
    $found = $false
    try {
        $shell = New-Object -ComObject Shell.Application -ErrorAction Stop
        $folder = $shell.NameSpace('shell:AppsFolder')
        foreach ($app in $folder.Items()) {
            try {
                ## Classic shortcuts have no package identity. SystemApps
                ## contains Windows features that are managed with the OS.
                $identity = $app.ExtendedProperty('System.AppUserModel.PackageFullName')
                if ($identity -notmatch $packagePattern) { continue }
                $version = $Matches.Version
                $path = $app.ExtendedProperty('System.AppUserModel.PackageInstallPath')
                if ($path -like "$env:SystemRoot\SystemApps\*") { continue }
                $name = [string]$app.Name
                if (-not $name) { continue }
            }
            catch { continue }

            ## The shell supplies neither a reliable publisher nor an install
            ## date here. Leave both cells empty instead of guessing.
            $found = $true
            [pscustomobject]@{
                Application = $name
                Version     = $version
                Publisher   = ''
                Installed   = ''
                Scope       = 'Current user (Appx)'
            }
        }
    }
    catch { Write-Verbose 'The Windows app list is unavailable.' }
    finally {
        if ($shell) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
    }
    if ($found) { return }

    ## Some accounts cannot open the shell catalog. Fall back to registered
    ## packages with application subkeys. This list may include hidden apps.
    $base = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion'
    $repository = "$base\AppModel\Repository\Packages"
    foreach ($package in Get-ChildItem -LiteralPath $repository -ErrorAction SilentlyContinue) {
        if ($package.GetValue('Framework') -or -not $package.SubKeyCount) { continue }
        if ($package.GetValue('PackageRootFolder') -like "$env:SystemRoot\*") { continue }
        if ($package.PSChildName -notmatch $packagePattern) { continue }
        $version = $Matches.Version
        $shortName = $Matches.Name
        $name = [string]$package.GetValue('DisplayName')
        if (-not $name -or $name -match '^(ms-resource:|@\{)') { $name = $shortName }
        [pscustomobject]@{
            Application = $name
            Version     = $version
            Publisher   = ''
            Installed   = ''
            Scope       = 'Appx registration'
        }
    }
}

function Get-InventorySoftware {
    ## The uninstall registry lists desktop applications. Merely asking the
    ## Windows Installer product provider for its list can trigger repairs.
    ## These reads avoid that issue and never run an uninstall command.
    $locations = [ordered]@{
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'             = 'Machine'
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall' = 'Machine'
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'             = 'Current user'
        'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall' = 'Current user'
    }
    $readable = 0
    foreach ($path in $locations.Keys) {
        if (-not (Test-Path -LiteralPath $path -ErrorAction SilentlyContinue)) { continue }
        ## A locked subkey should not hide the rest of the application list.
        $apps = Get-ChildItem -LiteralPath $path -ErrorAction SilentlyContinue
        if (-not $apps) { continue }
        $readable++

        foreach ($app in $apps) {
            ## Registry value kinds vary by installer. Consistent text makes
            ## sorting predictable even if one app stores a numeric version.
            $name = [string]$app.GetValue('DisplayName')
            if (-not $name -or $app.GetValue('SystemComponent') -eq 1) { continue }
            $date = [string]$app.GetValue('InstallDate')
            if ($date -match '^(\d{4})(\d{2})(\d{2})$') { $date = "$($Matches[1])-$($Matches[2])-$($Matches[3])" }
            [pscustomobject]@{
                Application = $name
                Version     = [string]$app.GetValue('DisplayVersion')
                Publisher   = [string]$app.GetValue('Publisher')
                Installed   = $date
                Scope       = $locations[$path]
            }
        }
    }
    $packages = @(Get-InventoryPackagedApps)
    if (-not $readable -and -not $packages.Count) { throw 'Windows could not read the installed application lists.' }
    $packages
}

function Get-InventoryStartup {
    ## These are configured startup entries. Task Manager can separately
    ## disable them. Command text stays text throughout this function.
    $locations = [ordered]@{
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion'             = 'Current user'
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion'             = 'Machine'
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion' = 'Machine (32-bit)'
    }
    foreach ($path in $locations.Keys) {
        foreach ($section in 'Run', 'RunOnce') {
            $key = Get-Item -LiteralPath "$path\$section" -ErrorAction SilentlyContinue
            if (-not $key) { continue }
            foreach ($name in $key.GetValueNames()) {
                $command = $key.GetValue($name, '', 'DoNotExpandEnvironmentNames')
                if ($command -isnot [string] -or -not $command) { continue }
                [pscustomobject]@{
                    Name     = $name
                    Location = "$($locations[$path]) / $section"
                    Command  = $command
                }
            }
        }
    }

    ## Check local startup folders only. Do not open or follow shortcuts.
    foreach ($folder in 'Startup', 'CommonStartup') {
        $path = [Environment]::GetFolderPath($folder, 'DoNotVerify')
        if ($path -notmatch '^[a-z]:\\') { continue }
        $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($path))
        if ($drive.DriveType -ne 'Fixed') { continue }
        $files = Get-ChildItem -LiteralPath $path -File -ErrorAction SilentlyContinue
        foreach ($file in $files) {
            [pscustomobject]@{
                Name     = $file.BaseName
                Location = if ($folder -eq 'Startup') { 'User startup folder' } else { 'Common startup folder' }
                Command  = $file.FullName
            }
        }
    }
}

## Read the local Windows Update history. QueryHistory does not search for
## updates or contact an update server; its retention is managed by Windows.
function Get-LocalUpdateHistory {
    $session = $null
    $searcher = $null
    try {
        $session = New-Object -ComObject Microsoft.Update.Session -ErrorAction Stop
        $searcher = $session.CreateUpdateSearcher()
        $count = [math]::Min(100, [int] $searcher.GetTotalHistoryCount())
        if (!$count) { return }
        $results = @{ 0 = 'Not started'; 1 = 'In progress'; 2 = 'Succeeded'; 3 = 'Succeeded with errors'; 4 = 'Failed'; 5 = 'Aborted' }
        $operations = @{ 1 = 'Install'; 2 = 'Uninstall' }
        foreach ($entry in $searcher.QueryHistory(0, $count)) {
            $result = $results[[int] $entry.ResultCode]
            $operation = $operations[[int] $entry.Operation]
            if (!$result) { $result = 'Unknown result' }
            if (!$operation) { $operation = 'Unknown operation' }
            [pscustomobject] @{
                Update = [string] $entry.Title
                Description = "$operation / $result (local history; newest 100)"
                Installed = if ($entry.Date -is [datetime]) { $entry.Date.ToString('yyyy-MM-dd HH:mm') } else { '' }
                Source = 'Windows Update history'
            }
        }
    }
    finally {
        if ($searcher -and [Runtime.InteropServices.Marshal]::IsComObject($searcher)) { [void] [Runtime.InteropServices.Marshal]::ReleaseComObject($searcher) }
        if ($session -and [Runtime.InteropServices.Marshal]::IsComObject($session)) { [void] [Runtime.InteropServices.Marshal]::ReleaseComObject($session) }
    }
}

## Ask Windows Update Agent to search only locally cached metadata. This is
## not an online update scan, and the cache can be stale or incomplete.
function Get-CachedPendingUpdates {
    $session = $null
    $searcher = $null
    $result = $null
    try {
        $session = New-Object -ComObject Microsoft.Update.Session -ErrorAction Stop
        $searcher = $session.CreateUpdateSearcher()
        $searcher.Online = $false
        $searcher.CanAutomaticallyUpgradeService = $false
        $result = $searcher.Search('IsInstalled=0 and IsHidden=0')
        $code = [int] $result.ResultCode
        if ($code -notin 2, 3 -or $null -eq $result.Updates) { throw 'Cached update results are unavailable.' }
        $count = [int] $result.Updates.Count
        if ($count -eq 0 -and $code -ne 2) { throw 'Cached update results are incomplete.' }
        $titles = @(
            for ($i = 0; $i -lt [math]::Min(100, $count); $i++) {
                $title = [string] $result.Updates.Item($i).Title
                if (!$title) { $title = 'Unnamed update' }
                $title
            }
        )
        [pscustomobject] @{ Count = $count; Titles = $titles; Partial = ($code -eq 3) }
    }
    finally {
        if ($result -and [Runtime.InteropServices.Marshal]::IsComObject($result)) { [void] [Runtime.InteropServices.Marshal]::ReleaseComObject($result) }
        if ($searcher -and [Runtime.InteropServices.Marshal]::IsComObject($searcher)) { [void] [Runtime.InteropServices.Marshal]::ReleaseComObject($searcher) }
        if ($session -and [Runtime.InteropServices.Marshal]::IsComObject($session)) { [void] [Runtime.InteropServices.Marshal]::ReleaseComObject($session) }
    }
}

function Get-InventoryUpdates {
    ## Cached pending updates are deliberately separate from installation
    ## history and reboot markers. A cached zero is not a current online scan.
    try {
        $pending = Get-CachedPendingUpdates
        $status = if ($pending.Count -gt 0) { 'Pending' } else { 'None' }
        $description = if ($pending.Count -gt 0) {
            "$($pending.Count) uninstalled, non-hidden update(s) in Windows' local cache; possibly optional, stale or incomplete."
        } else { 'No pending updates in the local cache; data may be stale or incomplete.' }
        if ($pending.Partial) { $description += ' Windows reported a partial result.' }
        [pscustomobject] @{ Update = 'Pending updates'; Description = $description; Installed = ''; Source = 'Local update cache'; _PendingOrder = 0; _PendingStatus = $status; _PendingCount = $pending.Count; _PendingPartial = [bool] $pending.Partial }
        foreach ($title in $pending.Titles) {
            [pscustomobject] @{ Update = $title; Description = 'Available in cached results; may be optional or not downloaded. Check Windows Update.'; Installed = ''; Source = 'Local update cache'; _PendingOrder = 1; _PendingStatus = 'PendingItem'; _PendingCount = $null }
        }
    }
    catch {
        [pscustomobject] @{ Update = 'Pending updates'; Description = 'Local update cache unavailable; check Windows Update for current status.'; Installed = ''; Source = 'Local update cache'; _PendingOrder = 0; _PendingStatus = 'Unavailable'; _PendingCount = $null; _PendingPartial = $null }
    }

    ## Read reported hotfixes and the bounded local update history.
    try {
        $fixes = Get-CimInstance -ClassName Win32_QuickFixEngineering -ErrorAction Stop
    }
    catch {
        ## Some systems expose only a subset of KBs as servicing packages.
        ## State 112 marks installed packages. Keep the source visible.
        $path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\Packages'
        $packages = @(Get-ChildItem -LiteralPath $path -ErrorAction SilentlyContinue)
        $found = $false
        foreach ($package in $packages) {
            if ($package.PSChildName -notmatch '^Package_for_(KB\d+)~') { continue }
            if ($package.GetValue('CurrentState') -ne 112) { continue }
            $found = $true
            [pscustomobject]@{
                Update      = $Matches[1]
                Description = 'Servicing package (partial list)'
                Installed   = ''
                Source      = 'Local servicing'
            }
        }
        if (-not $found) {
            [pscustomobject] @{ Update = 'Installed hotfixes'; Description = 'Unavailable from Windows'; Installed = ''; Source = 'Local servicing' }
        }
    }
    foreach ($fix in $fixes) {
        $date = $fix.InstalledOn
        if ($date -is [datetime]) { $date = $date.ToString('yyyy-MM-dd') }
        [pscustomobject]@{
            Update      = $fix.HotFixID
            Description = $fix.Description
            Installed   = $date
            Source      = 'Installed hotfixes'
        }
    }
    try {
        $history = @(Get-LocalUpdateHistory)
        if ($history.Count) { $history }
        else { [pscustomobject] @{ Update = 'Update history'; Description = 'No local history reported'; Installed = ''; Source = 'Windows Update history' } }
    }
    catch { [pscustomobject] @{ Update = 'Update history'; Description = 'Local history unavailable'; Installed = ''; Source = 'Windows Update history' } }
}

function New-ProtectionRow {
    param ($Area, $Check, $Enabled, $Details)

    ## Keep "unknown" separate from "disabled" when a permission is missing.
    $status = 'Unavailable'
    if ($null -ne $Enabled) {
        $status = if ($Enabled) { 'Enabled' } else { 'Disabled' }
    }
    [pscustomobject]@{
        Area    = $Area
        Check   = $Check
        Status  = $status
        Details = $Details
    }
}

function Get-InventorySecurity {
    ## Each feature has its own permission requirements and source of truth.
    ## Query each one independently so the rest still work if one is missing.
    try {
        $defender = Get-CimInstance -Namespace 'root\Microsoft\Windows\Defender' -ClassName MSFT_MpComputerStatus -ErrorAction Stop
        New-ProtectionRow 'Defender' 'Antivirus' $defender.AntivirusEnabled "Signatures $($defender.AntivirusSignatureVersion)"
        New-ProtectionRow 'Defender' 'Real-time protection' $defender.RealTimeProtectionEnabled "Engine $($defender.AMEngineVersion)"
    }
    catch {
        New-ProtectionRow 'Defender' 'Antivirus' $null 'Open Windows Security for provider details.'
    }

    $policy = $null
    try {
        $policy = New-Object -ComObject HNetCfg.FwPolicy2 -ErrorAction Stop
        $profiles = [ordered]@{ Domain = 1; Private = 2; Public = 4 }
        foreach ($profile in $profiles.Keys) {
            $id = $profiles[$profile]
            $detail = if ($policy.CurrentProfileTypes -band $id) { 'Active profile' } else { 'Inactive profile' }
            New-ProtectionRow 'Firewall' $profile ($policy.FirewallEnabled($id)) $detail
        }
    }
    catch {
        New-ProtectionRow 'Firewall' 'Windows Firewall' $null 'Could not read firewall profile settings.'
    }
    finally {
        if ($policy) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($policy) }
    }

    $state = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State' -ErrorAction SilentlyContinue
    New-ProtectionRow 'Firmware' 'Secure Boot' $state.UEFISecureBootEnabled 'Windows UEFI boot status'
    $policyPath = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
    $settings = Get-ItemProperty -LiteralPath $policyPath -Name EnableLUA -ErrorAction SilentlyContinue
    New-ProtectionRow 'Accounts' 'User Account Control' $settings.EnableLUA 'Admin approval mode policy'

    ## Ask for protection state only. Never retrieve keys or recovery data.
    try {
        $namespace = 'root\CIMV2\Security\MicrosoftVolumeEncryption'
        $volumes = Get-CimInstance -Namespace $namespace -ClassName Win32_EncryptableVolume -Property DriveLetter, ProtectionStatus -ErrorAction Stop
        if (-not $volumes) { New-ProtectionRow 'BitLocker' 'Volume protection' $null 'No supported volumes reported.' }
        foreach ($volume in $volumes) {
            $enabled = $null
            if ($volume.ProtectionStatus -in 0, 1) { $enabled = ($volume.ProtectionStatus -eq 1) }
            $label = if ($volume.DriveLetter) { $volume.DriveLetter } else { 'Unlettered volume' }
            New-ProtectionRow 'BitLocker' $label $enabled 'Protection state, independent of encryption progress'
        }
    }
    catch {
        New-ProtectionRow 'BitLocker' 'Volume protection' $null 'Requires a supported Windows edition and sufficient permissions.'
    }
}

function Get-InventoryEvents {
    ## Limit each log separately. A busy application should not crowd out all
    ## system events. Limiting the message keeps the table responsive.
    $readable = 0
    foreach ($log in 'System', 'Application') {
        try {
            $events = Get-WinEvent -LogName $log -MaxEvents 100 -ErrorAction Stop
            $readable++
        }
        catch {
            if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') { $readable++ }
            else { Write-Warning "Could not read the $log log." }
            continue
        }
        foreach ($event in $events) {
            try { $message = ([string]$event.Message -replace '\s+', ' ').Trim() }
            catch { $message = '' }
            if (-not $message) { $message = 'Windows could not render the event description.' }
            if ($message.Length -gt 1200) { $message = $message.Substring(0, 1200) + '...' }
            [pscustomobject]@{
                Time    = $event.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')
                Level   = $event.LevelDisplayName
                Log     = $log
                Source  = $event.ProviderName
                ID      = $event.Id
                Message = $message
            }
        }
    }
    if (-not $readable) { throw 'Windows denied access to the event logs or the Event Log service is unavailable.' }
}

function Get-InventoryPower {
    ## PowerStatus represents the whole system. Windows combines multiple
    ## batteries here, while the Hardware view lists individual batteries.
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        $power = [System.Windows.Forms.SystemInformation]::PowerStatus
        $line = switch ($power.PowerLineStatus) {
            'Online'  { 'Connected' }
            'Offline' { 'Disconnected' }
            default   { 'Unknown' }
        }
        [pscustomobject]@{
            Category = 'Power source'
            Item     = 'AC power'
            Status   = $line
            Details  = 'External power reported by Windows'
        }

        $charge = [string]$power.BatteryChargeStatus
        $details = 'Windows did not report a charge level.'
        if ($charge -eq 'NoSystemBattery') {
            $charge = 'Not detected'
            $details = 'No system battery reported.'
        }
        elseif ($charge -ne 'Unknown' -and $power.BatteryLifePercent -ge 0 -and $power.BatteryLifePercent -le 1) {
            $details = '{0:P0} remaining' -f $power.BatteryLifePercent
            if ($power.BatteryLifeRemaining -gt 0 -and $line -eq 'Disconnected') {
                $minutes = [math]::Round($power.BatteryLifeRemaining / 60)
                $details += " (about $minutes minutes)"
            }
        }
        [pscustomobject]@{
            Category = 'Power source'
            Item     = 'Battery'
            Status   = $charge
            Details  = $details
        }
    }
    catch {
        [pscustomobject]@{
            Category = 'Power source'
            Item     = 'AC power and battery'
            Status   = 'Unavailable'
            Details  = 'Windows could not report the current power source.'
        }
    }

    ## The Windows power utility marks the active plan with a star. Match the
    ## standard plan identifier and name, leaving translated headings alone.
    $identifier = '[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}'
    try { $plans = & "$env:SystemRoot\System32\powercfg.exe" /LIST 2>$null }
    catch { $plans = @() }
    $found = $false
    foreach ($line in $plans) {
        if ($line -notmatch "(?<Id>$identifier)\s+\((?<Plan>.+)\)\s*(?<Active>\*)?\s*$") { continue }
        $found = $true
        [pscustomobject]@{
            Category = 'Power plan'
            Item     = $Matches.Plan
            Status   = if ($Matches['Active']) { 'Active' } else { 'Available' }
            Details  = $Matches.Id
        }
    }
    if (-not $found) {
        [pscustomobject]@{
            Category = 'Power plan'
            Item     = 'Installed plans'
            Status   = 'Unavailable'
            Details  = 'Windows could not list power plans.'
        }
    }
}

## Identify how Windows configured the queue. This is not a reachability test.
function Get-PrinterConnectionType {
    param ([string] $Name, [string] $Port)

    if ($Name -like '\\*' -or $Port -like '\\*') { return 'Shared network queue' }
    if ($Port -match '^(IP_|TCPIP|WSD[-_]|(?:\d{1,3}\.){3}\d{1,3})') { return 'Network port' }
    if ($Port -match '^(USB|LPT|COM)\d') { return 'Local port' }
    if ($Port -match '^(FILE:|PORTPROMPT:|NUL:)') { return 'File or virtual port' }
    return 'Unknown'
}

## Guidance is based on cached Windows queue flags and optional counters.
## A clear cache is not proof that a physical printer is reachable.
function Get-PrinterNextStep {
    param ([string] $Status, $Jobs)

    if ($Status -match '(?i)Offline|NotAvailable') { return 'Windows reports this queue offline; check its connection and open Printers.' }
    if ($Status -match '(?i)PaperOut|PaperProblem|PaperJam|DoorOpen|NoToner|TonerLow') {
        return 'Check the printer for a paper, cover or supply message.'
    }
    if ($Status -match '(?i)Paused') { return 'The queue is paused; review it in Windows Printers.' }
    if ($Status -match '(?i)Error|Blocked|UserIntervention') { return 'Windows reports a queue issue; review it in Printers.' }
    if ($null -ne $Jobs -and $Jobs -gt 0) { return 'Jobs are queued; open the queue in Windows to review them.' }
    if ($Status -match '(?i)^No flags') { return 'No cached warnings; use Windows Printers to check or print a test page.' }
    return 'Current printer status is not confirmed; check it in Windows Printers.'
}

function Get-InventoryPrinters {
    ## Read the local spooler's saved records without opening a connection to
    ## a printer. A cached flag can lag behind the physical printer.
    $base = 'HKLM:\SYSTEM\CurrentControlSet\Control\Print\Printers'
    $user = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion'
    $default = Get-ItemPropertyValue -LiteralPath "$user\Windows" -Name Device -ErrorAction SilentlyContinue
    $defaultName = $default -replace ',[^,]+,[^,]+$', ''
    $printers = @{}
    Add-Type -AssemblyName System.Printing -ErrorAction Stop
    foreach ($queue in Get-ChildItem -LiteralPath $base -ErrorAction Stop) {
        $name = $queue.GetValue('Name', $queue.PSChildName)
        $flags = $queue.GetValue('Status')
        $status = 'Unknown'
        if ($null -ne $flags) {
            $state = [enum]::ToObject([System.Printing.PrintQueueStatus], $flags)
            $status = if ($flags -eq 0) { 'No flags (cached)' } else { "$state (cached)" }
        }
        $printers[$name] = [pscustomobject]@{
            Printer = $name
            Default = if ($defaultName) { $name -eq $defaultName } else { $null }
            Status  = $status
            Jobs    = $null
            Connection = Get-PrinterConnectionType $name ([string] $queue.GetValue('Port'))
            Driver  = $queue.GetValue('Printer Driver')
            Port    = $queue.GetValue('Port')
            'Next step' = ''
        }
    }

    ## A user's installed connections may have no machine-wide queue record.
    $devices = Get-Item -LiteralPath "$user\Devices" -ErrorAction SilentlyContinue
    if ($devices) {
        foreach ($name in $devices.GetValueNames()) {
            if (-not $name -or $printers.ContainsKey($name)) { continue }
            $printers[$name] = [pscustomobject]@{
                Printer = $name
                Default = if ($defaultName) { $name -eq $defaultName } else { $null }
                Status  = 'Unavailable (user connection)'
                Jobs    = $null
                Connection = Get-PrinterConnectionType $name ([string] $devices.GetValue($name))
                Driver  = ''
                Port    = $devices.GetValue($name) -replace '^[^,]*,', ''
                'Next step' = ''
            }
        }
    }

    ## Local performance counters provide totals without listing documents.
    ## Leave Jobs blank if the counters are unavailable or use localized names.
    try {
        $counters = [Diagnostics.PerformanceCounterCategory]::new('Print Queue')
        $jobs = $counters.ReadCategory()['Jobs']
        foreach ($name in $printers.Keys) {
            if ($jobs -and $jobs.Contains($name)) {
                $printers[$name].Jobs = $jobs[$name].RawValue
            }
        }
    }
    catch { Write-Verbose 'Local print queue counters are unavailable.' }
    foreach ($row in $printers.Values) { $row.'Next step' = Get-PrinterNextStep $row.Status $row.Jobs }
    $printers.Values
}

function Get-InventoryRows {
    param (
        [Parameter(Mandatory)]
        [ValidateSet('Hardware', 'Storage', 'Network', 'Devices', 'Software', 'Startup', 'Updates', 'Security', 'Events', 'Power', 'Printers')]
        [string]$View
    )

    ## Sort here so the most useful information appears first, even when a
    ## learner calls the function directly from a PowerShell window.
    switch ($View) {
        'Hardware' { Get-InventoryHardware }
        'Storage'  { Get-InventoryStorage }
        'Network'  { Get-InventoryNetwork | Sort-Object @{ Expression = { $_.Status -notlike 'Up*' } }, Adapter }
        'Devices'  { Get-InventoryDevices | Sort-Object Class, Device }
        'Software' { Get-InventorySoftware | Sort-Object Application, Version, Publisher, Scope -Unique }
        'Startup'  { Get-InventoryStartup | Sort-Object Name }
        'Updates'  { Get-InventoryUpdates | Sort-Object @{ Expression = { if ($null -ne $_._PendingOrder) { $_._PendingOrder } else { 2 } } }, @{ Expression = 'Installed'; Descending = $true }, @{ Expression = 'Update'; Descending = $true } }
        'Security' { Get-InventorySecurity }
        'Events'   { Get-InventoryEvents | Sort-Object Time -Descending }
        'Power'    { Get-InventoryPower }
        'Printers' { Get-InventoryPrinters | Sort-Object @{ Expression = { -not $_.Default } }, Printer }
    }
}
