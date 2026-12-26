## The assistant is advisory. User input and approved readings are sent only
## after an explicit click. Returned text is never evaluated as code.

## Loading the client defines helpers only; it does not contact a server.
. (Join-Path $PSScriptRoot 'LocalAIClient.ps1')

function Get-AssistantReadings {
    param ($Sample, [string] $NetworkStatus)

    $lines = [Collections.Generic.List[string]]::new()
    if ($Sample -and $Sample.Timestamp -is [datetime]) {
        $lines.Add('Reading time: ' + $Sample.Timestamp.ToString('yyyy-MM-dd HH:mm:ss'))
    }
    else { $lines.Add('No current Pulse reading is available.') }
    foreach ($metric in @(
        @('CPU use', 'CpuPercent', '%'), @('Memory use', 'MemoryPercent', '%'),
        @('GPU use', 'GpuPercent', '%'), @('GPU temperature', 'GpuTemp', ' C'),
        @('System drive used', 'SystemDrivePercent', '%'),
        @('Disk read', 'DiskReadMBps', ' MB/s'), @('Disk write', 'DiskWriteMBps', ' MB/s'),
        @('Network download', 'DownloadMbps', ' Mbps'), @('Network upload', 'UploadMbps', ' Mbps')
    )) {
        $value = if ($Sample) { $Sample.($metric[1]) } else { $null }
        $number = 0.0
        $valid = $null -ne $value -and [double]::TryParse([string] $value, [ref] $number) -and
                 ![double]::IsNaN($number) -and ![double]::IsInfinity($number) -and [math]::Abs($number) -le 1000000000
        $display = if ($valid) { $number.ToString('0.##') + $metric[2] } else { 'Unavailable' }
        $lines.Add(('{0}: {1}' -f $metric[0], $display))
    }
    $knownStatus = switch ($NetworkStatus) {
        'Internet access' { 'Internet access' }
        'Local access only' { 'Local access only' }
        'Offline' { 'Offline' }
        default { 'Unavailable' }
    }
    $lines.Add('Windows network status: ' + $knownStatus)
    return $lines -join [Environment]::NewLine
}

function New-AssistantPrompt {
    param ([string] $Question, [bool] $IncludeReadings, [string] $Preview)
    $questionText = $Question.Trim()
    if (!$questionText -or $questionText.Length -gt 4000) { throw 'Enter a question of up to 4,000 characters.' }
    if (!$IncludeReadings) { return $questionText }
    if (!$Preview -or $Preview.Length -gt 4000) { throw 'Refresh the readings preview before asking.' }
    return "Pulse readings (provided by the user):`r`n$Preview`r`n`r`nUser question:`r`n$questionText"
}

function Get-AssistantModelHelp {
    param ([bool] $NoModels = $false)
    if ($NoModels) { return 'No portable model was returned. Start a portable model and try Refresh models.' }
    return 'Could not get the portable model list. Start a portable model and try Refresh models.'
}

## These jobs run in a separate PowerShell instance. No user text is treated
## as script; everything crosses the runspace boundary as a typed argument.
$assistantModelsJob = {
    param ($Root, $Runtime, [bool] $IsSelfTest, $PortableHandle, $RequestControl)
    $ErrorActionPreference = 'Stop'
    if ($Runtime -eq 'Pulse portable') { . (Join-Path $Root 'lib\PortableAI.ps1') }
    . (Join-Path $Root 'lib\LocalAIClient.ps1')
    if ($Runtime -eq 'Pulse portable') { Get-LocalAIModels -Runtime $Runtime -SelfTest:$IsSelfTest -PortableHandle $PortableHandle -RequestControl $RequestControl }
    else { Get-LocalAIModels -Runtime $Runtime -SelfTest:$IsSelfTest -RequestControl $RequestControl }
}

