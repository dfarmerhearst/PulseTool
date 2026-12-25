## Test profile persistence using a test-owned temporary folder.
& {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot '..\lib\WorkstationProfile.ps1')
    $directory = Join-Path ([IO.Path]::GetTempPath()) ('pulse-profile-' + [guid]::NewGuid().ToString('N'))
    $file = Join-Path $directory 'workstation-profile.json'
    try {
        if ((Read-WorkstationProfile $directory) -ne '') { throw 'A missing profile should be blank.' }
        if ((Save-WorkstationProfile $directory ' Newsroom ') -ne 'Newsroom') { throw 'Label normalization failed.' }
        if ((Read-WorkstationProfile $directory) -ne 'Newsroom') { throw 'Profile did not round trip.' }
        foreach ($label in @(('x' * 81), "invalid`nlabel")) {
            $rejected = $false
            try { Save-WorkstationProfile $directory $label | Out-Null } catch { $rejected = $true }
            if (!$rejected -or (Read-WorkstationProfile $directory) -ne 'Newsroom') { throw 'Invalid label changed the saved profile.' }
        }
        Save-WorkstationProfile $directory '' | Out-Null
        if ((Read-WorkstationProfile $directory) -ne '') { throw 'Clearing the label failed.' }
        'Workstation label validation and persistence passed.'
    }
    finally {
        if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) }
        if ([IO.Directory]::Exists($directory)) { [IO.Directory]::Delete($directory) }
    }
}
