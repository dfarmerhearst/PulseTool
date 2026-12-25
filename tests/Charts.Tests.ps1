## Offline chart checks. Run with Windows PowerShell in STA mode:
## powershell.exe -NoProfile -STA -File .\tests\Charts.Tests.ps1
& {
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
    $root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    . (Join-Path $root 'lib\Charts.ps1')
    . (Join-Path $root 'lib\Dashboard.ps1')
    $state = @{ Range = 60; Settings = @{ Interval = 2 } }

    if ((Format-Reading $null '%') -ne [string][char]0x2014) { throw 'Missing values must show a dash.' }
    if ((Format-Reading 0 '%') -ne '0%') { throw 'Zero must remain a valid reading.' }
    foreach ($example in @(@(30, '-30s'), @(120, '-2m'), @(7200, '-2h'), @(172800, '-2d'))) {
        if ((Format-ChartAge $example[0]) -ne $example[1]) { throw "Incorrect time label for $($example[0]) seconds." }
    }

    $canvas = [Windows.Controls.Canvas]::new()
    $canvas.Measure([Windows.Size]::new(500, 220))
    $canvas.Arrange([Windows.Rect]::new(0, 0, 500, 220))
    $canvas.UpdateLayout()
    $start = [datetime] '2026-01-01T12:00:00'
    $samples = @(
        [pscustomobject] @{ Timestamp = $start; CpuPercent = 0 }
        [pscustomobject] @{ Timestamp = $start.AddSeconds(2); CpuPercent = 50 }
        [pscustomobject] @{ Timestamp = $start.AddSeconds(4); CpuPercent = $null }
        [pscustomobject] @{ Timestamp = $start.AddSeconds(6); CpuPercent = 75 }
        [pscustomobject] @{ Timestamp = $start.AddSeconds(20); CpuPercent = 100 }
    )
    if ($null -ne (Find-NearestChartSample @() $start)) { throw 'An empty sample list must have no nearest reading.' }
    foreach ($example in @(@(-1, 0), @(1, 1), @(3, 2), @(7, 3), @(30, 4))) {
        $nearest = Find-NearestChartSample $samples $start.AddSeconds($example[0])
        if ($nearest.Timestamp -ne $samples[$example[1]].Timestamp) {
            throw "Incorrect nearest reading for offset $($example[0]); equal distances should choose the later reading."
        }
    }
    Show-Chart $canvas @('CpuPercent') $samples -WindowSeconds 60 -GapSeconds 6
    $paths = @($canvas.Children | Where-Object { $_ -is [Windows.Shapes.Path] })
    if ($paths.Count -ne 3) { throw 'Missing data and long gaps must break the trace.' }
    if ($canvas.Tag.Samples.Count -ne 5 -or $canvas.Tag.Samples[0].CpuPercent -ne 0) {
        throw 'Chart inspection must retain the samples, including zero.'
    }

    $canvas.ToolTip = 'Previous reading'
    $emptySamples = @([pscustomobject] @{ Timestamp = $start; CpuPercent = $null })
    Show-Chart $canvas @('CpuPercent') $emptySamples -WindowSeconds 60 -GapSeconds 6
    if ($canvas.Tag -or $canvas.ToolTip) { throw 'A redraw without data must clear old inspection data.' }
    if (!@($canvas.Children | Where-Object { $_ -is [Windows.Controls.TextBlock] -and $_.Text -eq 'No counter data' }).Count) {
        throw 'An empty chart must explain that counter data is unavailable.'
    }

    foreach ($case in 'UnknownField', 'ZeroWindow', 'ZeroGap') {
        $rejected = $false
        try {
            switch ($case) {
                'UnknownField' { Show-Chart $canvas @('UnknownField') $samples -WindowSeconds 60 -GapSeconds 6 }
                'ZeroWindow' { Show-Chart $canvas @('CpuPercent') $samples -WindowSeconds 0 -GapSeconds 6 }
                'ZeroGap' { Show-Chart $canvas @('CpuPercent') $samples -WindowSeconds 60 -GapSeconds 0 }
            }
        }
        catch { $rejected = $true }
        if (!$rejected) { throw "Chart accepted invalid input: $case" }
    }
    'Chart formatting, nearest readings, missing readings, gaps, redraw and validation passed.'
}
