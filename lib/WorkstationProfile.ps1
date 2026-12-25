## A profile is an optional local label, not a machine identifier. It is
## included in support reports only when the user selects that section.
function ConvertTo-WorkstationProfile {
    param ([AllowEmptyString()] [string] $Label)
    $value = $Label.Trim()
    if ($value.Length -gt 80 -or $value -match '[\x00-\x1F\x7F]') {
        throw 'Use a single-line label of up to 80 characters.'
    }
    return $value
}

function Read-WorkstationProfile {
    param ([string] $Directory)
    $path = Join-Path $Directory 'workstation-profile.json'
    if (![IO.File]::Exists($path)) { return '' }
    if (([IO.FileInfo] $path).Length -gt 4096) { throw 'The workstation profile is too large.' }
    $record = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
    if ($record.Label -isnot [string]) { throw 'The workstation profile is invalid.' }
    return ConvertTo-WorkstationProfile $record.Label
}

function Save-WorkstationProfile {
    param ([string] $Directory, [AllowEmptyString()] [string] $Label)
    $value = ConvertTo-WorkstationProfile $Label
    [IO.Directory]::CreateDirectory($Directory) | Out-Null
    $json = ConvertTo-Json -InputObject @{ Label = $value }
    [IO.File]::WriteAllText((Join-Path $Directory 'workstation-profile.json'), $json, [Text.Encoding]::UTF8)
    return $value
}
