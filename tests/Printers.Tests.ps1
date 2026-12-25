## Offline checks for printer guidance. No printer or print queue is contacted.
& {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot '..\lib\Inventory.ps1')

    $cases = @(
        @{ Name = '\\server\news'; Port = ''; Expected = 'Shared network queue' }
        @{ Name = 'Example'; Port = 'IP_192.0.2.1'; Expected = 'Network port' }
        @{ Name = 'Example'; Port = 'WSD-123'; Expected = 'Network port' }
        @{ Name = 'Example'; Port = 'USB001'; Expected = 'Local port' }
        @{ Name = 'Example'; Port = 'PORTPROMPT:'; Expected = 'File or virtual port' }
        @{ Name = 'Example'; Port = 'Unknown'; Expected = 'Unknown' }
    )
    foreach ($case in $cases) {
        if ((Get-PrinterConnectionType $case.Name $case.Port) -ne $case.Expected) {
            throw "Unexpected configured connection type for $($case.Port)."
        }
    }
    if ((Get-PrinterNextStep 'Offline (cached)' 0) -notmatch 'offline') { throw 'Offline guidance was missing.' }
    if ((Get-PrinterNextStep 'PaperOut (cached)' 1) -notmatch 'paper') { throw 'Paper guidance was missing.' }
    if ((Get-PrinterNextStep 'Paused (cached)' 2) -notmatch 'paused') { throw 'Paused guidance was missing.' }
    if ((Get-PrinterNextStep 'No flags (cached)' 2) -notmatch 'queued') { throw 'Queued-job guidance was missing.' }
    if ((Get-PrinterNextStep 'No flags (cached)' 0) -notmatch 'No cached warnings') { throw 'Clear flags were overstated.' }
    if ((Get-PrinterNextStep 'Unavailable (user connection)' $null) -notmatch 'not confirmed') { throw 'Unknown status was overstated.' }
    'Printer connection classification and cached queue guidance passed.'
}
