## Exercise the selected drive archive using invented readings and a private
## temporary directory. No live drive is queried or modified.
& {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot '..\lib\History.ps1')
    $directory = Join-Path ([IO.Path]::GetTempPath()) ('pulse-drive-test-' + [guid]::NewGuid().ToString('N'))
    $folder = Join-Path $directory 'DriveHistory'
    $now = (Get-Date).AddMinutes(-2)
    function Example-DrivePoint {
        param ($When, $Drive, $GB, $Percent)
        [pscustomobject] @{ Timestamp = $When; WatchDrive = $Drive; WatchDriveFreeGB = $GB; WatchDriveFreePercent = $Percent }
    }
    try {
        Save-DriveHistoryPoint (Example-DrivePoint $now 'C:' $null 50) $directory
        if ([IO.Directory]::Exists($directory)) { throw 'A missing reading should not create an archive.' }
        Save-DriveHistoryPoint (Example-DrivePoint $now.AddDays(-8) 'C:' 60 60) $directory
        Save-DriveHistoryPoint (Example-DrivePoint $now.AddHours(-2) 'C:' 45 45) $directory
        Save-DriveHistoryPoint (Example-DrivePoint $now 'C:' 0 0) $directory
        Save-DriveHistoryPoint (Example-DrivePoint $now 'D:' 90 90) $directory
        $cMonth = @(Read-DriveHistoryPoints $directory 720 'C:')
        $cWeek = @(Read-DriveHistoryPoints $directory 168 'C:')
        $dMonth = @(Read-DriveHistoryPoints $directory 720 'D:')
        if ($cMonth.Count -ne 3 -or $cWeek.Count -ne 2 -or $dMonth.Count -ne 1 -or
            $cMonth[-1].DriveFreeGB -ne 0 -or $dMonth[0].DriveFreeGB -ne 90) {
            throw 'Drive selection, period, or zero values did not round-trip.'
        }
        ## Reusing a daily slot after a clock rollback must not erase newer data.
        $rejected = $false
        try { Save-DriveHistoryPoint (Example-DrivePoint $now.AddDays(-31) 'C:' 99 99) $directory }
        catch { $rejected = $true }
        if (!$rejected -or @(Read-DriveHistoryPoints $directory 720 'C:').Count -ne 3) {
            throw 'Clock rollback replaced newer drive history.'
        }
        $slot = [int] ($now.ToUniversalTime().Date.Ticks / [TimeSpan]::TicksPerDay) % 31
        $file = Join-Path $folder "pulse-drive-$slot.csv"
        [IO.File]::AppendAllText($file, "`r`ninvalid,C:,999,999`r`n")
        if (@(Read-DriveHistoryPoints $directory 720 'C:').Count -ne 3) { throw 'Malformed data entered the chart.' }

        ## The History page reads on a worker. Exercise that handoff rather
        ## than relying only on direct calls to the reader.
        . (Join-Path $PSScriptRoot '..\lib\Workers.ps1')
        $appRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
        $state = @{ Work = @{}; Workers = @{}; ArchivePending = $false; View = 'Archive'; DataPath = $directory }
        $ui = @{ Export = [pscustomobject] @{ IsEnabled = $false } }
        $SelfTest = $true
        function Show-Notice { param ($Message) throw $Message }
        function Write-PulseError { param ($Category, $Exception, $Directory, [switch] $Disabled) }
        try {
            Start-Work 'Archive' $archiveScript @($appRoot, $directory, 720, 'C:') 'Archive'
            $wait = [Diagnostics.Stopwatch]::StartNew()
            while ($state.Work.Archive -and $wait.Elapsed.TotalSeconds -lt 10) {
                Receive-Work 'Archive'
                Start-Sleep -Milliseconds 20
            }
            if ($state.Work.Archive -or @($state.DriveArchiveData).Count -ne 3 -or
                $state.DriveArchiveData[-1].DriveFreeGB -ne 0) { throw 'Background drive history did not reach the History page.' }
        }
        finally { Stop-Workers }

        ## Exercise the chart presentation on a changed drive and when
        ## retention is disabled, with invented readings only.
        Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
        . (Join-Path $appRoot 'lib\Charts.ps1')
        . (Join-Path $appRoot 'lib\Dashboard.ps1')
        $signals.DriveFreeGB = @('Free space', '#FFC478', ' GB')
        $canvas = [Windows.Controls.Canvas]::new()
        $canvas.Measure([Windows.Size]::new(400,180))
        $canvas.Arrange([Windows.Rect]::new(0,0,400,180))
        $canvas.UpdateLayout()
        $state = @{
            Work = @{}; ArchivePending = $false; ArchiveData = @(); ArchivePlots = @(); ArchiveHours = 720
            Settings = @{ Retain = $true; WatchDrive = 'D:' }
            ArchiveLabel = [Windows.Controls.TextBlock]::new(); DriveArchiveTitle = [Windows.Controls.TextBlock]::new()
            DriveArchiveNote = [Windows.Controls.TextBlock]::new(); DriveArchiveCanvas = $canvas
            DriveArchiveData = @(Read-DriveHistoryPoints $directory 720 'D:')
        }
        Update-ArchiveView
        if ($state.DriveArchiveTitle.Text -notmatch 'D:' -or $canvas.Tag.Samples[0].DriveFreeGB -ne 90) {
            throw 'History chart did not display the newly selected drive.'
        }
        $state.Settings.Retain = $false
        Update-ArchiveView
        if ($canvas.Tag -or $state.DriveArchiveNote.Text -notmatch 'off') { throw 'Disabled retention still displayed drive history.' }

        ## Verify the live sampling path does not write either archive when
        ## retention is off. No real telemetry or notifications are used.
        $SelfTest = $false
        $state = @{
            History = [Collections.Generic.List[object]]::new(); View = 'Overview'; Settings = @{ Retain = $false }
            Clock = [Diagnostics.Stopwatch]::StartNew(); NextSave = 0; DataPath = $directory
        }
        $ui = @{ Machine = [pscustomobject] @{ Text = '' }; Export = [pscustomobject] @{ IsEnabled = $false } }
        $liveViews = @('Overview')
        function Update-Summary { param ($Reading, $Leaders) }
        function Update-LiveStatus { }
        function Update-Hud { }
        function Add-PlanReading { param ($Reading) }
        function Update-Gaming { param ($Reading) }
        function Update-Thresholds { param ($Reading) }
        function Save-HistoryPoint { throw 'Retention-off attempted a history write.' }
        function Save-DriveHistoryPoint { throw 'Retention-off attempted a drive history write.' }
        Add-Reading ([pscustomobject] @{ Reading = (Example-DrivePoint $now 'D:' 90 90); Leaders = @() })
        'Drive history periods, selection, gaps, zero values, clock rollback and background handoff passed.'
    }
    finally {
        if ([IO.Directory]::Exists($folder)) {
            foreach ($file in [IO.Directory]::GetFiles($folder, 'pulse-drive-*.csv')) { [IO.File]::Delete($file) }
            [IO.Directory]::Delete($folder)
        }
        if ([IO.Directory]::Exists($directory)) { [IO.Directory]::Delete($directory) }
    }
}
