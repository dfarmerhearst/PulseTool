## Exercise table formatting and error display without opening a window.
& {
    $ErrorActionPreference = 'Stop'
    $SelfTest = $true
    . (Join-Path $PSScriptRoot '..\lib\Tables.ps1')

    $script:notice = ''
    function Show-Notice { param ($Message) $script:notice = $Message }
    $privateText = 'C:\Private\example-sensitive-folder'
    Show-TableError ([InvalidOperationException]::new($privateText)) 'Could not save the report.'
    if ($script:notice -ne 'Could not save the report.' -or $script:notice.Contains($privateText)) {
        throw 'Table error notice exposed provider details.'
    }

    $row = [pscustomobject] @{ Formula = ' =1+1'; Safe = 'Example'; Number = -3 }
    $report = ConvertTo-ReportRow $row @('Formula', 'Safe', 'Number')
    if ($report.Formula -ne "' =1+1" -or $report.Safe -ne 'Example' -or $report.Number -ne -3) {
        throw 'Report formatting did not preserve safe values or protect the formula.'
    }

    $rejected = $false
    try { Confirm-Operation 'UnknownAction' 'Example' }
    catch { $rejected = $true }
    if (!$rejected) { throw 'Unknown table operation was accepted.' }
    'Table error privacy, report formatting and operation validation passed.'
}
