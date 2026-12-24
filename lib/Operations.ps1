## Processes, services, scheduled tasks and power plans on this PC
##
## Get-OperationRows takes a snapshot. It never changes the computer.
## Invoke-LocalOperation handles a single selection after the user confirms.
## Windows still checks the caller's permissions for every operation.

function Get-ServiceControls {
    param ($Service)

    ## Keep the controls deliberately narrow. Windows and third-party security
    ## services can have unexpected names, so an exclusion list is unreliable.
    ## Use the Services console for anything outside these optional services.
    $optionalServices = @(
        'Audiosrv'       ## Windows Audio
        'bthserv'        ## Bluetooth Support Service
        'BTAGService'    ## Bluetooth Audio Gateway
        'Fax'
        'MapsBroker'     ## Downloaded Maps Manager
        'PhoneSvc'
        'Spooler'        ## Print Spooler
        'stisvc'         ## Windows Image Acquisition (scanners and cameras)
        'Themes'
        'WMPNetworkSvc'  ## Media sharing
        'WSearch'        ## Windows Search
    )

    ## Don't stop a service if its startup setting could prevent a restart.
    if ($Service.Name -notin $optionalServices -or $Service.StartMode -notin 'Manual', 'Auto') {
        return 'Read only'
    }
    if ($Service.State -eq 'Stopped') { return 'Start' }
    if ($Service.State -eq 'Running' -and $Service.AcceptStop) { return 'Stop / Restart' }
    return 'Read only'
}

function Get-TaskControls {
    param ($Task, [string[]] $UserNames)

    ## A task can run as another account or with elevated permissions. Only
    ## offer controls for visible, limited tasks authored by the signed-in user
    ## and set to run interactively as that same user.
    if ($Task.TaskPath -match '^\\(Microsoft|Windows)\\' -or
        $Task.Settings.Hidden -or
        $Task.Author -notin $UserNames -or
        $Task.Principal.UserId -notin $UserNames -or
        $Task.Principal.RunLevel -ne 'Limited' -or
        $Task.Principal.LogonType -ne 'Interactive') {
        return 'Read only'
    }

    switch ($Task.State) {
        'Disabled' { return 'Enable' }
        'Ready' {
            if ($Task.Settings.AllowDemandStart) { return 'Run / Disable' }
            return 'Disable'
        }
        default { return 'Read only' }
    }
}

function Get-CurrentAccountNames {
    ## Windows may store an account as a short name, DOMAIN\name, or SID.
    ## Compare against the current identity without looking up remote accounts.
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $identity.Name
        $identity.User.Value
        ## An unqualified name could identify a different domain account.
        if ([Environment]::UserDomainName -eq [Environment]::MachineName) {
            [Environment]::UserName
        }
    }
    finally {
        $identity.Dispose()
    }
}

function Get-OperationRows {
    param (
        [Parameter(Mandatory)]
        [ValidateSet('Processes', 'Services', 'Tasks')]
        [string] $View
    )

    ## A failed query should display its error instead of an empty table.
    $ErrorActionPreference = 'Stop'

    switch ($View) {
        'Processes' {
            foreach ($app in (Get-Process | Sort-Object WorkingSet64 -Descending)) {
                ## Protected processes may hide individual properties. Leave
                ## those cells blank while keeping the rest of the row useful.
                $started = try { $app.StartTime } catch { $null }
                $path = try { $app.Path } catch { $null }
                ## CPU time is accumulated work on every core since startup.
                ## It differs from the dashboard's live CPU percentage.
                $cpu = try { $app.TotalProcessorTime } catch { $null }
                $cpuSeconds = if ($null -ne $cpu) { [math]::Round($cpu.TotalSeconds, 2) }
                $startText = if ($started) { $started.ToString('yyyy-MM-dd HH:mm:ss') }
                $startTicks = if ($started) { $started.ToUniversalTime().Ticks }

                try {
                    [pscustomobject] @{
                        Name           = $app.ProcessName
                        PID            = $app.Id
                        'Memory (MB)'  = [math]::Round($app.WorkingSet64 / 1MB, 1)
                        'CPU time (s)' = $cpuSeconds
                        Threads        = $app.Threads.Count
                        Handles        = $app.HandleCount
                        Started        = $startText
                        Path           = $path

                        ## Windows reuses process IDs. Retain the original
                        ## start time at full precision for the close check.
                        _StartTicks    = $startTicks
                    }
                }
                finally {
                    $app.Dispose()
                }
            }
        }

        'Services' {
            ## Win32_Service includes descriptions and startup modes in both
            ## Windows PowerShell 5.1 and the newer PowerShell editions.
            $services = Get-CimInstance -ClassName Win32_Service
            foreach ($service in ($services | Sort-Object Name)) {
                $startup = $service.StartMode
                if ($startup -eq 'Auto' -and $service.DelayedAutoStart) {
                    $startup = 'Auto (delayed)'
                }

                [pscustomobject] @{
                    Name           = $service.Name
                    'Display name' = $service.DisplayName
                    Status         = $service.State
                    Startup        = $startup
                    Controls       = Get-ServiceControls -Service $service
                    Description    = $service.Description
                }
            }
        }

        'Tasks' {
            $userNames = @(Get-CurrentAccountNames)
            $tasks = Get-ScheduledTask
            foreach ($task in ($tasks | Sort-Object TaskName, TaskPath)) {
                [pscustomobject] @{
                    Name        = $task.TaskName
                    State       = [string] $task.State
                    Path        = $task.TaskPath
                    Author      = $task.Author
                    Controls    = Get-TaskControls -Task $task -UserNames $userNames
                    Description = $task.Description
                }
            }
        }
    }
}

