## The lesson cards are examples for reading and copying. Each card points
## to the file used by Pulse. PowerShell checks the syntax of the example
## blocks when it loads this file, but the dialog only displays their text.
##
## Each entry supplies a topic, a brief explanation, a source file, a source
## function to scroll to and an example that can be studied independently.
$pulseLessons = @{
    Overview = @('Take a snapshot of this PC',
        'A variable holds a result for later use. The dollar sign introduces the variable name. A dot lets you read a property, such as the time Windows started.',
        'Telemetry', 'Get-SystemSample', {
            ## Ask Windows for operating system information.
            $system = Get-CimInstance -ClassName Win32_OperatingSystem

            ## Subtract two dates to get a time span.
            $uptime = (Get-Date) - $system.LastBootUpTime

            ## Put two related values in one object.
            [pscustomobject] @{
                Windows = $system.Caption
                Hours = [math]::Round($uptime.TotalHours, 1)
            }
        })

    Performance = @('Measure change between two readings',
        'A running total becomes a rate when you divide the change by elapsed time. This small example measures the current PowerShell process. Pulse uses the same idea for several hardware counters.',
        'Telemetry', 'Get-SensorCounters', {
            ## $PID is the process ID of this PowerShell window.
            $before = (Get-Process -Id $PID).CPU
            $clock = [Diagnostics.Stopwatch]::StartNew()

            ## Pause briefly, then take the second reading.
            Start-Sleep -Seconds 1
            $after = (Get-Process -Id $PID).CPU

            ## CPU seconds per second of elapsed time.
            ($after - $before) / $clock.Elapsed.TotalSeconds
        })

    Processes = @('Find the largest working sets',
        'The pipe passes objects to the next command. Sort-Object puts the largest values first. Select-Object keeps the ten rows and three properties that interest us.',
        'Operations', 'Get-OperationRows', {
            ## Ask Windows for running processes.
            $running = Get-Process

            ## WorkingSet64 is the size of the working set in bytes.
            $running |
                Sort-Object -Property WorkingSet64 -Descending |
                Select-Object -First 10 -Property Name, Id, WorkingSet64
        })

    Health = @('Turn a measurement into a finding',
        'A condition chooses which message to return. Here we calculate a free-space percentage and compare it with an example threshold. Pulse also handles unavailable readings.',
        'Administration', 'Get-HealthRows', {
            ## Find the volume where Windows is installed.
            $drive = [IO.DriveInfo]::new($env:SystemDrive)
            $percent = 100 * $drive.TotalFreeSpace / $drive.TotalSize

            ## -lt means less than.
            if ($percent -lt 10) {
                'Review the largest folders.'
            }
            else {
                'At least 10 percent of the drive is free.'
            }
        })

    Sensors = @('Count logical processors',
        'Windows can schedule work on multiple logical processors for each physical processor. Measure-Object combines the values reported for any installed processor packages.',
        'Sensors', 'Update-CoreGrid', {
            ## Get one row for each processor package.
            $chips = Get-CimInstance -ClassName Win32_Processor

            ## Add the logical processor counts.
            $counts = $chips |
                Measure-Object -Property NumberOfLogicalProcessors -Sum

            $counts.Sum
        })

    Gaming = @('Summarize a performance session',
        'The at sign with parentheses builds an array. Measure-Object calculates a mean and a peak across the supplied values. These numbers are practice data, unrelated to the live charts.',
        'Gaming', 'Add-GamePoint', {
            ## Example GPU usage percentages from five samples.
            $usage = @(61, 73, 88, 95, 78)

            ## Keep the results so we can use more than one property.
            $report = $usage | Measure-Object -Average -Maximum

            [pscustomobject] @{
                Average = $report.Average
                Peak = $report.Maximum
            }
        })

    Archive = @('Keep readings inside a time window',
        'A timestamp is a DateTime value. AddHours accepts a negative number to move into the past. Inside Where-Object, $_ represents the current item.',
        'History', 'Read-HistoryPoints', {
            ## Make three example timestamps relative to now.
            $now = Get-Date
            $times = @($now.AddHours(-7), $now.AddHours(-2), $now)

            ## -ge means greater than or equal to the cutoff.
            $cutoff = $now.AddHours(-6)
            $times | Where-Object { $_ -ge $cutoff }
        })

    Alerts = @('Notice a sustained high reading',
        'The counter increases when a reading reaches the limit and resets after a lower reading. This is a small example of persistence. Pulse uses settings and timing information for its own rules.',
        'Alerts', '', {
            ## Example percentages. The last three cross the threshold.
            $samples = @(97, 52, 96, 98, 99)
            $consecutive = 0

            foreach ($sample in $samples) {
                if ($sample -ge 95) { $consecutive++ }
                else { $consecutive = 0 }

                if ($consecutive -eq 3) { 'Review CPU usage.' }
            }
        })

    Hardware = @('Read hardware properties',
        'A CIM class describes one kind of Windows object. The baseboard class provides motherboard information. Each selected property becomes a column.',
        'Inventory', 'Get-InventoryHardware', {
            ## Read the motherboard identity from this computer.
            $board = Get-CimInstance -ClassName Win32_BaseBoard

            ## Display the model and manufacturer.
            $board | Select-Object Manufacturer, Product, Version
        })

    Storage = @('Understand drive capacity',
        'DriveInfo exposes the total size and free space for a mounted drive. PowerShell treats 1GB as 1,073,741,824 bytes, the size of one GiB.',
        'Inventory', 'Get-InventoryStorage', {
            ## Ask for the Windows volume.
            $disk = [IO.DriveInfo]::new($env:SystemDrive)

            ## Subtract unused space and round to one decimal place.
            $used = $disk.TotalSize - $disk.TotalFreeSpace
            [math]::Round($used / 1GB, 1)
        })

    DriveHealth = @('Read the status of each physical disk',
        'A physical storage device can hold several volumes. The storage provider reports a health state for each device. Some controllers also provide wear and temperature counters.',
        'Administration', 'Get-AdminRows', {
            ## Read the devices known to the Windows storage provider.
            $disks = Get-PhysicalDisk

            ## Show the health and media type together.
            $disks | Select-Object FriendlyName, MediaType, HealthStatus
        })

    USB = @('List connected USB hardware',
        'The CIM filter asks Windows to return present devices whose identifiers start with USB. Selecting a few fields keeps the output easy to read.',
        'Administration', 'Get-UsbInventory', {
            ## The percent character matches the rest of the identifier.
            $filter = "Present = TRUE AND DeviceID LIKE 'USB%'"

            ## Display the class, friendly name and reported status.
            Get-CimInstance -ClassName Win32_PnPEntity -Filter $filter |
                Select-Object PNPClass, Name, Status
        })

    UsbChanges = @('Compare two device snapshots',
        'Compare-Object labels items found only in the second list with =>. Items found only in the first list receive <=. Pulse can use hardware identifiers to distinguish devices with similar names.',
        'Administration', 'Get-WatchSnapshot', {
            ## These are example lists of devices.
            $before = @('Keyboard', 'Mouse')
            $after = @('Keyboard', 'Camera')

            ## Identify what appeared or disappeared.
            Compare-Object -ReferenceObject $before -DifferenceObject $after
        })

    Devices = @('Group installed devices by class',
        'Group-Object collects similar rows. Each group has a name and a count. Sort those counts to see the most common device classes first.',
        'Inventory', 'Get-InventoryDevices', {
            ## Include devices that are present now.
            $devices = Get-CimInstance Win32_PnPEntity -Filter 'Present = TRUE'

            ## Count the members of each device class.
            $devices | Group-Object -Property PNPClass |
                Sort-Object Count -Descending |
                Select-Object Name, Count
        })

    Drivers = @('Inspect recent device configuration records',
        'Get-WinEvent can use a hashtable to filter records before returning them. The Plug and Play configuration log may require additional permissions or contain no recent entries.',
        'Administration', 'Get-DriverChanges', {
            ## Focus on device configuration records.
            $filter = @{
                LogName = 'Microsoft-Windows-Kernel-PnP/Configuration'
                Id = 400
            }

            ## Ask for the latest ten timestamps.
            Get-WinEvent -FilterHashtable $filter -MaxEvents 10 |
                Select-Object TimeCreated, ProviderName, Id
        })

    Power = @('Read available power plans',
        'PowerShell can call a Windows utility directly. The ampersand invokes the executable at a known path. The list option asks for the installed plans and marks the active one.',
        'Inventory', 'Get-InventoryPower', {
            ## Build the path to the Windows power utility.
            $tool = Join-Path ([Environment]::SystemDirectory) 'powercfg.exe'

            ## List existing plans.
            & $tool /LIST
        })

    Printers = @('Identify the default printer',
        'The Default property is a Boolean. Where-Object keeps a row when the condition in braces is true. Pulse also checks local cached printer information.',
        'Inventory', 'Get-InventoryPrinters', {
            ## Read printer registrations on this PC.
            $printers = Get-CimInstance -ClassName Win32_Printer

            ## Keep the current default printer if one exists.
            $printers | Where-Object { $_.Default } |
                Select-Object Name, DriverName
        })

    Jobs = @('Read print queue progress',
        'A print job has an identifier and page counters. This example keeps document details private. An empty result is normal when no print jobs are waiting.',
        'Administration', 'Get-AdminRows', {
            ## Ask the local spooler for pending jobs.
            $jobs = Get-CimInstance -ClassName Win32_PrintJob

            ## Check page progress without fetching document content.
            $jobs | Select-Object JobId, JobStatus, PagesPrinted, TotalPages
        })

    Software = @('Read application version information',
        'The registry provider lets you use PowerShell path commands on registry keys. This short example reads desktop applications in one installation location. Pulse combines several sources.',
        'Inventory', 'Get-InventorySoftware', {
            ## Choose a machine-wide desktop app registration folder.
            $base = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'

            ## Ignore entries with no display name.
            Get-ItemProperty -Path "$base\*" |
                Where-Object { $_.DisplayName } |
                Select-Object DisplayName, DisplayVersion
        })

    Startup = @('See startup folder entries',
        'Windows gives the current user a startup folder. Asking the operating system for the path works with different account names. This list covers just one source of startup items.',
        'Inventory', 'Get-InventoryStartup', {
            ## Find the startup directory for this user.
            $folder = [Environment]::GetFolderPath('Startup')

            ## List the names of its files without opening any shortcuts.
            if ($folder) {
                Get-ChildItem -LiteralPath $folder -File | Select-Object Name
            }
        })

    Services = @('Trace a service dependency',
        'A service can rely on other services. Its ServicesDependedOn property lists the services it needs. DependentServices looks in the opposite direction.',
        'Operations', 'Get-ServiceControls', {
            ## Choose the print spooler as an example.
            $service = Get-Service -Name Spooler

            ## Read its prerequisites without changing service state.
            $service.ServicesDependedOn | Select-Object Name, Status
        })

    Tasks = @('Count scheduled tasks by state',
        'A task can be ready, running or disabled. A summary groups these states for the tasks your account can see. Checking status leaves schedules unchanged.',
        'Operations', 'Get-TaskControls', {
            ## Read visible scheduled tasks.
            $tasks = Get-ScheduledTask

            ## Build a simple count for each state.
            $tasks | Group-Object State | Select-Object Name, Count
        })

    Users = @('Count local account states',
        'The local-account filter limits the query to this PC. Grouping by Disabled gives one count for each Boolean state without displaying user names.',
        'Administration', 'Get-AdminRows', {
            ## Ask Windows to include only local accounts.
            $accounts = Get-CimInstance Win32_UserAccount -Filter 'LocalAccount=True'

            ## True means the account is disabled.
            $accounts | Group-Object Disabled | Select-Object Name, Count
        })

    Groups = @('Count local groups',
        'Wrapping a command with @() creates an array even when the result contains only one object. Its Count property then gives a consistent total.',
        'Administration', 'Get-AdminRows', {
            ## Collect group objects from the local account database.
            $groups = @(Get-CimInstance Win32_Group -Filter 'LocalAccount=True')

            ## Display only the total.
            $groups.Count
        })

    Features = @('Translate Windows feature states',
        'Where-Object tests each value. For the optional feature class, installation state 1 means enabled. The source shows how Pulse translates the other numeric states.',
        'Administration', 'Get-AdminRows', {
            ## Read the optional Windows components.
            $features = Get-CimInstance -ClassName Win32_OptionalFeature

            ## -eq means equal to.
            $features | Where-Object { $_.InstallState -eq 1 } |
                Select-Object Name, Caption
        })

    Maintenance = @('Measure a folder without changing it',
        'Get-ChildItem lists entries. The File switch excludes folders. Measure-Object adds the byte lengths. This example stays in one directory, while the disk map visits nested folders.',
        'Maintenance', 'Get-MaintenanceScan', {
            ## Read files directly inside the current directory.
            $files = Get-ChildItem -LiteralPath . -File

            ## Calculate their combined size in MiB.
            $bytes = ($files | Measure-Object -Property Length -Sum).Sum
            [math]::Round($bytes / 1MB, 2)
        })

    Network = @('Read local adapter status',
        'PowerShell can call a .NET method using a type name and two colons. This example reads the network adapters already known to Windows.',
        'Inventory', 'Get-InventoryNetwork', {
            ## Retrieve local interface objects.
            $cards = [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()

            ## Display interface names and current link states.
            $cards | Select-Object Name, OperationalStatus
        })

    Connectivity = @('Read an adapter byte counter',
        'An adapter keeps cumulative byte totals. Pulse compares readings across a measured interval to calculate traffic rates. This example reads totals locally without sending any packets.',
        'NetworkDefense', 'Show-AdapterHistory', {
            ## Find the local adapter statistics.
            $stats = Get-NetAdapterStatistics

            ## Compare cumulative received and sent byte totals.
            $stats | Select-Object Name, ReceivedBytes, SentBytes
        })

    Connections = @('Group local TCP connections',
        'A TCP connection changes state during its lifetime. The Windows connection table is a local snapshot. A count by state can show how many connections are active.',
        'NetworkDefense', 'Get-ConnectionRows', {
            ## Read existing Windows TCP records.
            $connections = Get-NetTCPConnection

            ## Summarize the states without displaying remote addresses.
            $connections | Group-Object State | Select-Object Name, Count
        })

    WiFi = @('Identify wireless interfaces',
        'The interface type distinguishes a Wi-Fi adapter from an Ethernet adapter. Signal and connection details depend on Windows permissions and the adapter driver.',
        'NetworkDefense', 'Get-WirelessRows', {
            ## List local network interfaces.
            $cards = [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()

            ## Restrict the result to wireless adapters.
            $cards | Where-Object { $_.NetworkInterfaceType -eq 'Wireless80211' } |
                Select-Object Name, OperationalStatus
        })

    Firewall = @('Review Windows firewall profiles',
        'Windows uses different profiles for different network contexts. This command reads configured profile states. The complete source includes additional details on how Windows reports active profiles.',
        'NetworkDefense', 'Get-FirewallRows', {
            ## Read the configured Windows firewall profiles.
            $profiles = Get-NetFirewallProfile

            ## Compare their enabled states.
            $profiles | Select-Object Name, Enabled
        })

    Shares = @('Summarize local sharing',
        'A Windows share is a resource configured for sharing on the current computer. Counting by type provides an overview without displaying paths or contacting other computers.',
        'NetworkDefense', 'Get-ShareRows', {
            ## Read sharing records on this PC.
            $shares = Get-CimInstance -ClassName Win32_Share

            ## Group the records by resource type.
            $shares | Group-Object Type | Select-Object Name, Count
        })

    SignIns = @('Count failed sign-in events by hour',
        'This example uses made-up timestamps to demonstrate grouping. Pulse reads timestamps for local event 4625 when permitted. Audit configuration and log retention determine how many records are available.',
        'NetworkDefense', 'Get-FailureRows', {
            ## Three practice timestamps, spanning two hours.
            $morning = (Get-Date).Date.AddHours(8)
            $times = @($morning, $morning.AddMinutes(5), $morning.AddHours(1))

            ## Group every timestamp by its calendar date and hour.
            $times | Group-Object { $_.ToString('yyyy-MM-dd HH:00') } |
                Select-Object Name, Count
        })

    Security = @('Keep unknown values separate',
        'A missing reading is different from a disabled setting. Always check for a null value before testing true or false. This example uses three practice values.',
        'Inventory', 'Get-InventorySecurity', {
            ## Try each possible outcome.
            foreach ($enabled in @($true, $false, $null)) {
                if ($null -eq $enabled) { 'Unavailable' }
                elseif ($enabled) { 'Enabled' }
                else { 'Disabled' }
            }
        })

    Protection = @('Inspect Defender status',
        'The Defender provider reports its own state. A different security provider may also be installed. Check Windows Security for the active provider on your PC.',
        'NetworkDefense', 'Get-ProtectionRows', {
            ## Read Microsoft Defender status when available.
            $status = Get-MpComputerStatus

            ## Select the fields that describe protection and updates.
            $status | Select-Object AntivirusEnabled, RealTimeProtectionEnabled,
                AntivirusSignatureLastUpdated
        })

    Updates = @('Review installed hotfixes',
        'Get-HotFix reports the installed hotfixes Windows exposes locally. A descending date sort places recently installed records first. Windows Update has the broader update history.',
        'Inventory', 'Get-InventoryUpdates', {
            ## Ask for the five most recently dated local hotfixes.
            Get-HotFix |
                Sort-Object InstalledOn -Descending |
                Select-Object -First 5 -Property HotFixID, InstalledOn
        })

    Events = @('Read recent system event levels',
        'Limiting a request avoids loading an entire log. Grouping by severity gives a quick summary before you open individual messages.',
        'Inventory', 'Get-InventoryEvents', {
            ## Limit the query to the most recent 100 system events.
            $events = Get-WinEvent -LogName System -MaxEvents 100

            ## Count how often each level appears.
            $events | Group-Object LevelDisplayName | Select-Object Name, Count
        })

    Tools = @('Build a small directory of tools',
        'A hashtable maps labels to values. The ordered keyword preserves the order you write. Pulse uses known destinations for its Windows tool buttons.',
        'Navigation', 'Open-SystemTool', {
            ## Match two labels to their application names.
            $tools = [ordered] @{
                'Task Manager' = 'Taskmgr.exe'
                'System Information' = 'msinfo32.exe'
            }

            ## Look up a value without opening the tool.
            $tools['Task Manager']
        })

    Settings = @('Store preferences in a hashtable',
        'A hashtable stores related settings under names. ConvertTo-Json turns a small object into readable text. Here the text goes to the screen without saving a file.',
        'Preferences', '', {
            ## These are practice settings in memory.
            $options = @{
                Theme = 'Midnight'
                Seconds = 2
            }

            ## Read one property, then show the whole object as JSON.
            $options.Theme
            $options | ConvertTo-Json
        })
}

function New-LessonWindow {
    param ($View)

    $lesson = $pulseLessons[$View]
    if (!$lesson) { throw 'No lesson is available for this page.' }
    $dialog = Import-Layout 'Learn'
    $dialog.Resources.MergedDictionaries.Add($window.Resources)
    $dialog.FindName('Page').Text = $pages[$View][0].ToUpperInvariant()
    $dialog.FindName('Topic').Text = $lesson[0]
    $dialog.FindName('Guide').Text = $lesson[1]
    $dialog.FindName('FileName').Text = "lib\$($lesson[2]).ps1"
    $example = $lesson[4].ToString() -replace '(?m)^            ', ''
    $dialog.FindName('Example').Text = $example.Trim()
    $source = $dialog.FindName('Source')
    $source.Text = Get-Content -LiteralPath (Join-Path $appRoot $dialog.FindName('FileName').Text) -Raw
    $source.Tag = $lesson[3]
    $dialog.FindName('ExampleMode').Add_Click({
        $dialog.FindName('Example').Visibility = 'Visible'
        $dialog.FindName('Source').Visibility = 'Collapsed'
    })
    $dialog.FindName('SourceMode').Add_Click({
        $dialog.FindName('Example').Visibility = 'Collapsed'
        $code = $dialog.FindName('Source')
        $code.Visibility = 'Visible'
        $code.UpdateLayout()
        if ($code.Tag) {
            $location = $code.Text.IndexOf("function $($code.Tag) ")
            if ($location -ge 0) { $code.ScrollToLine($code.GetLineIndexFromCharacterIndex($location)) }
        }
    })
    $dialog.FindName('CopyExample').Add_Click({
        try {
            [Windows.Clipboard]::SetText($dialog.FindName('Example').Text)
            $this.Content = 'Copied'
        }
        catch { $dialog.FindName('Hint').Text = 'Clipboard unavailable. Select text to copy manually.' }
    })
    return $dialog
}

function Show-Lesson {
    param ($View)
    try {
        $dialog = New-LessonWindow $View
        $dialog.Owner = $window
        $dialog.Height = [math]::Min($dialog.Height, [Windows.SystemParameters]::WorkArea.Height - 20)
        $dialog.ShowDialog() | Out-Null
    }
    catch { Show-Notice 'The lesson could not be opened. Check that the Pulse files are available.' }
}
