## Offline checks for selected-drive values shared by Health and alerts.
& {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot '..\lib\DiskReadings.ps1')
    $settings = @{ WatchDrive = 'D:' }
    $sample = [pscustomobject] @{
        WatchDrive = 'D:'; WatchDriveFreePercent = 0; WatchDriveFreeGB = 5
        SystemDrivePercent = 95; SystemDriveTotalGB = 100; SystemDriveUsedGB = 90
    }
    $result = Get-SelectedDriveReading $sample $settings 'C:'
    if ($result.Drive -ne 'D:' -or $result.FreePercent -ne 0 -or $result.FreeGB -ne 5) { throw 'Selected drive values or zero were lost.' }
    $sample.WatchDrive = 'E:'
    $result = Get-SelectedDriveReading $sample $settings 'C:'
    if ($null -ne $result.FreePercent -or $null -ne $result.FreeGB) { throw 'A stale drive sample was reused.' }
    $settings.WatchDrive = ''
    $sample.WatchDrive = ''
    $result = Get-SelectedDriveReading $sample $settings 'C:'
    if ($result.Drive -ne 'C:' -or $result.FreePercent -ne 5 -or $result.FreeGB -ne 10) { throw 'Legacy system-drive fallback failed.' }
    $sample.SystemDriveUsedGB = 110
    $result = Get-SelectedDriveReading $sample $settings 'C:'
    if ($result.FreeGB -ne 0) { throw 'Negative legacy free space was not clamped.' }
    $sample.SystemDrivePercent = $null
    $sample.SystemDriveTotalGB = $null
    $result = Get-SelectedDriveReading $sample $settings 'C:'
    if ($null -ne $result.FreePercent -or $null -ne $result.FreeGB) { throw 'Missing readings should stay unavailable.' }
    'Selected-drive matching, fallback, zero and missing values passed.'
}
