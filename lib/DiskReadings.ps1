## Select free-space values for the configured drive. A sample for a previous
## drive remains unavailable; old samples may contain only system-drive data.
function Get-SelectedDriveReading {
    param ($Reading, $Settings, [string] $SystemDrive = $env:SystemDrive)

    $drive = if ($Settings.WatchDrive) { [string] $Settings.WatchDrive } else { $SystemDrive }
    $freePercent = $freeGB = $null
    if ($Reading.WatchDrive -and $Reading.WatchDrive -eq $drive) {
        $freePercent = $Reading.WatchDriveFreePercent
        $freeGB = $Reading.WatchDriveFreeGB
    }
    elseif (!$Reading.WatchDrive -and !$Settings.WatchDrive) {
        if ($null -ne $Reading.SystemDrivePercent) {
            $freePercent = [math]::Round(100 - $Reading.SystemDrivePercent, 1)
        }
        if ($null -ne $Reading.SystemDriveTotalGB -and $null -ne $Reading.SystemDriveUsedGB) {
            $freeGB = [math]::Max(0, [math]::Round($Reading.SystemDriveTotalGB - $Reading.SystemDriveUsedGB, 2))
        }
    }
    [pscustomobject] @{ Drive = $drive; FreePercent = $freePercent; FreeGB = $freeGB }
}
