## Test the local error log with invented errors and a test-owned directory.
& {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot '..\lib\Logging.ps1')
    $directory = Join-Path ([IO.Path]::GetTempPath()) ('pulse-log-test-' + [guid]::NewGuid().ToString('N'))
    $path = Join-Path $directory 'errors.log'
    $privateText = 'secret-host-and-path-example'
    $exception = [InvalidOperationException]::new($privateText)
    try {
        Write-PulseError -Category Sampling -Exception $exception -Directory $directory -Disabled
        if ([IO.Directory]::Exists($directory)) { throw 'Disabled logging created a directory.' }

        Write-PulseError -Category Sampling -Exception $exception -Directory $directory
        if (![IO.File]::Exists($path)) { throw 'No log file was created.' }
        $content = [IO.File]::ReadAllText($path)
        if ($content -notmatch 'Sampling' -or $content -notmatch 'System.InvalidOperationException') {
            throw 'The category or exception type is missing.'
        }
        if ($content.Contains($privateText) -or $content.Contains($directory)) { throw 'Private error details were logged.' }
        Write-PulseError -Category Sampling -Exception $exception -Directory $directory
        if ([IO.File]::ReadAllText($path) -ne $content) { throw 'Repeated failures were not rate limited.' }

        [IO.File]::WriteAllText($path, ('x' * 131072))
        Write-PulseError -Category Snapshot -Exception $exception -Directory $directory
        $rotated = [IO.File]::ReadAllText($path)
        if ($rotated.Length -ge 131072 -or $rotated -notmatch 'Snapshot') { throw 'The full log was not replaced.' }

        ## The in-memory suppression cache must stay bounded and recover once
        ## old entries expire, even with many different failure types.
        $script:PulseErrorLastLogged.Clear()
        for ($index = 0; $index -lt 128; $index++) {
            $script:PulseErrorLastLogged["example-$index"] = [DateTime]::UtcNow
        }
        Write-PulseError -Category Archive -Exception $exception -Directory $directory
        if ($script:PulseErrorLastLogged.Count -ne 128) { throw 'Rate-limit cache exceeded its limit.' }
        foreach ($key in @($script:PulseErrorLastLogged.Keys)) {
            $script:PulseErrorLastLogged[$key] = [DateTime]::UtcNow.AddMinutes(-2)
        }
        Write-PulseError -Category Archive -Exception $exception -Directory $directory
        if ($script:PulseErrorLastLogged.Count -ne 1) { throw 'Expired rate-limit entries were not removed.' }

        ## A path that is already a file cannot be used as a directory.
        Write-PulseError -Category Interface -Exception $exception -Directory $path
        'Local error logging, privacy, rate limiting and size limit passed.'
    }
    finally {
        if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
        if ([IO.Directory]::Exists($directory)) { [IO.Directory]::Delete($directory) }
    }
}
