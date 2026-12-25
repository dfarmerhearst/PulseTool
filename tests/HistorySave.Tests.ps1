## Exercise archive failure isolation with in-memory stand-ins.
& {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot '..\lib\Workers.ps1')
    $state = @{ DataPath = 'unused'; View = 'Archive' }
    $SelfTest = $true
    $script:calls = [Collections.Generic.List[string]]::new()
    $script:failKind = 'Measurements'
    function Save-HistoryPoint { param ($Reading, $Directory) $script:calls.Add('Measurements'); if ($script:failKind -eq 'Measurements') { throw 'Example failure' } }
    function Save-DriveHistoryPoint { param ($Reading, $Directory) $script:calls.Add('Drive'); if ($script:failKind -eq 'Drive') { throw 'Example failure' } }
    function Write-PulseError { param ($Category, $Exception, $Directory, [switch] $Disabled) $script:calls.Add('Log') }
    function Show-Notice { param ($Message) $script:calls.Add('Notice') }
    function Request-Archive { $script:calls.Add('Refresh') }
    Save-ReadingHistories @{}
    if (($script:calls -join ',') -ne 'Measurements,Log,Drive,Notice,Refresh') { throw 'Drive history was skipped after a general-history failure.' }
    $script:calls.Clear()
    $script:failKind = 'Drive'
    Save-ReadingHistories @{}
    if (($script:calls -join ',') -ne 'Measurements,Drive,Log,Notice,Refresh') { throw 'General history was not preserved after a drive-history failure.' }
    'Independent history writes and failure notices passed.'
}
