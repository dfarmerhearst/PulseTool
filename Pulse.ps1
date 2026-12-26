#Requires -Version 5.1
<#
    Pulse | A local Windows system console written in PowerShell

    Double-click Start Pulse.cmd, or run .\Pulse.ps1 from a PowerShell prompt.
    Use .\Pulse.ps1 -SelfTest to exercise the read-only paths without a window.
#>
[CmdletBinding()]
param (
    [switch] $SelfTest,
    [string] $PreviewDirectory
)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Pulse uses Windows desktop APIs. Run it on Windows.' }
if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    throw 'WPF needs a single-threaded apartment. Start Pulse.cmd sets that option for you.'
}
if ($SelfTest -and $PreviewDirectory -and !(Test-Path -LiteralPath $PreviewDirectory -PathType Container)) {
    throw 'Choose an existing directory for screenshots.'
}

## UI scheduling and window sizing values are kept together so their units
## and purpose are clear when adjusting responsiveness on smaller displays.
$filterDelayMilliseconds = 160
$uiTimerMilliseconds = 120
$workAreaMargin = 30
$compactWorkAreaWidth = 1010
$compactWorkAreaHeight = 680

## 1. Load the desktop toolkit and our own helper functions.
## Dot-sourcing (the dot followed by a space) makes the functions in each
## file available here. PSScriptRoot is the folder containing this script.
Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
$appRoot = $PSScriptRoot
. "$appRoot\lib\Logging.ps1"
. "$appRoot\lib\Charts.ps1"
. "$appRoot\lib\Dashboard.ps1"
. "$appRoot\lib\Navigation.ps1"
. "$appRoot\lib\Breakdown.ps1"
. "$appRoot\lib\Tables.ps1"
. "$appRoot\lib\Workers.ps1"
. "$appRoot\lib\Preferences.ps1"
. "$appRoot\lib\Alerts.ps1"
. "$appRoot\lib\Sensors.ps1"
. "$appRoot\lib\History.ps1"
. "$appRoot\lib\Gaming.ps1"
. "$appRoot\lib\NetworkDefense.ps1"
. "$appRoot\lib\NetworkSettings.ps1"
. "$appRoot\lib\SavedTargets.ps1"
. "$appRoot\lib\Support.ps1"
. "$appRoot\lib\WorkstationProfile.ps1"
. "$appRoot\lib\ExpectedApps.ps1"
. "$appRoot\lib\Comparison.ps1"
. "$appRoot\lib\Maintenance.ps1"
. "$appRoot\lib\Learn.ps1"
. "$appRoot\lib\PortableAI.ps1"
. "$appRoot\lib\Assistant.ps1"

## 2. Keep shared values together. A hashtable lets event handlers update
## one piece of the application without creating lots of global variables.
$state = @{
    View         = 'Overview'
    Menu         = @{}
    Cards        = @{}
    Plots        = @()
    History      = [Collections.Generic.List[object]]::new()
    Rows         = @()
    Columns      = @()
    Work         = @{}
    Workers      = @{}
    Clock        = [Diagnostics.Stopwatch]::StartNew()
    NextSample   = 0
    Paused       = $false
    SingleSample = $false
    Redraw       = $false
    DataPath     = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'PulseConsole'
}
Read-Preferences
if (!$SelfTest) {
    try { $state.WorkstationProfile = Read-WorkstationProfile $state.DataPath }
    catch {
        Write-PulseError -Category Startup -Exception $_.Exception -Directory $state.DataPath
        $state.StartupNotice = 'The workstation profile could not be read.'
    }
}

## 3. Read the window layout and index each named control. For example,
## $ui.Refresh is the refresh button in ui\Shell.xaml.
try { $window = Import-Layout 'Shell' }
catch {
    Write-PulseError -Category Startup -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
    throw 'Could not load the Pulse window layout. Check that the app files are present and readable.'
}
$ui = @{}
$layout = Get-Content -LiteralPath "$appRoot\ui\Shell.xaml" -Raw
foreach ($match in [regex]::Matches($layout, 'x:Name="(\w+)"')) {
    $name = $match.Groups[1].Value
    $control = $window.FindName($name)
    if ($control) { $ui[$name] = $control }
}

## Show a message in the window's notice banner. Returns no value.
function Show-Notice {
    param ([string] $Message)

    $ui.NoticeText.Text = $Message
    $ui.NoticeText.ToolTip = $Message
    $ui.Notice.Visibility = 'Visible'
}