$assistantChatJob = {
    param ($Root, [object[]] $Models, [string] $Prompt, [bool] $IsSelfTest, $PortableHandle, $RequestControl)
    $ErrorActionPreference = 'Stop'
    if (@($Models | Where-Object { $_.Runtime -eq 'Pulse portable' }).Count) { . (Join-Path $Root 'lib\PortableAI.ps1') }
    . (Join-Path $Root 'lib\LocalAIClient.ps1')
    foreach ($model in $Models) {
        try {
            $answer = if ($model.Runtime -eq 'Pulse portable') {
                Invoke-LocalAIChat -Runtime $model.Runtime -Model $model.Name -Prompt $Prompt -SelfTest:$IsSelfTest -PortableHandle $PortableHandle -RequestControl $RequestControl
            } else { Invoke-LocalAIChat -Runtime $model.Runtime -Model $model.Name -Prompt $Prompt -SelfTest:$IsSelfTest -RequestControl $RequestControl }
            [pscustomobject] @{ Label = $model.Label; Answer = [string] $answer; Success = $true }
        }
        catch {
            ## A server can include private text in errors; show a fixed
            ## message without logging the request, response, or error text.
            [pscustomobject] @{ Label = $model.Label; Answer = 'This model could not answer. Check that it is running and try again.'; Success = $false }
        }
    }
}

$assistantPortableListJob = {
    param ($Root)
    $ErrorActionPreference = 'Stop'
    . (Join-Path $Root 'lib\PortableAI.ps1')
    Get-PortableAIModels -AppRoot $Root
}

$assistantPortableStartJob = {
    param ($Root, $ModelFile, $OwnershipSlot)
    $ErrorActionPreference = 'Stop'
    . (Join-Path $Root 'lib\PortableAI.ps1')
    Start-PortableAI -AppRoot $Root -ModelFile $ModelFile -OwnershipSlot $OwnershipSlot
}

$assistantPortableStopJob = {
    param ($Root, $Handle)
    $ErrorActionPreference = 'Stop'
    . (Join-Path $Root 'lib\PortableAI.ps1')
    Stop-PortableAI -Handle $Handle
}

## The owned server can be retained across assistant windows. Stop only the
## retained process when Pulse closes or the user asks it to stop.
function Stop-PulseAssistantPortable {
    if ($state.PortableAI) {
        try {
            Stop-PortableAI -Handle $state.PortableAI
            $state.PortableAI = $null
        }
        catch { return $false }
    }
    return $true
}

function Set-AssistantBusy {
    param ($Context, [bool] $Busy)
    foreach ($key in 'RefreshModels', 'Models', 'Question', 'IncludeReadings', 'RefreshPreview', 'Ask',
                      'Processes', 'Services', 'Connectivity', 'Maintenance', 'FindPortable', 'PortableFiles', 'StartPortable', 'StopPortable') {
        $Context[$key].IsEnabled = !$Busy
    }
    ## A started portable process must first return its owned handle. Do not
    ## cancel startup or shutdown between process creation and handle transfer.
    $Context.CancelRequest.IsEnabled = $Busy -and !$Context.Stopping -and $Context.Kind -notin 'PortableStart', 'PortableStop'
}

function Start-AssistantWork {
    param ($Context, [scriptblock] $Code, [object[]] $Arguments, [string] $Kind)
    if ($Context.Worker) { return }
    $worker = [PowerShell]::Create()
    try {
        [void] $worker.AddScript($Code.ToString(), $false)
        foreach ($argument in $Arguments) { [void] $worker.AddArgument($argument) }
        $Context.Worker = $worker
        $Context.Kind = $Kind
        $Context.Handle = $worker.BeginInvoke()
        Set-AssistantBusy $Context $true
        $Context.Timer.Start()
    }
    catch {
        $worker.Dispose()
        $Context.Worker = $null
        throw
    }
}

function Stop-AssistantWork {
    param ($Context, [bool] $CloseAfterStop = $false)
    if (!$Context.Worker) { return }
    if ($Context.Kind -in 'PortableStart', 'PortableStop') {
        $Context.Status.Text = 'Please wait for the portable model to finish starting or stopping.'
        return
    }
    if ($CloseAfterStop) { $Context.CloseAfterStop = $true }
    if ($Context.Stopping) { return }
    try {
        $Context.Stopping = $true
        $Context.CancelRequest.IsEnabled = $false
        $Context.Status.Text = 'Stopping the request...'
        if ($Context.RequestControl) { Stop-LocalAIRequest -Control $Context.RequestControl }
        $Context.StopHandle = $Context.Worker.BeginStop($null, $null)
    }
    catch {
        ## The request can finish between the click and BeginStop. The timer
        ## will collect it normally on its next pass.
        $Context.Stopping = $false
        $Context.StopHandle = $null
    }
}

