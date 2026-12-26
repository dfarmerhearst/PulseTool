## Exercise cancellation against a test-owned loopback listener that accepts
## one request but never answers. No model or external service is contacted.
& {
    $ErrorActionPreference = 'Stop'
    $root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    . (Join-Path $root 'lib\LocalAIClient.ps1')
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $worker = [PowerShell]::Create()
    $control = New-LocalAIRequestControl
    $peer = $null
    try {
        $listener.Start()
        $port = ([Net.IPEndPoint] $listener.LocalEndpoint).Port
        $accept = $listener.AcceptTcpClientAsync()
        $code = {
            param ($Root, $Port, $Control)
            . (Join-Path $Root 'lib\LocalAIClient.ps1')
            ## The test listener stands in for the owned server; no process
            ## identity or model data is used in this cancellation test.
            function Assert-PortableAIReady { param ($Handle) }
            $handle = @{ Port = $Port; Token = ('a' * 64) }
            try {
                Invoke-LocalAIRequest -Runtime 'Pulse portable' -Path '/v1/models' -PortableHandle $handle -RequestControl $Control | Out-Null
                'Unexpected response'
            }
            catch { 'Request stopped' }
        }
        [void] $worker.AddScript($code.ToString()).AddArgument($root).AddArgument($port).AddArgument($control)
        $running = $worker.BeginInvoke()
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while (!$accept.IsCompleted -and !$running.IsCompleted -and $clock.Elapsed.TotalSeconds -lt 10) { Start-Sleep -Milliseconds 20 }
        if (!$accept.IsCompleted) { throw 'The test request did not reach its loopback listener.' }
        $peer = $accept.GetAwaiter().GetResult()
        $clock.Restart()
        Stop-LocalAIRequest $control
        while (!$running.IsCompleted -and $clock.Elapsed.TotalSeconds -lt 5) { Start-Sleep -Milliseconds 20 }
        if (!$running.IsCompleted) { throw 'Stopping did not interrupt the waiting request.' }
        $result = @($worker.EndInvoke($running))
        if ($result.Count -ne 1 -or $result[0] -ne 'Request stopped' -or !$control.Cancelled -or $control.ActiveRequest) {
            throw 'The stopped request was not cleaned up.'
        }
        'A waiting local request stopped promptly and cleaned up its request handle.'
    }
    finally {
        Stop-LocalAIRequest $control
        if ($peer) { $peer.Close() }
        $listener.Stop()
        $worker.Dispose()
    }
}
