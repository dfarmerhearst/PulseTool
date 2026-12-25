## Error logging accepts fixed categories and records only approved framework
## exception types. It never records exception messages or dynamic type names.
$script:PulseErrorLastLogged = @{}
$script:PulseAllowedExceptionTypes = @{}
foreach ($allowedType in @(
    [System.Exception], [System.ArgumentException], [System.ArgumentNullException],
    [System.ArgumentOutOfRangeException], [System.InvalidOperationException],
    [System.NotSupportedException], [System.TimeoutException],
    [System.UnauthorizedAccessException], [System.Security.SecurityException],
    [System.IO.IOException], [System.IO.FileNotFoundException],
    [System.IO.DirectoryNotFoundException], [System.IO.PathTooLongException],
    [System.IO.InvalidDataException], [System.FormatException],
    [System.OverflowException], [System.ComponentModel.Win32Exception],
    [System.Runtime.InteropServices.COMException], [System.Net.WebException],
    [System.Net.Sockets.SocketException], [System.Management.Automation.RuntimeException]
)) { $script:PulseAllowedExceptionTypes[$allowedType.FullName] = $allowedType }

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
        ## A custom exception's type name can itself contain sensitive text.
        ## Compare actual type identities, not just their names, so a custom
        ## type with a framework-like name cannot bypass the allowlist.
        $exceptionType = $Exception.GetBaseException().GetType()
        $name = $exceptionType.FullName
        $approved = if ($name) { $script:PulseAllowedExceptionTypes[$name] } else { $null }
        $type = if ($approved -and $approved -eq $exceptionType) { $name } else { 'OtherException' }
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
