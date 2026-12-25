## A headless walkthrough of Gaming with synthetic counters only. File
## tests use a unique temporary directory and clean up each test file.
& {
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName WindowsBase, PresentationFramework, PresentationCore
    $appRoot = Split-Path $PSScriptRoot -Parent
    . "$appRoot\lib\Dashboard.ps1"
    . "$appRoot\lib\Charts.ps1"
    . "$appRoot\lib\Logging.ps1"
    . "$appRoot\lib\Gaming.ps1"

    $window = Import-Layout 'Shell'
    $window.Content = [Windows.Controls.Grid]::new()
    $ui = @{ Gaming = $window.Content }
    $state = @{
        View = 'Gaming'
        Range = 60
        Settings = @{ Interval = 2 }
        History = [Collections.Generic.List[object]]::new()
        DataPath = Join-Path ([IO.Path]::GetTempPath()) ('PulseTest-' + [guid]::NewGuid().ToString('N'))
    }
    function Show-Notice {
        param ([string] $Message)
        $state.Message = $Message
    }
    function Set-ExampleLayout {
        $ui.Gaming.Measure([Windows.Size]::new(1060, 810))
        $ui.Gaming.Arrange([Windows.Rect]::new(0, 0, 1060, 810))
        $ui.Gaming.UpdateLayout()
        $window.Dispatcher.Invoke([action] {}, [Windows.Threading.DispatcherPriority]::ContextIdle)
    }
    function Wait-ForRecording {
        $timer = [Diagnostics.Stopwatch]::StartNew()
        while ($state.Gaming.Loading -and $timer.Elapsed.TotalSeconds -lt 20) {
            Start-Sleep -Milliseconds 50
            Receive-GameRecording
        }
        if ($state.Gaming.Loading) { throw 'Recording read timed out.' }
    }
    function Invoke-GameClick {
        param ($Button)
        $Button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    }

    $SelfTest = $true
    Initialize-Gaming
    $game = $state.Gaming
    $controls = $game.Controls
    try {
        Set-ExampleLayout
        Show-Gaming
        Invoke-GameClick $controls.Record
        if ($game.Active) { throw 'SelfTest mode must not record.' }
        $SelfTest = $false
        $start = [datetime]::Now
        $controls.Title.Text = '=Example, "warm-up"'
        Invoke-GameClick $controls.Record
        if (!$game.Active) { throw "Could not start a test run. $($state.Message)" }
        for ($i = 0; $i -lt 10; $i++) {
            if ($i -eq 3) { Invoke-GameClick $controls.Mark }
            $point = [pscustomobject] @{
                Timestamp = $start.AddSeconds(2 * $i)
                CpuPercent = $i * 10
                GpuPercent = if ($i -lt 7) { 99.0 } else { 50.5 }
                MemoryPercent = 48
                VramUsedMB = 3072
                VramTotalMB = 8192
                GpuTemp = if ($i -ne 0) { 63.7 } else { $null }
                GpuWatts = 166.57
                GpuClockMHz = 1900
                ActivePlan = 'Balanced'
                DiskReadMBps = $i * 5.4
            }
            $state.History.Add($point)
            Update-Gaming $point
        }
        Invoke-GameClick $controls.Record
        Set-ExampleLayout
        $run = $game.Review
        if (!$run -or $run.Samples.Count -ne 10) { throw "Capture failed. $($state.Message)" }
        if ($run.Totals.GpuTemp.Count -ne 9 -or $run.Totals.CpuPercent.Sum -ne 450) { throw 'Counters were averaged incorrectly.' }
        if ($run.Totals.GameVram.Peak -ne 37.5) { throw 'VRAM percentage failed.' }
        if (!$controls.Clues.Text.Contains('render scale')) { throw 'GPU guidance missing.' }
        if (!$controls.Timeline.Children.Count) { throw 'Chart did not render.' }
        Invoke-GameClick $controls.NextMark
        if ($game.Cursor -ne 3) { throw 'Could not jump to the recorded mark.' }
        $controls.Baseline.SelectedIndex = 1
        Wait-ForRecording
        if (!$game.Baseline -or $game.Baseline.Samples.Count -ne 10) { throw "Comparison failed. $($state.Message)" }
        if (!$game.Baseline.Name.StartsWith("'=")) { throw 'The session name could be interpreted as a formula.' }
        if ($game.Baseline.Totals.GpuTemp.Count -ne 9) { throw 'A missing reading became zero.' }
        if ($game.Baseline.Totals.GpuPercent.Peak -ne 99.0) { throw 'Saved peak mismatch.' }
        $controls.Review.SelectedIndex = 0
        Set-GameTargets
        if (!$controls.Target.Items.Count) { throw 'The process list is empty.' }
        $controls.Title.Text = 'Different plan'
        Invoke-GameClick $controls.Record
        if (!$game.Active) { throw 'Second recording failed.' }
        $state.View = 'Other'
        $point.ActivePlan = 'High performance'
        Update-Gaming $point
        Invoke-GameClick $controls.Record
        $state.View = 'Gaming'
        Show-Gaming
        if ($game.Review.Samples.Count -ne 1) { throw 'Background capture failed.' }
        if ($controls.Plans.Text -notlike '*High performance*Balanced*') { throw 'Power plan comparison missing.' }
        ## Timed sessions finish on the UI tick even if sampling is paused.
        $controls.Duration.SelectedIndex = 1
        $controls.Review.SelectedIndex = 0
        Invoke-GameClick $controls.Record
        if (!$game.Active.Elapsed -or $game.Active.DurationMinutes -ne 5) { throw 'Timed capture was not scheduled.' }
        Update-Gaming $point
        $game.Active.DurationMinutes = 0
        $state.Paused = $true
        Update-GameDeadline
        $state.Paused = $false
        if ($game.Active -or !$game.Review -or $game.Review.Samples.Count -ne 1) { throw 'Timed capture did not stop and save while paused.' }
        $controls.Duration.SelectedIndex = 0
        $controls.Review.SelectedIndex = 0
        $controls.Review.SelectedIndex = 1
        Wait-ForRecording
        if (!$game.Review) { throw "Saved report not loaded. $($state.Message)" }
        foreach ($key in $gameTraces.Keys) {
            $controls.Trace.SelectedItem = $key
            Set-ExampleLayout
            if (!$controls.Timeline.Children.Count) { throw "Trace $key did not render." }
        }
        ## A failed file write should stop capture without exposing the path
        ## or the underlying exception message in the visible notice or log.
        $controls.Review.SelectedIndex = 0
        Invoke-GameClick $controls.Record
        if (!$game.Active) { throw 'Could not start the error-handling fixture.' }
        $privateMarker = 'private-recording-path'
        $game.Active.Path = $game.Directory + '\' + $privateMarker + [char]0 + '.csv'
        Update-Gaming $point
        if ($game.Active -or $state.Message -match $privateMarker -or $state.Message -notmatch 'Recording stopped') {
            throw 'Recording failure was not handled safely.'
        }
        $errorLog = Join-Path $state.DataPath 'errors.log'
        if (!(Test-Path -LiteralPath $errorLog) -or [IO.File]::ReadAllText($errorLog).Contains($privateMarker)) {
            throw 'Recording error logging is missing or exposed a path.'
        }
        'Gaming capture, review, marker, comparison and chart tests passed.'
    }
    finally {
        Stop-Gaming
        if (Test-Path -LiteralPath $game.Directory) {
            foreach ($testFile in Get-ChildItem -LiteralPath $game.Directory -File -Filter 'game-*.csv') {
                Remove-Item -LiteralPath $testFile.FullName
            }
            [IO.Directory]::Delete($game.Directory)
            $errorLog = Join-Path $state.DataPath 'errors.log'
            if ([IO.File]::Exists($errorLog)) { [IO.File]::Delete($errorLog) }
            [IO.Directory]::Delete($state.DataPath)
        }
    }
}
