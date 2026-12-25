## Error logging accepts fixed categories and records exception types only.
## It never records exception messages, hostnames, paths or collected data.
$script:PulseErrorLastLogged = @{}

function Write-PulseError {
    param (
        [Parameter(Mandatory)]
        [ValidateSet('Startup', 'Interface', 'Sampling', 'Snapshot', 'Operation', 'Monitoring', 'Archive', 'Trace', 'History')]
        [string] $Category,
        [Parameter(Mandatory)]
        [System.Exception] $Exception,
        [Parameter(Mandatory)]
        [string] $Directory,
        [switch] $Disabled
    )

    if ($Disabled) { return }
    ## Logging is best effort. A locked or unavailable data folder must never
    ## hide the original error or prevent the application from continuing.
    try {
        $type = $Exception.GetBaseException().GetType().FullName
        if ($type -notmatch '^[A-Za-z0-9_.+`]{1,180}$') { $type = 'UnknownException' }
        $now = [DateTime]::UtcNow
        $key = "$Category|$type"
        if ($script:PulseErrorLastLogged.ContainsKey($key) -and
            ($now - $script:PulseErrorLastLogged[$key]).TotalSeconds -lt 60) { return }

        ## Bound the rate-limit cache even if many different exception types
        ## are reported during a long-running session.
        if (!$script:PulseErrorLastLogged.ContainsKey($key) -and $script:PulseErrorLastLogged.Count -ge 128) {
            foreach ($oldKey in @($script:PulseErrorLastLogged.Keys)) {
                if (($now - $script:PulseErrorLastLogged[$oldKey]).TotalSeconds -ge 60) {
                    $script:PulseErrorLastLogged.Remove($oldKey)
                }
            }
            if ($script:PulseErrorLastLogged.Count -ge 128) { return }
        }

        [IO.Directory]::CreateDirectory($Directory) | Out-Null
        $path = Join-Path $Directory 'errors.log'
        ## Bound disk use. Once full, start a fresh file; no backup is kept.
        $limitBytes = 131072
        $mode = if ([IO.File]::Exists($path) -and ([IO.FileInfo] $path).Length -ge $limitBytes) {
            [IO.FileMode]::Create
        } else { [IO.FileMode]::Append }
        $stream = [IO.FileStream]::new($path, $mode, [IO.FileAccess]::Write, [IO.FileShare]::Read)
        try {
            $writer = [IO.StreamWriter]::new($stream, [Text.Encoding]::UTF8)
            try { $writer.WriteLine(('{0}  {1}  {2}' -f $now.ToString('o'), $Category, $type)) }
            finally { $writer.Dispose() }
        }
        finally { $stream.Dispose() }
        $script:PulseErrorLastLogged[$key] = $now
    }
    catch { }
}
