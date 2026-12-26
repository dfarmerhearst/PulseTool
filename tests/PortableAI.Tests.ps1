# Standalone tests: powershell -NoProfile -File .\tests\PortableAI.Tests.ps1
# Uses dummy files and a temporary loopback listener; never launches inference.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\lib\PortableAI.ps1')

function Assert-PortableTest {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}
function Assert-PortableThrows {
    param([scriptblock]$Action, [string]$Message)
    $threw = $false
    try { & $Action } catch { $threw = $true }
    Assert-PortableTest $threw $Message
}

$root = Join-Path ([IO.Path]::GetTempPath()) ('pulse-portable-test-' + [guid]::NewGuid().ToString('N'))
$ai = Join-Path $root 'ai'; $models = Join-Path $ai 'models'; $runtime = Join-Path $ai 'runtime'
$model = Join-Path $models 'test.gguf'; $exe = Join-Path $runtime 'llama-server.exe'
$listener = $null
try {
    $null = New-Item -ItemType Directory -Path $models, $runtime -Force
    Assert-PortableTest (@(Get-PortableAIModels -AppRoot $root).Count -eq 0) 'An empty model directory should have no models.'
    [IO.File]::WriteAllText($model, 'dummy')
    [IO.File]::WriteAllText($exe, 'dummy')
    Assert-PortableTest (@(Get-PortableAIModels -AppRoot $root).Count -eq 1) 'The valid local model should be found.'
    Start-PortableAI -AppRoot $root -ModelFile 'test.gguf' -SelfTest
    Assert-PortableThrows { Start-PortableAI -AppRoot $root -ModelFile 'test.gguf' } 'A launch without shared ownership must be rejected.'
    Assert-PortableThrows { Start-PortableAI -AppRoot $root -ModelFile 'test.gguf' -OwnershipSlot @{} } 'An unsynchronized ownership slot must be rejected.'
    Assert-PortableThrows { Start-PortableAI -AppRoot $root -ModelFile '..\test.gguf' -SelfTest } 'Model path traversal must be rejected.'
    Assert-PortableThrows { Start-PortableAI -AppRoot $root -ModelFile 'http://example.com/test.gguf' -SelfTest } 'Model URLs must be rejected.'
    Assert-PortableThrows { Start-PortableAI -AppRoot $root -ModelFile 'missing.gguf' -SelfTest } 'Missing model must be rejected.'
    $listener = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $port = ([Net.IPEndPoint]$listener.LocalEndpoint).Port
    Assert-PortableTest ((Get-PortableAIListenerOwner -Port $port) -eq $PID) 'Listener owner must match the current process.'
    $handle = @{ Process = [Diagnostics.Process]::GetCurrentProcess(); ProcessId = $PID; Port = $port; Token = ('a' * 64) }
    Assert-PortableAIReady -Handle $handle
    $handle.ProcessId = $PID + 1
    Assert-PortableThrows { Assert-PortableAIReady -Handle $handle } 'A different process must be rejected.'
    $handle.ProcessId = $PID; $handle.Token = 'short'
    Assert-PortableThrows { Assert-PortableAIReady -Handle $handle } 'Malformed bearer token must be rejected.'
    $handle.Token = ('a' * 64); $listener.Stop(); $listener = $null
    Assert-PortableThrows { Assert-PortableAIReady -Handle $handle } 'A closed listener must be rejected.'
    $fake = [pscustomobject]@{ Id = 42; HasExited = $false; Killed = $false }
    $fake | Add-Member -MemberType ScriptMethod -Name Kill -Value { $this.Killed = $true }
    $fake | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value { param($Milliseconds) return $false }
    $stopHandle = @{ Process = $fake; ProcessId = 42 }
    Assert-PortableThrows { Stop-PortableAI -Handle $stopHandle } 'A process that fails to exit must report an error.'
    Assert-PortableTest ($fake.Killed -and $stopHandle.Process -eq $fake) 'A failed stop must retain the process handle.'
    $slot = [hashtable]::Synchronized(@{ Handle = $stopHandle })
    Stop-PortableAIStartupFailure -Handle $stopHandle -OwnershipSlot $slot
    Assert-PortableTest ([object]::ReferenceEquals($slot.Handle, $stopHandle)) 'A failed startup cleanup must retain shared ownership.'
    $stopped = [pscustomobject]@{ Id = 44; HasExited = $true }
    $stoppedHandle = @{ Process = $stopped; ProcessId = 44 }
    $slot.Handle = $stoppedHandle
    Stop-PortableAIStartupFailure -Handle $stoppedHandle -OwnershipSlot $slot
    Assert-PortableTest ($null -eq $slot.Handle) 'A successful startup cleanup must release shared ownership.'
    $fake.Killed = $false; $stopHandle.ProcessId = 43
    Assert-PortableThrows { Stop-PortableAI -Handle $stopHandle } 'A mismatched process must not be stopped.'
    Assert-PortableTest (-not $fake.Killed) 'A mismatched process must never be killed.'
    'Portable AI tests passed.'
} finally {
    if ($listener) { $listener.Stop() }
    foreach ($file in @($model, $exe)) { if (Test-Path -LiteralPath $file) { [IO.File]::Delete($file) } }
    foreach ($dir in @($models, $runtime, $ai, $root)) { if (Test-Path -LiteralPath $dir) { [IO.Directory]::Delete($dir) } }
}