## Request a fresh sample or reload the current snapshot. Returns no value.
function Request-Refresh {
    if ($state.View -in $liveViews) {
        ## While paused, F5 takes a single fresh measurement.
        if ($state.Paused) { $state.ResetRates = $true }
        $state.SingleSample = $true
    }
    elseif ($state.View -eq 'Archive') { Request-Archive }
    elseif ($pages[$state.View].Count -gt 2) { Request-Table }
}

## Pause or resume sampling and update the related controls. Returns no value.
function Switch-Monitoring {
    $state.Paused = !$state.Paused
    if ($state.Connectivity) {
        if ($state.Paused) { Add-ConnectionEvent 'Monitoring paused; connection status will not be observed.' }
        else { Add-ConnectionEvent 'Monitoring resumed; waiting for the next Windows status.' }
        $state.Connectivity.LastObservedStatus = $null
    }
    $state.HighSince = $state.LastPower = $null
    if ($state.Paused) {
        $ui.PauseText.Text = 'Resume'
        $ui.PauseIcon.Text = [char] 0xE768
        $state.SingleSample = $false
        if ($state.Work.Sample) { $state.Work.Sample.Discard = $true }
    }
    else {
        $ui.PauseText.Text = 'Pause'
        $ui.PauseIcon.Text = [char] 0xE769
        $state.ResetRates = $true
        $state.NextSample = 0
    }
    Update-LiveStatus
    Update-Hud
}

