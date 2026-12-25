## Locally saved destinations are plain DNS names or single IP addresses.
## Loading this list does not contact any destination.
function Read-SavedTargets {
    param ([string] $Directory)
    $path = Join-Path $Directory 'connectivity-targets.json'
    if (![IO.File]::Exists($path)) { return }
    if (([IO.FileInfo] $path).Length -gt 16384) { throw 'Saved destination list is too large.' }
    $parsed = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
    if ($null -eq $parsed) { return }
    $items = @($parsed)
    if ($items.Count -gt 10) { throw 'Too many saved destinations.' }
    foreach ($item in $items) {
        if ($item -isnot [string]) { throw 'Invalid saved destination.' }
        (Get-ConnectionTarget $item).Name
    }
}

function Save-SavedTargets {
    param ([string] $Directory, [string[]] $Targets)
    $valid = @($Targets | ForEach-Object { (Get-ConnectionTarget $_).Name } | Select-Object -Unique)
    if ($valid.Count -gt 10) { throw 'Save at most 10 destinations.' }
    [IO.Directory]::CreateDirectory($Directory) | Out-Null
    $path = Join-Path $Directory 'connectivity-targets.json'
    [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject @($valid)))
}