function Receive-AssistantWork {
    param ($Context)
    if (!$Context.Worker) { return }
    $stopped = $Context.Stopping
    if ($stopped) {
        if (!$Context.StopHandle -or !$Context.StopHandle.IsCompleted) { return }
        try { $Context.Worker.EndStop($Context.StopHandle) } catch { }
    }
    elseif (!$Context.Handle.IsCompleted) { return }

    try {
        $result = $Context.Worker.EndInvoke($Context.Handle)
        if (!$stopped -and $Context.Kind -eq 'Models') {
            ## Replace the previous list when the running model changes.
            for ($i = $Context.Models.Items.Count - 1; $i -ge 0; $i--) {
                if ($Context.Models.Items[$i].Runtime -eq $Context.RequestRuntime) { $Context.Models.Items.RemoveAt($i) }
            }
            $count = 0
            foreach ($name in $result) {
                if ($name -isnot [string] -or !$name -or $name.Length -gt 160 -or $name -match '[\x00-\x1f\x7f]') { continue }
                $entry = [pscustomobject] @{ Runtime = $Context.RequestRuntime; Name = $name; Label = "$($Context.RequestRuntime) / $name" }
                [void] $Context.Models.Items.Add($entry)
                if ($Context.RequestRuntime -eq 'Pulse portable') { $Context.Models.SelectedItem = $entry }
                $count++
            }
            $Context.Status.Text = if ($count) { 'The portable model is ready. Enter a question and select Ask model.' }
                                   else { Get-AssistantModelHelp -NoModels $true }
        }
        elseif (!$stopped -and $Context.Kind -eq 'Chat') {
            $parts = foreach ($entry in $result) { "--- $($entry.Label) ---`r`n$($entry.Answer)" }
            $Context.Answer.Text = if ($parts) { $parts -join "`r`n`r`n" } else { 'No response was returned.' }
            $Context.Status.Text = 'Finished. Review each answer before taking action.'
        }
        elseif (!$stopped -and $Context.Kind -eq 'PortableList') {
            $Context.PortableFiles.Items.Clear()
            foreach ($name in $result) {
                if ($name -is [string] -and $name -and $name.Length -le 180 -and $name -notmatch '[\x00-\x1f\x7f]') {
                    [void] $Context.PortableFiles.Items.Add($name)
                }
            }
            if ($Context.PortableFiles.Items.Count) {
                $Context.PortableFiles.SelectedIndex = 0
                $Context.Status.Text = 'Select a portable model and start it. The runtime must also be present.'
            }
            else { $Context.Status.Text = 'No portable model files found. Supply a compatible runtime and GGUF model in the Pulse ai folders.' }
        }
        elseif (!$stopped -and $Context.Kind -eq 'PortableStart') {
            if (!$result.Count -or !$result[0]) { throw 'Portable runtime did not return a handle.' }
            $state.PortableAI = if ($Context.PortableOwnership.Handle) { $Context.PortableOwnership.Handle } else { $result[0] }
            $Context.QueuePortableRefresh = $true
            $Context.Status.Text = 'Portable runtime started. Finding its available model...'
        }
        elseif (!$stopped -and $Context.Kind -eq 'PortableStop') {
            $state.PortableAI = $null
            for ($i = $Context.Models.Items.Count - 1; $i -ge 0; $i--) {
                if ($Context.Models.Items[$i].Runtime -eq 'Pulse portable') { $Context.Models.Items.RemoveAt($i) }
            }
            $Context.Status.Text = 'Portable runtime stopped.'
        }
    }
    catch {
        if (!$stopped) {
            if ($Context.Kind -eq 'PortableStart' -and $Context.PortableOwnership.Handle) {
                $state.PortableAI = $Context.PortableOwnership.Handle
                $Context.Status.Text = 'The portable model did not start successfully and may still be running. Use Stop portable model to retry.'
            }
            else { $Context.Status.Text = if ($Context.Kind -in 'PortableList', 'PortableStart') {
                'Portable setup is unavailable. Check the runtime and model files in the Pulse ai folders.'
            } elseif ($Context.Kind -eq 'PortableStop') {
                'The portable model could not be stopped. Try again.'
            } elseif ($Context.Kind -eq 'Models') {
                Get-AssistantModelHelp
            } else { 'The local request failed. Check that the model is running and try again.' } }
        }
    }
    finally {
        $Context.Timer.Stop()
        $Context.Worker.Dispose()
        $Context.Worker = $null
        $Context.Handle = $null
        $Context.StopHandle = $null
        $Context.RequestControl = $null
        $Context.PortableOwnership = $null
        $Context.Stopping = $false
        Set-AssistantBusy $Context $false
    }
    if ($stopped -and !$Context.CloseAfterStop) { $Context.Status.Text = 'Request stopped.' }
    if ($Context.CloseAfterStop) { $Context.CanClose = $true; $Context.Dialog.Close() }
    elseif ($Context.QueuePortableRefresh) {
        $Context.QueuePortableRefresh = $false
        try {
            $Context.RequestRuntime = 'Pulse portable'
            $Context.RequestControl = New-LocalAIRequestControl
            Start-AssistantWork $Context $assistantModelsJob @($appRoot, 'Pulse portable', [bool] $SelfTest, $state.PortableAI, $Context.RequestControl) 'Models'
        }
        catch { $Context.Status.Text = 'Portable model started, but its model list was unavailable. Try Refresh models.' }
    }
}

