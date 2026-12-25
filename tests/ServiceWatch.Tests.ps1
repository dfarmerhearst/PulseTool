## Simulated service states; no service is queried or changed.
& {
    $ErrorActionPreference = 'Stop'
    $SelfTest = $true
    $root = Join-Path $PSScriptRoot '..\lib'
    . "$root\Preferences.ps1"
    . "$root\Administration.ps1"
    . "$root\Alerts.ps1"
    function Get-UsbInventory { @() }
    function Get-WinEvent { @() }
    function Get-ReadinessConnectivity { 'Local' }
    function Get-ReadinessService {
        param ([string] $Name)
        if ($Name -eq 'Alpha') { return $script:alphaStatus }
        return 'Stopped'
    }

    if ((ConvertTo-Preferences @{ Service = 'Alpha' }).Service -ne 'Alpha') { throw 'Existing single-service settings changed.' }
    if ((ConvertTo-Preferences @{ Service = 'Alpha; Beta' }).Service -ne 'Alpha; Beta') { throw 'Multiple service names did not validate.' }
    foreach ($bad in 'Alpha; alpha', 'Alpha;', 'Alpha; Beta*', 'a;b;c;d;e;f;g;h;i;j;k') {
        $rejected = $false
        try { ConvertTo-Preferences @{ Service = $bad } | Out-Null } catch [ArgumentException] { $rejected = $true }
        if (!$rejected) { throw "Invalid service list accepted: $bad" }
    }

    $state = @{ Settings = ConvertTo-Preferences @{ Service = 'Alpha; Beta' }; View = 'Overview'; UsbBaseline = $null; DataPath = $env:TEMP }
    Initialize-Alerts
    $script:alphaStatus = 'Stopped'
    $snapshot = Get-WatchSnapshot $state.Settings.Service $false
    if ($snapshot.Services.Count -ne 2 -or $snapshot.Services[0].Name -ne 'Alpha' -or $snapshot.Connectivity -ne 'Local') { throw 'The worker did not return service and connectivity status.' }
    Update-Watches $snapshot
    if (!$state.AlertFlags['Service:Alpha'] -or !$state.AlertFlags['Service:Beta']) { throw 'Expected two independent service alerts.' }

    $script:alphaStatus = 'Running'
    Update-Watches (Get-WatchSnapshot $state.Settings.Service $false)
    if ($state.AlertFlags['Service:Alpha'] -or !$state.AlertFlags['Service:Beta']) { throw 'One recovery should not clear another warning.' }
    $state.Settings.Service = 'Alpha'
    Update-Watches (Get-WatchSnapshot 'Alpha' $false)
    if ($state.AlertFlags.ContainsKey('Service:Beta')) { throw 'Removed service retained a stale alert flag.' }
    'Service list validation and independent watch alerts passed.'
}
