## Run with .\tests\Operations.Tests.ps1 from the project folder.
## Everything here uses in-memory examples. No administrator rights, test
## framework, real processes, scheduled tasks or service changes are needed.

## The extra scope keeps our pretend Windows commands inside this test,
## even if someone dot-sources the file into an interactive session.
& {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot '..\lib\Operations.ps1')

    ## These objects play the part of Windows. The dashboard takes a snapshot,
    ## then the tests can change a property to simulate a stale selection.
    $sampleService = [pscustomobject] @{
        Name              = 'Spooler'
        DisplayName       = 'Example printer service'
        State             = 'Running'
        Status            = 'Running'
        StartMode         = 'Manual'
        AcceptStop        = $true
        CanStop           = $true
        DependentServices = @()
        Description       = 'Test service'
    }

    $sampleTask = [pscustomobject] @{
        TaskPath    = '\Examples\'
        TaskName    = 'Example task'
        State       = 'Ready'
        Author      = 'EXAMPLE\Learner'
        Description = 'Test task'
        Principal   = [pscustomobject] @{
            UserId    = 'EXAMPLE\Learner'
            RunLevel  = 'Limited'
            LogonType = 'Interactive'
        }
        Settings    = [pscustomobject] @{ Hidden = $false; AllowDemandStart = $true }
    }

    $sampleApp = [pscustomobject] @{
        ProcessName        = 'Example editor'
        Id                 = 2147483647
        Path               = 'C:\Example\Editor.exe'
        StartTime          = [datetime] '2025-01-02T03:04:05Z'
        MainWindowHandle   = [IntPtr] 1
        SessionId          = 1
        HasExited          = $false
        TotalProcessorTime = [timespan]::FromSeconds(30)
        WorkingSet64       = 32MB
        Threads            = @(1, 2)
        HandleCount        = 24
    }
    $sampleOwner = [pscustomobject] @{ ReturnValue = 0; Sid = 'S-1-5-21-1234-1' }

    $samplePlan = [pscustomobject] @{
        Category = 'Power plan'
        Item     = 'Example plan'
        Details  = '01234567-89ab-4def-8123-456789abcdef'
        Status   = 'Available'
    }

    ## Each stand-in records a call instead of performing the real action.
    $calls = [System.Collections.Generic.List[string]]::new()
    $sampleApp | Add-Member ScriptMethod Dispose { }
    $sampleApp | Add-Member ScriptMethod CloseMainWindow {
        $calls.Add('CloseMainWindow')
        return $true
    }

    function Get-CurrentAccountNames { 'EXAMPLE\Learner'; 'S-1-5-21-1234-1' }
    function Get-Process {
        param ([int] $Id)
        if ($Id -eq $PID) { return [pscustomobject] @{ SessionId = 1 } }
        return $sampleApp
    }
    function Get-CimInstance {
        param ($ClassName, $Filter)
        if ($ClassName -eq 'Win32_Process') { return $sampleApp }
        if ($ClassName -eq 'Win32_Service') { return $sampleService }
        throw "Unexpected test query for $ClassName."
    }
    function Invoke-CimMethod      { $sampleOwner }
    function Get-Service           { $sampleService }
    function Get-ScheduledTask     { $sampleTask }
    function Start-Service         { $calls.Add('Start-Service') }
    function Stop-Service          { $calls.Add('Stop-Service') }
    function Restart-Service       { $calls.Add('Restart-Service') }
    function Start-ScheduledTask   { $calls.Add('Start-ScheduledTask') }
    function Enable-ScheduledTask  { $calls.Add('Enable-ScheduledTask') }
    function Disable-ScheduledTask { $calls.Add('Disable-ScheduledTask') }
    function Get-InventoryPower     { $samplePlan }
    function Set-ExistingPowerPlan {
        param ([guid] $PlanId, [switch] $Confirmed)
        if (-not $Confirmed) { throw 'Missing confirmation in the plan helper.' }
        $calls.Add("Set-ExistingPowerPlan $PlanId")
    }

    ## Check command resolution before testing any confirmed action.
    $standIns = @(
        'Get-Process', 'Get-CimInstance', 'Invoke-CimMethod', 'Get-CurrentAccountNames',
        'Get-Service', 'Start-Service', 'Stop-Service', 'Restart-Service',
        'Get-ScheduledTask', 'Start-ScheduledTask', 'Enable-ScheduledTask', 'Disable-ScheduledTask',
        'Get-InventoryPower', 'Set-ExistingPowerPlan'
    )
    foreach ($name in $standIns) {
        $command = Get-Command -Name $name
        if ($command.CommandType -ne 'Function' -or $command.ScriptBlock.File -ne $PSCommandPath) {
            throw "Stopped before testing. The stand-in for $name is missing."
        }
    }

    function Assert-BlockedOperation {
        param ($Action, $Row, $Reason, [switch] $WithoutConfirmation)

        $before = $calls.Count
        $message = $null
        try {
            Invoke-LocalOperation -Action $Action -Row $Row -Confirmed:(-not $WithoutConfirmation) | Out-Null
        }
        catch {
            $message = $_.Exception.Message
        }
        if ($calls.Count -ne $before -or $message -notlike "*$Reason*") {
            throw "Expected $Action to be blocked for '$Reason'. Received '$message'."
        }
    }

    function Assert-AllowedOperation {
        param ($Action, $Row, $ExpectedCall)

        $before = $calls.Count
        $result = @(Invoke-LocalOperation -Action $Action -Row $Row -Confirmed)
        if ($calls.Count -ne ($before + 1) -or $calls[-1] -ne $ExpectedCall -or $result.Count -ne 1) {
            throw "Expected $Action to call $ExpectedCall once and return one message."
        }
    }

    $appRow = Get-OperationRows -View Processes
    $serviceRow = Get-OperationRows -View Services
    $taskRow = Get-OperationRows -View Tasks
    $planRow = $samplePlan.PSObject.Copy()
    if ($calls.Count -ne 0) { throw 'Taking a snapshot requested an action.' }

    ## Even valid selections require confirmation.
    Assert-BlockedOperation CloseWindow $appRow 'confirm' -WithoutConfirmation
    Assert-BlockedOperation ActivatePlan $planRow 'confirm' -WithoutConfirmation
    foreach ($action in 'StartService', 'StopService', 'RestartService') {
        Assert-BlockedOperation $action $serviceRow 'confirm' -WithoutConfirmation
    }
    foreach ($action in 'RunTask', 'EnableTask', 'DisableTask') {
        Assert-BlockedOperation $action $taskRow 'confirm' -WithoutConfirmation
    }

    ## A different owner, session, window or start time must prevent closing.
    Assert-AllowedOperation CloseWindow $appRow 'CloseMainWindow'
    $sampleOwner.Sid = 'S-1-5-21-1234-2'
    Assert-BlockedOperation CloseWindow $appRow 'your own applications'
    $sampleOwner.Sid = 'S-1-5-21-1234-1'
    $sampleApp.SessionId = 2
    Assert-BlockedOperation CloseWindow $appRow 'main window'
    $sampleApp.SessionId = 1
    $sampleApp.MainWindowHandle = [IntPtr]::Zero
    Assert-BlockedOperation CloseWindow $appRow 'main window'
    $sampleApp.MainWindowHandle = [IntPtr] 1
    $sampleApp.StartTime = $sampleApp.StartTime.AddTicks(1)
    Assert-BlockedOperation CloseWindow $appRow 'process has changed'
    $appRow.PID = $PID
    Assert-BlockedOperation CloseWindow $appRow 'different desktop application'

    ## Services require an exact match, a suitable state and no active dependents.
    Assert-AllowedOperation StopService $serviceRow 'Stop-Service'
    Assert-AllowedOperation RestartService $serviceRow 'Restart-Service'
    Assert-BlockedOperation StartService $serviceRow 'stopped service'
    $sampleService.DependentServices = @([pscustomobject] @{ Status = 'Running' })
    Assert-BlockedOperation StopService $serviceRow 'depend'
    Assert-BlockedOperation RestartService $serviceRow 'depend'
    $sampleService.DependentServices = @()
    $sampleService.Status = $sampleService.State = 'Stopped'
    Assert-BlockedOperation StartService $serviceRow 'service has changed'
    $serviceRow = Get-OperationRows -View Services
    Assert-AllowedOperation StartService $serviceRow 'Start-Service'
    $sampleService.StartMode = 'Disabled'
    Assert-BlockedOperation StartService $serviceRow 'read only'
    $sampleService.StartMode = 'Manual'
    $sampleService.Name = $serviceRow.Name = 'ProtectedExample'
    Assert-BlockedOperation StartService $serviceRow 'read only'
    $serviceRow.Name = '*'
    Assert-BlockedOperation StartService $serviceRow 'one existing service'

    ## A task's folder and security settings matter as much as its name.
    Assert-AllowedOperation RunTask $taskRow 'Start-ScheduledTask'
    Assert-AllowedOperation DisableTask $taskRow 'Disable-ScheduledTask'
    $sampleTask.Settings.AllowDemandStart = $false
    Assert-BlockedOperation RunTask $taskRow 'cannot run on demand'
    $sampleTask.State = 'Disabled'
    Assert-BlockedOperation EnableTask $taskRow 'task has changed'
    $taskRow = Get-OperationRows -View Tasks
    Assert-AllowedOperation EnableTask $taskRow 'Enable-ScheduledTask'
    $sampleTask.Settings.Hidden = $true
    Assert-BlockedOperation EnableTask $taskRow 'only your own'
    $sampleTask.Settings.Hidden = $false
    $sampleTask.Principal.UserId = 'EXAMPLE\OtherUser'
    Assert-BlockedOperation EnableTask $taskRow 'only your own'
    $sampleTask.Principal.UserId = $sampleTask.Author
    $sampleTask.Principal.RunLevel = 'Highest'
    Assert-BlockedOperation EnableTask $taskRow 'only your own'
    $sampleTask.Principal.RunLevel = 'Limited'
    $sampleTask.TaskPath = '\Microsoft\Windows\'
    Assert-BlockedOperation EnableTask $taskRow 'one existing task'
    $taskRow.Path = $sampleTask.TaskPath
    Assert-BlockedOperation EnableTask $taskRow 'only your own'

    ## The plan ID must be a single complete GUID. The snapshot and the
    ## refreshed plan must still refer to the same available choice.
    Assert-AllowedOperation ActivatePlan $planRow "Set-ExistingPowerPlan $($samplePlan.Details)"
    $planRow.Category = 'Power source'
    Assert-BlockedOperation ActivatePlan $planRow 'select an available'
    $planRow.Category = 'Power plan'
    $planRow.Status = 'Active'
    Assert-BlockedOperation ActivatePlan $planRow 'select an available'
    $planRow.Status = 'Available'
    $invalidIds = @(
        'bad ID'
        '00000000-0000-0000-0000-000000000000'
        "$($samplePlan.Details) extra"
        ($samplePlan.Details + [char] 10)
    )
    foreach ($invalid in $invalidIds) {
        $planRow.Details = $invalid
        Assert-BlockedOperation ActivatePlan $planRow 'invalid power plan ID'
    }
    $planRow.Details = $samplePlan.Details
    $samplePlan.Status = 'Active'
    Assert-BlockedOperation ActivatePlan $planRow 'no longer available'
    $samplePlan.Status = 'Available'
    $samplePlan.Item = 'Changed name'
    Assert-BlockedOperation ActivatePlan $planRow 'no longer available'
    $samplePlan.Item = $planRow.Item
    $samplePlan.Details = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
    Assert-BlockedOperation ActivatePlan $planRow 'no longer available'

    'Passed all eight simulated actions and their safety checks. Windows was unchanged.'
}