function Show-PulseAssistant {
    try {
        $dialog = Import-Layout 'Assistant'
        $dialog.Resources.MergedDictionaries.Add($window.Resources)
        $dialog.Owner = $window
        $dialog.Height = [math]::Max($dialog.MinHeight, [math]::Min($dialog.Height, [Windows.SystemParameters]::WorkArea.Height - 20))
        $ctx = @{ Dialog = $dialog; Worker = $null; Stopping = $false; CloseAfterStop = $false; CanClose = $false }
        foreach ($name in 'RefreshModels', 'Models', 'Question', 'IncludeReadings', 'RefreshPreview',
                           'Ask', 'CancelRequest', 'Status', 'Answer', 'Preview', 'Processes', 'Services', 'Connectivity', 'Maintenance',
                           'PortablePanel', 'FindPortable', 'PortableFiles', 'StartPortable', 'StopPortable') {
            $ctx[$name] = $dialog.FindName($name)
        }
        $ctx.PortablePanel.Visibility = 'Visible'
        $ctx.Timer = [Windows.Threading.DispatcherTimer]::new()
        $ctx.Timer.Interval = [TimeSpan]::FromMilliseconds(200)
        $ctx.Timer.Add_Tick({ Receive-AssistantWork $ctx })
        $refreshPreview = {
            $sample = if ($state.History.Count) { $state.History[-1] } else { $null }
            $status = if ($state.Connectivity -and $state.Connectivity.Access.Text -match ' /   (.*)$') { $Matches[1] } else { '' }
            $ctx.Preview.Text = Get-AssistantReadings $sample $status
        }
        $ctx.RefreshPreview.Add_Click($refreshPreview)
        $ctx.RefreshModels.Add_Click({
            if ($SelfTest) { $ctx.Status.Text = 'Local AI requests are disabled in self-test mode.'; return }
            try {
                $ctx.RequestRuntime = 'Pulse portable'
                if (!$state.PortableAI) { throw 'Start the portable runtime first.' }
                $ctx.Status.Text = 'Checking the running model...'
                $ctx.RequestControl = New-LocalAIRequestControl
                Start-AssistantWork $ctx $assistantModelsJob @($appRoot, $ctx.RequestRuntime, [bool] $SelfTest, $state.PortableAI, $ctx.RequestControl) 'Models'
            }
            catch { $ctx.Status.Text = Get-AssistantModelHelp }
        })
        $ctx.FindPortable.Add_Click({
            if ($SelfTest) { $ctx.Status.Text = 'Portable AI requests are disabled in self-test mode.'; return }
            try {
                $ctx.Status.Text = 'Checking the Pulse model folder...'
                Start-AssistantWork $ctx $assistantPortableListJob @($appRoot) 'PortableList'
            }
            catch { $ctx.Status.Text = 'Portable setup is unavailable. Check the Pulse ai folders.' }
        })
        $ctx.StartPortable.Add_Click({
            if ($SelfTest) { $ctx.Status.Text = 'Portable AI requests are disabled in self-test mode.'; return }
            if ($state.PortableAI) { $ctx.Status.Text = 'A Pulse portable model is already running. Stop it before starting another.'; return }
            if (!$ctx.PortableFiles.SelectedItem) { $ctx.Status.Text = 'Find and select a portable model first.'; return }
            try {
                $ctx.Status.Text = 'Starting the selected portable model...'
                $ctx.PortableOwnership = [hashtable]::Synchronized(@{ Handle = $null })
                Start-AssistantWork $ctx $assistantPortableStartJob @($appRoot, [string] $ctx.PortableFiles.SelectedItem, $ctx.PortableOwnership) 'PortableStart'
            }
            catch { $ctx.Status.Text = 'Portable setup is unavailable. Check the Pulse ai folders.' }
        })
        $ctx.StopPortable.Add_Click({
            if ($SelfTest) { $ctx.Status.Text = 'Portable AI requests are disabled in self-test mode.'; return }
            if (!$state.PortableAI) { $ctx.Status.Text = 'No Pulse portable model is running.'; return }
            try {
                $ctx.Status.Text = 'Stopping the portable model...'
                Start-AssistantWork $ctx $assistantPortableStopJob @($appRoot, $state.PortableAI) 'PortableStop'
            }
            catch { $ctx.Status.Text = 'The portable model could not be stopped.' }
        })
        $ctx.Ask.Add_Click({
            if ($SelfTest) { $ctx.Status.Text = 'Local AI requests are disabled in self-test mode.'; return }
            if ([string]::IsNullOrWhiteSpace($ctx.Question.Text)) {
                $ctx.Status.Text = 'Enter a question before asking the AI.'
                return
            }
            if ($ctx.Models.SelectedItems.Count -eq 0) {
                $ctx.Status.Text = if ($ctx.Models.Items.Count) {
                    'Select a model in the ready models list, then ask your question.'
                } elseif (!$state.PortableAI) {
                    'Select Start selected model, wait for it to be ready, then ask your question.'
                } else {
                    'No models are ready. Select Refresh models, then select an available model.'
                }
                return
            }
            if ($ctx.Models.SelectedItems.Count -gt 1) {
                $ctx.Status.Text = 'Select a model.'
                return
            }
            try {
                $models = @($ctx.Models.SelectedItems | ForEach-Object { [pscustomobject] @{ Runtime = $_.Runtime; Name = $_.Name; Label = $_.Label } })
                if (@($models | Where-Object { $_.Runtime -eq 'Pulse portable' }).Count -and !$state.PortableAI) {
                    $ctx.Status.Text = 'Start the Pulse portable model before asking it.'
                    return
                }
                $prompt = New-AssistantPrompt $ctx.Question.Text ([bool] $ctx.IncludeReadings.IsChecked) $ctx.Preview.Text
                $ctx.Answer.Clear()
                $ctx.Status.Text = 'Asking the model. This can take several minutes.'
                $ctx.RequestControl = New-LocalAIRequestControl
                Start-AssistantWork $ctx $assistantChatJob @($appRoot, [object[]] $models, $prompt, [bool] $SelfTest, $state.PortableAI, $ctx.RequestControl) 'Chat'
            }
            catch { $ctx.Status.Text = 'The request could not be started. Check the question and try again.' }
        })
        $ctx.CancelRequest.Add_Click({ Stop-AssistantWork $ctx })
        foreach ($name in 'Processes', 'Services', 'Connectivity', 'Maintenance') {
            $button = $ctx[$name]
            $button.Tag = $name
            $button.Add_Click({ $dialog.Close(); Show-Page $this.Tag })
        }
        $dialog.Add_Closing({
            param ($sender, $eventArgs)
            if ($ctx.Worker -and !$ctx.CanClose) { $eventArgs.Cancel = $true; Stop-AssistantWork $ctx $true }
        })
        $dialog.Add_Closed({ $ctx.Timer.Stop() })
        ## Finding local filenames does not start a model or send information.
        ## It lets the bundled model be ready to select without extra setup.
        $dialog.Add_ContentRendered({
            if ($SelfTest -or $ctx.Worker) { return }
            try {
                $ctx.Status.Text = 'Finding portable model files...'
                ## A portable server can outlive this dialog. Rebuild the ready
                ## list after finding files when the user reopens the window.
                $ctx.QueuePortableRefresh = [bool] $state.PortableAI
                Start-AssistantWork $ctx $assistantPortableListJob @($appRoot) 'PortableList'
            }
            catch { $ctx.QueuePortableRefresh = $false; $ctx.Status.Text = 'Could not list portable models. Use Find portable models to try again.' }
        })
        & $refreshPreview
        [void] $dialog.ShowDialog()
    }
    catch {
        Write-PulseError -Category Interface -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
        Show-Notice 'Could not open the AI assistant. Check the Pulse files and try again.'
    }
}
