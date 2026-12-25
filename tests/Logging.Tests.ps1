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
        ## Type names can also contain private identifiers; reject arbitrary
        ## custom namespaces even when they contain only ordinary characters.
        if (!('ExampleSensitiveMarker.CustomError' -as [type])) {
            Add-Type -TypeDefinition 'namespace ExampleSensitiveMarker { public class CustomError : System.Exception { } }' -WarningAction SilentlyContinue
        }
        Write-PulseError -Category Monitoring -Exception ([ExampleSensitiveMarker.CustomError]::new()) -Directory $directory
        $customContent = [IO.File]::ReadAllText($path)
        if ($customContent -match 'ExampleSensitiveMarker' -or $customContent -notmatch 'Monitoring\s+OtherException') {
            throw 'A custom exception type name was exposed.'
        }
        ## A dynamic type can even copy an allowed name; the logger must
        ## verify the real framework type, not just the matching string.
        $spoofType = Add-Type -TypeDefinition 'namespace System { public class TimeoutException : System.Exception { } }' -PassThru -WarningAction SilentlyContinue
        $spoofException = [Activator]::CreateInstance($spoofType)
        Write-PulseError -Category Trace -Exception $spoofException -Directory $directory
        $customContent = [IO.File]::ReadAllText($path)
        if ($customContent -notmatch 'Trace\s+OtherException') { throw 'A spoofed exception type bypassed the allowlist.' }
        $content = $customContent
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