function Set-ExistingPowerPlan {
    param (
        [Parameter(Mandatory)]
        [guid] $PlanId,
        [switch] $Confirmed
    )

    if (-not $Confirmed) { throw 'Confirm the power plan change first.' }

    ## Keep the Windows command in a small function so the tests can replace
    ## it. Only a typed plan identifier reaches powercfg, never a display name.
    $utility = Join-Path ([Environment]::SystemDirectory) 'powercfg.exe'
    $identifier = $PlanId.ToString('D')
    & $utility /SETACTIVE $identifier | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw 'Windows could not activate this plan. Check Power Options and your permissions.'
    }
}

function Invoke-LocalOperation {
    param (
        [Parameter(Mandatory)]
        [ValidateSet('CloseWindow', 'StartService', 'StopService', 'RestartService',
                     'RunTask', 'EnableTask', 'DisableTask', 'ActivatePlan')]
        [string] $Action,

        [Parameter(Mandatory)]
        [pscustomobject] $Row,

        [switch] $Confirmed
    )

    if (-not $Confirmed) {
        throw 'Select a row and confirm the requested action first.'
    }

    ## Recheck all permissions and state using fresh objects from Windows.
    ## Displayed text (including the Controls column) is never authorization.
    $ErrorActionPreference = 'Stop'

    if ($Action -eq 'ActivatePlan') {
        ## The Power table also includes battery and power source information.
        ## Accept only an available plan with a name and a complete Windows ID.
        if ($Row.Category -cne 'Power plan' -or $Row.Status -cne 'Available' -or
            $Row.Item -isnot [string] -or [string]::IsNullOrWhiteSpace($Row.Item)) {
            throw 'Select an available power plan first.'
        }
        if ($Row.Details -isnot [string] -or
            $Row.Details -notmatch '\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z' -or
            [guid] $Row.Details -eq [guid]::Empty) {
            throw 'Invalid power plan ID. Refresh and select a listed plan.'
        }

        ## Re-read the inventory in case a plan was renamed, removed or
        ## activated in Windows while the confirmation dialog was open.
        $plans = @(Get-InventoryPower | Where-Object {
            $_.Category -ceq 'Power plan' -and
            [string]::Equals($_.Details, $Row.Details, [StringComparison]::OrdinalIgnoreCase)
        })
        if ($plans.Count -ne 1 -or $plans[0].Status -cne 'Available' -or
            -not [string]::Equals($plans[0].Item, $Row.Item)) {
            throw 'The power plan is no longer available as shown. Refresh and check the selection.'
        }

        Set-ExistingPowerPlan -PlanId ([guid] $plans[0].Details) -Confirmed
        return "Activated power plan '$($plans[0].Item)'."
    }

    $name = [string] $Row.Name
    if ([string]::IsNullOrWhiteSpace($name)) { throw 'Choose a named item first.' }

    if ($Action -eq 'CloseWindow') {
        ## $PID is the dashboard itself. Use a different variable for the target.
        $targetId = [int] $Row.PID
        if ($targetId -le 0 -or $targetId -eq $PID -or -not $Row._StartTicks -or
            -not $Row.Path -or $name -in 'explorer', 'ShellExperienceHost', 'StartMenuExperienceHost') {
            throw 'Select a different desktop application with a visible path and start time.'
        }

        $app = Get-Process -Id $targetId
        try {
            if ($app.ProcessName -ne $name -or $app.Path -ne $Row.Path -or
                $app.StartTime.ToUniversalTime().Ticks -ne $Row._StartTicks) {
                throw 'The selected process has changed. Refresh and check the selection.'
            }

            $session = (Get-Process -Id $PID).SessionId
            if ($app.SessionId -ne $session -or $app.MainWindowHandle -eq [IntPtr]::Zero) {
                throw 'Only applications with a main window in this session can be closed.'
            }

            ## Only a typed integer enters the query. Verify the owner even if
            ## this dashboard was launched with administrator permissions.
            $instance = Get-CimInstance Win32_Process -Filter "ProcessId = $targetId"
            $owner = Invoke-CimMethod -InputObject $instance -MethodName GetOwnerSid
            if ($owner.ReturnValue -ne 0 -or $owner.Sid -notin @(Get-CurrentAccountNames)) {
                throw 'You can only close your own applications.'
            }

            ## Request the usual window close so that an editor can prompt
            ## to save work. Never terminate an unresponsive process by force.
            if ($app.HasExited -or -not $app.CloseMainWindow()) {
                throw 'The window could not accept a close request. Check the application.'
            }
            return "Asked $name (PID $targetId) to close. Check for a save prompt."
        }
        finally {
            $app.Dispose()
        }
    }

    if ($Action -in 'StartService', 'StopService', 'RestartService') {
        ## Compare names literally. The selected row never supplies a query,
        ## wildcard pattern or command. Work with just one verified service.
        $matchesFound = @(Get-CimInstance Win32_Service | Where-Object { [string]::Equals($_.Name, $name) })
        if ($matchesFound.Count -ne 1) { throw 'Refresh and select one existing service.' }
        $current = $matchesFound[0]
        $controls = Get-ServiceControls -Service $current
        if ($controls -eq 'Read only') { throw 'This service is read only here. Check Services for details.' }
        if ($Row.Status -ne $current.State -or $Row.'Display name' -ne $current.DisplayName) {
            throw 'The service has changed. Refresh and check its status.'
        }

        $service = Get-Service -Name $current.Name
        if ($Action -eq 'StartService') {
            if ($controls -ne 'Start' -or $service.Status -ne 'Stopped') {
                throw 'Start requires a stopped service. Refresh and try again.'
            }
            Start-Service -InputObject $service -Confirm:$false
            return "Started $name."
        }

        if ($controls -ne 'Stop / Restart' -or $service.Status -ne 'Running' -or -not $service.CanStop) {
            throw 'Only a running service that accepts stop requests can be stopped or restarted.'
        }
        if ($service.DependentServices | Where-Object { $_.Status -ne 'Stopped' }) {
            throw 'Other active services depend on this service. No action was taken.'
        }

        if ($Action -eq 'StopService') {
            Stop-Service -InputObject $service -Confirm:$false
            return "Stopped $name."
        }
        Restart-Service -InputObject $service -Confirm:$false
        return "Restarted $name."
    }

    ## Different folders can contain tasks with the same name. Match both
    ## values exactly and pass the resulting local object to Task Scheduler.
    $matchesFound = @(Get-ScheduledTask | Where-Object {
        [string]::Equals($_.TaskPath, $Row.Path) -and [string]::Equals($_.TaskName, $name)
    })
    if ($matchesFound.Count -ne 1) { throw 'Refresh and select one existing task.' }
    $task = $matchesFound[0]
    $controls = Get-TaskControls -Task $task -UserNames @(Get-CurrentAccountNames)
    if ($controls -eq 'Read only') {
        throw 'Only your own limited, interactive tasks in Ready or Disabled state can be managed here.'
    }
    if ($Row.State -ne [string] $task.State -or $Row.Author -ne $task.Author) {
        throw 'The task has changed. Refresh and check its status.'
    }

    switch ($Action) {
        'RunTask' {
            if ($controls -ne 'Run / Disable') { throw 'This task cannot run on demand.' }
            Start-ScheduledTask -InputObject $task
            return "Requested a run of $name."
        }
        'EnableTask' {
            if ($controls -ne 'Enable') { throw 'Select a disabled task to enable.' }
            Enable-ScheduledTask -InputObject $task | Out-Null
            return "Enabled $name."
        }
        'DisableTask' {
            if ($controls -notin 'Run / Disable', 'Disable') { throw 'Select a ready task to disable.' }
            Disable-ScheduledTask -InputObject $task | Out-Null
            return "Disabled $name."
        }
    }
}
