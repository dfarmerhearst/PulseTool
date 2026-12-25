## Offline layout boundary check. Run in Windows PowerShell with -STA.
& {
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
    $appRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    . (Join-Path $appRoot 'lib\Dashboard.ps1')

    if (!(Import-Layout 'Metric')) { throw 'The Metric layout did not load.' }
    foreach ($name in '..\Pulse', 'Shell.xaml', 'Unknown') {
        $rejected = $false
        try { Import-Layout $name | Out-Null }
        catch [System.Management.Automation.ParameterBindingException] { $rejected = $true }
        if (!$rejected) { throw "Unexpected layout name accepted: $name" }
    }
    'Layout loading and name validation passed.'
}
