## Check daily slot rotation using invented readings in a test-owned folder.
& {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot '..\lib\History.ps1')
    $directory = Join-Path ([IO.Path]::GetTempPath()) ('pulse-history-rotation-' + [guid]::NewGuid().ToString('N'))
    $history = Join-Path $directory 'History'
    $driveHistory = Join-Path $directory 'DriveHistory'
    $now = [datetime]::UtcNow
    $slot = [int] ($now.Date.Ticks / [TimeSpan]::TicksPerDay) % 31
    $date = $now.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $oldDate = $now.AddDays(-31).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    $generalFile = Join-Path $history "pulse-$slot.csv"
    $driveFile = Join-Path $driveHistory "pulse-drive-$slot.csv"
    $generalHeader = 'Pulse 1,' + $date + ',' + ($archiveFields -join ',')
    $oldGeneralHeader = 'Pulse 1,' + $oldDate + ',' + ($archiveFields -join ',')
    $reading = [pscustomobject] @{ Timestamp = $now; WatchDrive = 'C:'; WatchDriveFreeGB = 12; WatchDriveFreePercent = 24 }
    try {
        [IO.Directory]::CreateDirectory($history) | Out-Null
        [IO.Directory]::CreateDirectory($driveHistory) | Out-Null

        $newer = $generalHeader + "`r`nkeep-newer-record`r`n"
        [IO.File]::WriteAllText($generalFile, $newer)
        $olderReading = [pscustomobject] @{ Timestamp = $now.AddDays(-31) }
        $rejected = $false
        try { Save-HistoryPoint $olderReading $directory } catch { $rejected = $true }
        if (!$rejected -or [IO.File]::ReadAllText($generalFile) -ne $newer) { throw 'Clock rollback changed newer general history.' }

        [IO.File]::WriteAllText($generalFile, $oldGeneralHeader + "`r`nold-record`r`n")
        Save-HistoryPoint $reading $directory
        $rotated = [IO.File]::ReadAllText($generalFile)
        if (!$rotated.StartsWith($generalHeader) -or $rotated -match 'old-record') { throw 'Old general history did not rotate.' }

        $unknownSchema = "Pulse 1,$oldDate,OtherColumn`r`nold-record`r`n"
        [IO.File]::WriteAllText($generalFile, $unknownSchema)
        $rejected = $false
        try { Save-HistoryPoint $reading $directory } catch { $rejected = $true }
        if (!$rejected -or [IO.File]::ReadAllText($generalFile) -ne $unknownSchema) { throw 'An unknown general history schema was changed.' }

        $malformed = ('x' * 600)
        [IO.File]::WriteAllText($generalFile, $malformed)
        $rejected = $false
        try { Save-HistoryPoint $reading $directory } catch { $rejected = $true }
        if (!$rejected -or [IO.File]::ReadAllText($generalFile) -ne $malformed) { throw 'Malformed general history was changed.' }

        $largeOld = "Pulse drive history 1,$oldDate`r`n" + ('x' * 262145)
        [IO.File]::WriteAllText($driveFile, $largeOld)
        Save-DriveHistoryPoint $reading $directory
        $rotated = [IO.File]::ReadAllText($driveFile)
        if (!$rotated.StartsWith("Pulse drive history 1,$date") -or $rotated.Length -ge 262144) {
            throw 'A recognized oversized old drive slot did not rotate.'
        }

        $largeCurrent = "Pulse drive history 1,$date`r`n" + ('x' * 262145)
        [IO.File]::WriteAllText($driveFile, $largeCurrent)
        $rejected = $false
        try { Save-DriveHistoryPoint $reading $directory } catch { $rejected = $true }
        if (!$rejected -or [IO.File]::ReadAllText($driveFile) -ne $largeCurrent) { throw 'An oversized current drive slot was changed.' }

        [IO.File]::WriteAllText($driveFile, $malformed)
        $rejected = $false
        try { Save-DriveHistoryPoint $reading $directory } catch { $rejected = $true }
        if (!$rejected -or [IO.File]::ReadAllText($driveFile) -ne $malformed) { throw 'A malformed drive slot was changed.' }
        'History rotation, clock rollback, size limit and malformed headers passed.'
    }
    finally {
        foreach ($path in @($generalFile, $driveFile)) { if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) } }
        foreach ($path in @($history, $driveHistory, $directory)) { if ([IO.Directory]::Exists($path)) { [IO.Directory]::Delete($path) } }
    }
}
