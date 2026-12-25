## Offline WPF checks for changing processor topology and missing samples.
## Run with powershell.exe -NoProfile -STA -File .\tests\CoreGrid.Tests.ps1
& {
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
    $root = Join-Path $PSScriptRoot '..\lib'
    . "$root\Charts.ps1"
    . "$root\Dashboard.ps1"
    . "$root\Sensors.ps1"
    . "$root\Administration.ps1"

    $window = [Windows.Window]::new()
    $window.Resources['Card'] = [Windows.Style]::new([Windows.Controls.Border])
    $grid = [Windows.Controls.StackPanel]::new()
    $window.Content = $grid
    $state = @{
        CoreGrid = $grid; CoreTiles = @(); SensorHint = [Windows.Controls.TextBlock]::new()
        Settings = @{ Interval = 2 }
    }
    $grid.Measure([Windows.Size]::new(400, 400))
    $grid.Arrange([Windows.Rect]::new(0, 0, 400, 400))
    $time = [datetime] '2026-01-01T12:00:00'
    $first = [pscustomobject] @{ Timestamp = $time; CpuName = 'Example'; Cores = @([pscustomobject] @{ Name = '0,0'; CpuPercent = 20 }) }
    $missing = [pscustomobject] @{ Timestamp = $time.AddSeconds(2); Cores = @() }
    $latest = [pscustomobject] @{ Timestamp = $time.AddSeconds(4); CpuName = 'Example'; Cores = @([pscustomobject] @{ Name = '0,0'; CpuPercent = 30 }) }
    Update-CoreGrid $latest @($first, $missing, $latest)
    $paths = @($state.CoreTiles[0].Canvas.Children | Where-Object { $_ -is [Windows.Shapes.Path] })
    if ($paths.Count -ne 2) { throw 'Missing processor samples should break the trace.' }

    $replacement = [pscustomobject] @{ Timestamp = $time.AddSeconds(6); CpuName = 'Example'; Cores = @([pscustomobject] @{ Name = '0,1'; CpuPercent = 40 }) }
    Update-CoreGrid $replacement @($latest, $replacement)
    if ($state.CoreTiles[0].Name -ne '0,1' -or $state.CoreGrid.Children[0].ToolTip -notlike '*0,1') {
        throw 'Changing processor identity must rebuild the tile.'
    }
    $rejected = $false
    try { Get-AdminRows 'Unexpected' $null $null | Out-Null } catch { $rejected = $true }
    if (!$rejected) { throw 'Unexpected administration view was accepted.' }
    $window.Close()
    'Core chart gaps, topology changes, and administration view validation passed.'
}
