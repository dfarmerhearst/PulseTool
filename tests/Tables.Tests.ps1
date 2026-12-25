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
    if ((Get-AlertGuidance 'Storage' 'Warning') -notmatch 'contact IT' -or
        (Get-AlertGuidance 'Storage' 'Recovered') -notmatch 'no longer reports') {
        throw 'Alert guidance did not distinguish an active warning from recovery.'
    }

    $ui = @{
        UpdateWarning = [pscustomobject] @{ Visibility = 'Collapsed' }
        UpdateWarningText = [pscustomobject] @{ Text = '' }
    }
    $script:updateAlert = $null
    function Set-AlertState { param ($Key, $Source, [bool] $Active, $Details) $script:updateAlert = @{ Key = $Key; Active = $Active; Details = $Details } }
    Update-PendingUpdatesBanner @([pscustomobject] @{ _PendingStatus = 'Pending'; _PendingCount = 3 })
    if ($ui.UpdateWarning.Visibility -ne 'Visible' -or $ui.UpdateWarningText.Text -notmatch '3 applicable' -or !$script:updateAlert.Active) { throw 'Pending update warning did not appear.' }
    Update-PendingUpdatesBanner @([pscustomobject] @{ _PendingStatus = 'Unavailable'; _PendingCount = $null })
    if ($ui.UpdateWarningText.Text -notmatch 'unavailable' -or !$script:updateAlert.Active) { throw 'Unavailable update state should not claim recovery.' }
    Update-PendingUpdatesBanner @([pscustomobject] @{ _PendingStatus = 'None'; _PendingCount = 0 })
    if ($ui.UpdateWarningText.Text -notmatch 'local cache' -or $script:updateAlert.Active) { throw 'Empty cache was not reported carefully.' }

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
