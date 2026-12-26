## Exercise client validation and parsing using an in-memory fake server.
## No HTTP requests or model calls are made.
& {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot '..\lib\LocalAIClient.ps1')
    if ((Get-LocalAIEndpoint 'Ollama') -ne 'http://127.0.0.1:11434' -or
        (Get-LocalAIEndpoint 'LM Studio') -ne 'http://127.0.0.1:1234') { throw 'Unexpected local endpoint.' }
    $script:verified = 0
    function Assert-PortableAIReady { param ($Handle) if ($Handle.ProcessId -ne 42) { throw 'Not ready' }; $script:verified++ }
    $handle = [pscustomobject] @{ Port = 43000; ProcessId = 42; Token = ('a' * 64) }
    if ((Get-LocalAIEndpoint -Runtime 'Pulse portable' -PortableHandle $handle) -ne 'http://127.0.0.1:43000' -or $script:verified -ne 1) {
        throw 'Portable endpoint did not verify its owned process.'
    }
    foreach ($bad in @(
        [pscustomobject] @{ Port = 0; ProcessId = 42; Token = ('a' * 64) },
        [pscustomobject] @{ Port = 43000; ProcessId = 42; Token = 'bad' },
        [pscustomobject] @{ Port = 43000; ProcessId = 43; Token = ('a' * 64) }
    )) {
        $rejected = $false
        try { Get-LocalAIEndpoint -Runtime 'Pulse portable' -PortableHandle $bad | Out-Null } catch { $rejected = $true }
        if (!$rejected) { throw 'An invalid portable server handle was accepted.' }
    }
    $blocked = $false
    try { Invoke-LocalAIRequest -Runtime 'Ollama' -Path '/v1/models' -SelfTest | Out-Null } catch { $blocked = $true }
    if (!$blocked) { throw 'Self-test did not block network access.' }

    $firstControl = New-LocalAIRequestControl
    $secondControl = New-LocalAIRequestControl
    $firstRequest = [pscustomobject] @{ Aborted = $false }
    $secondRequest = [pscustomobject] @{ Aborted = $false }
    $firstRequest | Add-Member ScriptMethod Abort { $this.Aborted = $true }
    $secondRequest | Add-Member ScriptMethod Abort { $this.Aborted = $true }
    Set-LocalAIActiveRequest $firstControl $firstRequest
    Set-LocalAIActiveRequest $secondControl $secondRequest
    Stop-LocalAIRequest $firstControl
    if (!$firstRequest.Aborted -or $secondRequest.Aborted -or !$firstControl.Cancelled) { throw 'Stop affected the wrong request.' }
    Clear-LocalAIActiveRequest $firstControl $firstRequest
    $blocked = $false
    try { Set-LocalAIActiveRequest $firstControl $firstRequest } catch { $blocked = $true }
    if (!$blocked -or $firstControl.ActiveRequest) { throw 'A stopped job accepted another request.' }
    Clear-LocalAIActiveRequest $secondControl $secondRequest

    $script:requests = [Collections.Generic.List[object]]::new()
    $script:answer = 'Example response.'
    function Invoke-LocalAIRequest {
        param ($Runtime, $Path, $Body, $PortableHandle, [switch] $SelfTest)
        $script:requests.Add(@{ Runtime = $Runtime; Path = $Path; Body = $Body })
        if ($Path -eq '/v1/models') {
            return [pscustomobject] @{ data = @(
                [pscustomobject] @{ id = 'local:3b' },
                [pscustomobject] @{ id = 'hidden:cloud' },
                [pscustomobject] @{ id = 'big:120b-cloud' },
                [pscustomobject] @{ id = 'remote-model'; is_remote = $true },
                [pscustomobject] @{ id = 'hosted'; provider = 'openai' },
                [pscustomobject] @{ id = 'hosted-owner'; owned_by = 'openai' },
                [pscustomobject] @{ id = 'local:3b' }
            ) }
        }
        return [pscustomobject] @{ choices = @([pscustomobject] @{ message = [pscustomobject] @{ content = $script:answer } }) }
    }

    $models = @(Get-LocalAIModels -Runtime 'Ollama')
    if ($models.Count -ne 1 -or $models[0] -ne 'local:3b') { throw 'Cloud/remote filtering failed.' }
    $models = @(Get-LocalAIModels -Runtime 'LM Studio')
    if ($models.Count -ne 1 -or $models[0] -ne 'local:3b') { throw 'Cloud/remote filtering failed for LM Studio.' }
    $script:requests.Clear()
    $response = Invoke-LocalAIChat -Runtime 'Ollama' -Model 'local:3b' -Prompt 'Example question and approved context.'
    if ($response -ne 'Example response.' -or $script:requests.Count -ne 2 -or $script:requests[0].Path -ne '/v1/models' -or
        $script:requests[1].Path -ne '/v1/chat/completions') { throw 'Local chat request sequence failed.' }
    $body = ConvertFrom-Json -InputObject $script:requests[1].Body
    if ($body.model -ne 'local:3b' -or $body.stream -ne $false -or $body.messages[1].content -ne 'Example question and approved context.') {
        throw 'Chat request did not preserve the selected model or prompt.'
    }

    foreach ($invalid in @('hidden:cloud', 'big:120b-cloud', 'not-listed', "bad`nname")) {
        $rejected = $false
        try { Invoke-LocalAIChat -Runtime 'Ollama' -Model $invalid -Prompt 'Hello' | Out-Null } catch { $rejected = $true }
        if (!$rejected) { throw "An invalid or remote model was accepted: $invalid" }
    }
    $script:requests.Clear()
    foreach ($operation in 'Models', 'Chat') {
        $blocked = $false
        try {
            if ($operation -eq 'Models') { Get-LocalAIModels -Runtime 'Ollama' -SelfTest | Out-Null }
            else { Invoke-LocalAIChat -Runtime 'Ollama' -Model 'local:3b' -Prompt 'Hello' -SelfTest | Out-Null }
        } catch { $blocked = $true }
        if (!$blocked -or $script:requests.Count) { throw 'A self-test reached the request handler.' }
    }
    $blocked = $false
    try { Invoke-LocalAIChat -Runtime 'Ollama' -Model 'local:3b' -Prompt ('x' * 12001) | Out-Null } catch { $blocked = $true }
    if (!$blocked -or $script:requests.Count) { throw 'An oversized prompt reached the server.' }
    $script:answer = 'x' * 24001
    $blocked = $false
    try { Invoke-LocalAIChat -Runtime 'Ollama' -Model 'local:3b' -Prompt 'Hello' | Out-Null } catch { $blocked = $true }
    if (!$blocked) { throw 'An oversized answer was accepted.' }
    'Local AI endpoints, privacy guards, model filtering, chat and limits passed without network access.'
}
