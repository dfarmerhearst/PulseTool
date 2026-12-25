## Verify saved destinations without contacting the network.
& {
    $ErrorActionPreference = 'Stop'
    $root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    . (Join-Path $root 'lib\NetworkDefense.ps1')
    . (Join-Path $root 'lib\SavedTargets.ps1')
    $directory = Join-Path ([IO.Path]::GetTempPath()) ('pulse-targets-' + [guid]::NewGuid().ToString('N'))
    $path = Join-Path $directory 'connectivity-targets.json'
    try {
        Save-SavedTargets $directory @('192.0.2.1', 'example.test')
        $saved = @(Read-SavedTargets $directory)
        if ($saved.Count -ne 2 -or $saved[0] -ne '192.0.2.1' -or $saved[1] -ne 'example.test') { throw 'Destination round trip failed.' }
        $rejected = $false
        try { Save-SavedTargets $directory @('example.test;whoami') } catch { $rejected = $true }
        if (!$rejected -or @(Read-SavedTargets $directory).Count -ne 2) { throw 'Invalid destination changed the saved list.' }
        $tooMany = @(1..11 | ForEach-Object { "host$_.example.test" })
        $rejected = $false
        try { Save-SavedTargets $directory $tooMany } catch { $rejected = $true }
        if (!$rejected -or @(Read-SavedTargets $directory).Count -ne 2) { throw 'Oversized list changed the saved list.' }
        Save-SavedTargets $directory @()
        if (@(Read-SavedTargets $directory).Count -ne 0) { throw 'Removing all destinations failed.' }
        'Saved destinations validation and persistence passed.'
    }
    finally {
        if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
        if ([IO.Directory]::Exists($directory)) { [IO.Directory]::Delete($directory) }
    }
}
