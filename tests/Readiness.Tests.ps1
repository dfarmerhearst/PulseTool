## Offline checks for the Health center's readiness rows.
& {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot '..\lib\Administration.ps1')

    ## Avoid reading Windows or querying a service in these examples.
    function Get-InventorySecurity { @() }
    function Get-PhysicalDisk { @() }
    function Get-ReadinessRestart { $script:restart }
    function Get-ReadinessConnectivity { $script:network }
    function Get-ReadinessService { param ($Name) $script:serviceStatus }

    $reading = [pscustomobject] @{
        CpuPercent = 15; MemoryPercent = 30; SystemDrivePercent = 80; GpuTemp = 50
        SystemDriveTotalGB = 100; SystemDriveUsedGB = 80
        WatchDrive = ''; WatchDriveFreeGB = $null; WatchDriveFreePercent = $null; UptimeSeconds = 90061
    }
    $settings = @{ CpuLimit = 90; MemoryLimit = 90; DiskFree = 10; GpuLimit = 90; Service = 'SampleService' }
    $script:restart = 'Pending'
    $script:network = 'Local'
    $script:serviceStatus = 'Stopped'
    $rows = @(Get-HealthRows $reading $settings)
    foreach ($name in 'Windows servicing', 'Network readiness', 'Watched service') {
        if (@($rows | Where-Object { $_.Check -eq $name -and $_.Status -eq 'Review' }).Count -ne 1) {
            throw "$name should request review."
        }
    }
    if (($rows | Where-Object { $_.Check -eq 'System drive' }).Status -ne 'OK') { throw 'Disk threshold failed.' }
    if (($rows | Where-Object { $_.Check -eq 'Uptime' }).Finding -ne '1d 1h 1m') { throw 'Uptime formatting failed.' }
    if (($rows | Where-Object { $_.Check -eq 'Windows servicing' }).'Next step' -notmatch 'Save your work') { throw 'Restart guidance should remind users to save work.' }

    $reading.SystemDrivePercent = 95
    $script:restart = 'Unavailable'
    $script:network = 'Unavailable'
    $script:serviceStatus = 'Unavailable'
    $rows = @(Get-HealthRows $reading $settings)
    foreach ($name in 'Windows servicing', 'Network readiness', 'Watched service') {
        if (@($rows | Where-Object { $_.Check -eq $name -and $_.Status -eq 'Unavailable' }).Count -ne 1) {
            throw "$name should report unavailable."
        }
    }
    if (($rows | Where-Object { $_.Check -eq 'System drive' }).Status -ne 'Review') { throw 'Low free space was not flagged.' }

    ## Both threshold units use the selected drive and preserve unavailable
    ## results while its reading is absent or still belongs to another drive.
    $settings.WatchDrive = 'D:'
    $settings.DiskUnit = 'GB'
    $settings.DiskFree = 20
    $reading.WatchDrive = 'D:'
    $reading.WatchDriveFreeGB = 19
    $reading.WatchDriveFreePercent = 50
    $rows = @(Get-HealthRows $reading $settings)
    $disk = $rows | Where-Object { $_.Check -eq 'Watched drive' }
    if ($disk.Status -ne 'Review' -or $disk.Finding -notmatch '19GB free') { throw 'GB threshold did not use the selected drive.' }
    $settings.DiskUnit = 'Percent'
    $rows = @(Get-HealthRows $reading $settings)
    if (($rows | Where-Object { $_.Check -eq 'Watched drive' }).Status -ne 'OK') { throw 'Percentage threshold did not use the selected drive.' }
    $reading.WatchDrive = 'E:'
    $rows = @(Get-HealthRows $reading $settings)
    if (($rows | Where-Object { $_.Check -eq 'Watched drive' }).Status -ne 'Unavailable') { throw 'Old drive data should be unavailable.' }
    $reading.WatchDrive = 'D:'
    $reading.WatchDriveFreeGB = $null
    $settings.DiskUnit = 'GB'
    $rows = @(Get-HealthRows $reading $settings)
    if (($rows | Where-Object { $_.Check -eq 'Watched drive' }).Status -ne 'Unavailable') { throw 'A missing GB reading should be unavailable.' }
    $settings.WatchDrive = ''
    $reading.WatchDrive = ''
    $rows = @(Get-HealthRows $reading $settings)
    if (($rows | Where-Object { $_.Check -eq 'System drive' }).Status -ne 'Review') { throw 'Legacy system-drive GB fallback failed.' }

    $script:restart = 'None found'
    $script:network = 'Internet'
    $script:serviceStatus = 'Running'
    $rows = @(Get-HealthRows $reading $settings)
    foreach ($name in 'Windows servicing', 'Network readiness', 'Watched service') {
        if (@($rows | Where-Object { $_.Check -eq $name -and $_.Status -eq 'OK' }).Count -ne 1) {
            throw "$name should be OK."
        }
    }
    $settings.Service = 'SampleService; SecondService'
    $rows = @(Get-HealthRows $reading $settings)
    if (@($rows | Where-Object { $_.Check -eq 'Watched service' }).Count -ne 2) { throw 'Each configured service needs its own readiness row.' }
    $settings.Service = ''
    $rows = @(Get-HealthRows $reading $settings)
    if (($rows | Where-Object { $_.Check -eq 'Watched service' }).Finding -ne 'No service configured') {
        throw 'Missing service configuration should be explained.'
    }
    'Workstation readiness states and disk threshold passed.'
}