## 4. Build the pages, then connect buttons, keyboard shortcuts and resizing.
Initialize-Navigation
Initialize-Dashboard
$ui.Machine.Text = "$env:COMPUTERNAME    /    Windows"
$ui.Minimize.Add_Click({ $window.WindowState = 'Minimized' })
$ui.Maximize.Add_Click({
    $window.WindowState = if ($window.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' }
})
$ui.ExitApp.Add_Click({ $window.Close() })
$window.Add_StateChanged({
    if ($window.WindowState -eq 'Minimized' -and $state.Settings.TrayMinimize -and $state.Tray) {
        $window.ShowInTaskbar = $false
    }
    if ($window.WindowState -eq 'Maximized') {
        $ui.Maximize.Content = [char] 0xE923
        $ui.WindowEdge.Margin = [Windows.SystemParameters]::WindowResizeBorderThickness
    }
    else {
        $ui.Maximize.Content = [char] 0xE922
        $ui.WindowEdge.Margin = '0'
    }
})
$window.Add_Closing({
    param ($sender, $eventArgs)
    if ($state.Work.Operation -or (Test-MaintenanceBusy)) {
        $eventArgs.Cancel = $true
        Show-Notice 'Please wait for the requested Windows operation to finish before closing.'
    }
})
$ui.Dismiss.Add_Click({ $ui.Notice.Visibility = 'Collapsed' })
$ui.Learn.Add_Click({ Show-Lesson $state.View })
$ui.SupportSnapshot.Add_Click({ Show-SupportSnapshot })
$ui.AssistantButton.Add_Click({ Show-PulseAssistant })
$ui.ExpectedApps.Add_Click({ Show-ExpectedApps })
$ui.HudButton.Add_Click({ Switch-Hud })
$ui.FullButton.Add_Click({ Switch-FullScreen })
$ui.TrayButton.Add_Click({
    if ($state.Tray) {
        $window.ShowInTaskbar = $false
        $window.WindowState = 'Minimized'
    }
})
$ui.Export.Add_Click({ Export-Report })
$ui.Refresh.Add_Click({ Request-Refresh })
$ui.Pause.Add_Click({ Switch-Monitoring })
$ui.Table.Add_SelectionChanged({ Show-Selection })
$ui.Search.Add_TextChanged({
    $ui.SearchHint.Visibility = if ($ui.Search.Text) { 'Collapsed' } else { 'Visible' }
    ## Wait for a brief break in typing before filtering a long table.
    if ($state.Rows.Count) { $state.FilterAfter = $state.Clock.ElapsedMilliseconds + $filterDelayMilliseconds }
})
$window.Add_PreviewKeyDown({
    param ($sender, $eventArgs)
    if ($eventArgs.Key -eq 'F11' -or ($eventArgs.Key -eq 'Escape' -and $state.Full)) {
        Switch-FullScreen
        $eventArgs.Handled = $true
        return
    }
    if ([Windows.Input.Keyboard]::Modifiers -eq 'Control') {
        if ($eventArgs.Key -eq 'K') {
            if ($state.Full) { Switch-FullScreen }
            $ui.MenuSearch.Focus() | Out-Null
            $ui.MenuSearch.SelectAll()
            $eventArgs.Handled = $true
            return
        }
        if ($eventArgs.Key -eq 'M') { Switch-Hud; $eventArgs.Handled = $true; return }
    }
    if ($ui.MenuSearch.IsKeyboardFocused) { return }
    if ($eventArgs.Key -eq 'F5') {
        Request-Refresh
        $eventArgs.Handled = $true
    }
    if ($ui.Inventory.Visibility -ne 'Visible') { return }
    if ($eventArgs.Key -eq 'F' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control') {
        $ui.Search.Focus() | Out-Null
        $ui.Search.SelectAll()
        $eventArgs.Handled = $true
    }
    if ($eventArgs.Key -eq 'Escape') { $ui.Search.Clear() }
})
$window.Add_SizeChanged({ Set-DashboardSize })
$ui.Leaders.Add_SizeChanged({ Set-DashboardSize })
$ui.Inventory.Add_SizeChanged({ Set-BreakdownSize })
$ui.Overview.Add_SizeChanged({ $state.Redraw = $true })
$ui.Performance.Add_SizeChanged({ $state.Redraw = $true })

## 5. A standard account can use the dashboard. Elevation is optional and
## explicitly starts a separate process through the Windows UAC prompt.
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
try {
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
finally { $identity.Dispose() }
if ($isAdmin) {
    $ui.AccessLevel.Text = 'Administrator'
    $ui.AccessHint.Text = 'Elevated session'
    $ui.Elevate.IsHitTestVisible = $false
    $ui.Elevate.Focusable = $false
}
else {
    $ui.Elevate.Add_Click({
        try {
            $shell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
            $arguments = '-NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -File "' + $appRoot + '\Pulse.ps1"'
            Start-Process -FilePath $shell -ArgumentList $arguments -Verb RunAs -WindowStyle Hidden
        }
        catch {
            Write-PulseError -Category Operation -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
            Show-Notice 'The administrator window did not open. Check the Windows permission prompt and try again.'
        }
    })
}

## 6. WPF dispatches clicks and timer events on a single UI thread.
## The short timer checks for completed work. The actual counters run
## roughly every two seconds in their own background PowerShell session.
Initialize-Alerts
Initialize-Preferences
Initialize-Archive
Initialize-Sensors
Initialize-Gaming
Initialize-Connectivity
Initialize-Maintenance
Set-Preferences
Show-Page 'Overview'
if ($state.StartupNotice) { Show-Notice $state.StartupNotice }
$timer = [Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromMilliseconds($uiTimerMilliseconds)
$timer.Add_Tick({
    try { Update-Console }
    catch {
        Write-PulseError -Category Interface -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
        Show-Notice 'Unable to update the window. Try refreshing or restarting Pulse.'
    }
})

try {
    if ($SelfTest) {
        . "$appRoot\tests\Smoke.ps1"
        Invoke-PulseSelfTest
    }
    else {
        try { Initialize-Desktop }
        catch {
            Write-PulseError -Category Startup -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
            Show-Notice 'Tray integration is unavailable. Pulse can still run in a window.'
        }
        $area = [Windows.SystemParameters]::WorkArea
        $window.Width = [math]::Max($window.MinWidth, [math]::Min($window.Width, $area.Width - $workAreaMargin))
        $window.Height = [math]::Max($window.MinHeight, [math]::Min($window.Height, $area.Height - $workAreaMargin))
        if ($area.Width -lt $compactWorkAreaWidth -or $area.Height -lt $compactWorkAreaHeight) { $window.WindowState = 'Maximized' }
        $timer.Start()
        $window.ShowDialog() | Out-Null
    }
}
finally {
    $timer.Stop()
    if (!(Stop-PulseAssistantPortable) -and !$SelfTest) {
        [void] [Windows.MessageBox]::Show('Pulse could not stop its local AI process. Close it in Task Manager if it is still running.', 'Pulse AI assistant', 'OK', 'Warning')
    }
    if ($state.Hud) { $state.Hud.Close() }
    if ($state.Tray) {
        $state.Tray.Visible = $false
        $state.Tray.ContextMenuStrip.Dispose()
        $state.Tray.Dispose()
    }
    Stop-Connectivity
    Stop-Gaming
    Stop-Maintenance
    Stop-Workers
}
