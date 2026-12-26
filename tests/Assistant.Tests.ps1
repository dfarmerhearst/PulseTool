## Offline UI and handoff tests. The fake backend never opens a socket.
& {
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
    $root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    . (Join-Path $root 'lib\Assistant.ps1')
    if ((Get-AssistantModelHelp) -notmatch 'portable model' -or (Get-AssistantModelHelp -NoModels $true) -notmatch 'portable model') {
        throw 'Portable model guidance is missing.'
    }
    $sample = [pscustomobject] @{
        Timestamp = [datetime] '2026-01-02T10:00:00'; CpuPercent = 0; MemoryPercent = 37.2
        SystemDrivePercent = 90; ComputerName = 'PRIVATE-COMPUTER'; UserName = 'PRIVATE-USER'
        AdapterRates = @([pscustomobject] @{ Name = 'PRIVATE-ADAPTER' })
    }
    $preview = Get-AssistantReadings $sample 'Internet access'
    if ($preview -match 'PRIVATE-' -or $preview -notmatch 'CPU use: 0%' -or $preview -notmatch 'Memory use: 37') {
        throw 'Readings preview disclosed unrelated fields or lost a valid measurement.'
    }
    $withoutReadings = New-AssistantPrompt 'What should I check?' $false $preview
    if ($withoutReadings -ne 'What should I check?' -or $withoutReadings -match 'CPU use') { throw 'Unchecked readings were included in the request.' }
    $withReadings = New-AssistantPrompt 'What should I check?' $true $preview
    if ($withReadings -notmatch 'CPU use: 0%' -or $withReadings -notmatch 'What should I check') { throw 'Approved readings were omitted from the request.' }
    foreach ($question in '', ('x' * 4001)) {
        $rejected = $false
        try { New-AssistantPrompt $question $false $preview | Out-Null } catch { $rejected = $true }
        if (!$rejected) { throw 'Invalid assistant question was accepted.' }
    }

    $temporary = Join-Path ([IO.Path]::GetTempPath()) ('pulse-assistant-test-' + [guid]::NewGuid().ToString('N'))
    $fakeLib = Join-Path $temporary 'lib'
    $fakeClient = Join-Path $fakeLib 'LocalAIClient.ps1'
    $fakePortable = Join-Path $fakeLib 'PortableAI.ps1'
    try {
        [IO.Directory]::CreateDirectory($fakeLib) | Out-Null
        $fakeSource = @'
function Get-LocalAIModels {
    param ($Runtime, [switch] $SelfTest, $PortableHandle, $RequestControl)
    if ($SelfTest) { throw 'Offline guard.' }
    if ($Runtime -ne 'Pulse portable') { throw 'Only the portable runtime is supported in this test.' }
    'pulse-local'
}
function Invoke-LocalAIChat {
    param ($Runtime, $Model, $Prompt, [switch] $SelfTest, $PortableHandle, $RequestControl)
    if ($SelfTest) { throw 'Offline guard.' }
    if ($Model -eq 'second-model') { throw 'PRIVATE-ERROR-MUST-NOT-APPEAR' }
    if ($Prompt -eq 'Cancel this request') {
        while (!$RequestControl.Cancelled) { Start-Sleep -Milliseconds 100 }
        throw 'Stopped.'
    }
    return "Untrusted answer for $Model. Request: $Prompt"
}
'@
        [IO.File]::WriteAllText($fakeClient, $fakeSource)
        $fakePortableSource = @'
function Get-PortableAIModels { param ($AppRoot) 'demo.gguf'; 'second.gguf'; 'third.gguf' }
function Start-PortableAI {
    param ($AppRoot, $ModelFile, $OwnershipSlot)
    Start-Sleep -Milliseconds 800
    $handle = @{ ModelFile = $ModelFile; Example = $true; FailStop = $false }
    $OwnershipSlot.Handle = $handle
    if ($ModelFile -eq 'failed.gguf') { throw 'Simulated failed startup with retained process.' }
    return $handle
}
function Stop-PortableAI { param ($Handle) if ($Handle.FailStop) { throw 'Simulated stop failure.' } }
'@
        [IO.File]::WriteAllText($fakePortable, $fakePortableSource)
        $models = @(
            [pscustomobject] @{ Runtime = 'Pulse portable'; Name = 'first-model'; Label = 'Pulse portable / first-model' }
            [pscustomobject] @{ Runtime = 'Pulse portable'; Name = 'second-model'; Label = 'Pulse portable / second-model' }
        )
        $answers = @(& $assistantChatJob $temporary $models 'Example question' $false $null)
        if ($answers.Count -ne 2 -or !$answers[0].Success -or $answers[1].Success -or
            $answers[0].Answer -notmatch 'Example question' -or $answers[1].Answer -match 'PRIVATE-ERROR') {
            throw 'Multi-model responses or generic error handling failed.'
        }

        ## Exercise the real modal with a fake service in a background
        ## runspace. It returns text only and cannot reach a real AI server.
        $appRoot = $temporary
        $state = @{ History = @($sample); Connectivity = @{ Access = [pscustomobject] @{ Text = 'Windows reports   /   Internet access' } } }
        $SelfTest = $false
        $window = [Windows.Window]::new()
        $window.WindowStartupLocation = 'Manual'; $window.Left = -32000; $window.Top = -32000
        $window.ShowInTaskbar = $false; $window.ShowActivated = $false; $window.Show()
        $script:assistantFailure = $null; $script:assistantComplete = $false; $script:assistantStep = 0
        function Write-PulseError { param ($Category, $Exception, $Directory, [switch] $Disabled) $script:assistantFailure = 'The assistant window failed.' }
        function Show-Notice { param ($Message) $script:assistantFailure = $Message }
        function Show-Page { param ($Page) throw 'No page should open during this test.' }
        function Import-Layout {
            param ($Name)
            if ($Name -ne 'Assistant') { throw 'Unexpected layout.' }
            [xml] $markup = Get-Content -LiteralPath (Join-Path $root 'ui\Assistant.xaml') -Raw
            $reader = [System.Xml.XmlNodeReader]::new($markup)
            try { $script:assistantDialog = [Windows.Markup.XamlReader]::Load($reader) }
            finally { $reader.Close() }
            $script:assistantDialog.WindowStartupLocation = 'Manual'
            $script:assistantDialog.Left = -32000; $script:assistantDialog.Top = -32000; $script:assistantDialog.ShowActivated = $false
            return $script:assistantDialog
        }
        $timer = [Windows.Threading.DispatcherTimer]::new()
        $timer.Interval = [TimeSpan]::FromMilliseconds(100)
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $timer.Add_Tick({
            try {
                $dialog = $script:assistantDialog
                if ($watch.Elapsed.TotalSeconds -gt 20) { throw 'Assistant UI test timed out.' }
                switch ($script:assistantStep) {
                    0 {
                        if ($dialog.FindName('IncludeReadings').IsChecked) { throw 'Readings should be opt-in.' }
                        if (!$dialog.FindName('StartPortable').IsEnabled -or !$dialog.FindName('PortableFiles').SelectedItem) { break }
                        if ($dialog.FindName('Runtime')) { throw 'The unused service selector was not removed.' }
                        if ($dialog.FindName('PortableFiles').Items.Count -ne 3) { throw 'The portable model choices were not found.' }
                        if ($state.PortableAI) { throw 'The portable model started without the user requesting it.' }
                        $dialog.FindName('StartPortable').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                        $script:assistantStep = 1
                    }
                    1 {
                        $list = $dialog.FindName('Models')
                        if ($list.SelectedItems.Count -ne 1 -or !$dialog.FindName('Ask').IsEnabled) { break }
                        $dialog.FindName('Question').Text = 'Example question'
                        $dialog.FindName('Ask').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                        $script:assistantStep = 2
                    }
                    2 {
                        if (!$dialog.FindName('Ask').IsEnabled) { break }
                        $answer = $dialog.FindName('Answer').Text
                        if ($answer -notmatch 'pulse-local' -or $answer -notmatch 'Example question' -or
                            $answer -match 'CPU use' -or $answer -match 'PRIVATE-ERROR') { throw 'Assistant UI did not show the portable model answer.' }
                        $dialog.FindName('Question').Text = 'Cancel this request'
                        $dialog.FindName('Ask').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                        $script:assistantStep = 3
                    }
                    3 {
                        if (!$dialog.FindName('CancelRequest').IsEnabled) { throw 'The running request did not enable Stop.' }
                        $dialog.FindName('CancelRequest').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                        $script:assistantStep = 4
                    }
                    4 {
                        if (!$dialog.FindName('Ask').IsEnabled) { break }
                        if ($dialog.FindName('Status').Text -ne 'Request stopped.') { throw 'Request cancellation did not finish.' }
                        $script:assistantComplete = $true
                        $timer.Stop(); $dialog.Close()
                    }
                }
            }
            catch { $script:assistantFailure = $_.Exception.Message; $timer.Stop(); if ($dialog) { $dialog.Close() } }
        })
        try {
            $timer.Start()
            Show-PulseAssistant
            if ($script:assistantFailure) { throw $script:assistantFailure }
            if (!$script:assistantComplete) { throw 'Assistant UI did not finish the offline test.' }
        }
        finally { $timer.Stop(); $state.PortableAI = $null }

        ## Reopening the assistant must rediscover a model already started by
        ## this Pulse session, so it is ready to ask without another start.
        $state.PortableAI = @{ ModelFile = 'demo.gguf'; Example = $true }
        $script:assistantComplete = $false
        $reopenTimer = [Windows.Threading.DispatcherTimer]::new()
        $reopenTimer.Interval = [TimeSpan]::FromMilliseconds(100)
        $reopenWatch = [Diagnostics.Stopwatch]::StartNew()
        $reopenTimer.Add_Tick({
            try {
                if ($reopenWatch.Elapsed.TotalSeconds -gt 20) { throw 'Reopening assistant timed out.' }
                $dialog = $script:assistantDialog
                $list = $dialog.FindName('Models')
                if ($list.SelectedItems.Count -ne 1 -or !$dialog.FindName('Ask').IsEnabled) { return }
                if ($list.SelectedItems[0].Name -ne 'pulse-local') { throw 'Reopened assistant did not select the running model.' }
                $script:assistantComplete = $true
                $reopenTimer.Stop(); $dialog.Close()
            }
            catch { $script:assistantFailure = $_.Exception.Message; $reopenTimer.Stop(); if ($dialog) { $dialog.Close() } }
        })
        try {
            $reopenTimer.Start(); Show-PulseAssistant
            if ($script:assistantFailure) { throw $script:assistantFailure }
            if (!$script:assistantComplete) { throw 'Reopening did not restore the portable model.' }
        }
        finally { $reopenTimer.Stop(); $state.PortableAI = $null }

        ## A close request during portable startup must wait until the owned
        ## process handle reaches the UI; otherwise the server could be orphaned.
        $script:assistantComplete = $false; $script:assistantStep = 0
        $raceTimer = [Windows.Threading.DispatcherTimer]::new()
        $raceTimer.Interval = [TimeSpan]::FromMilliseconds(100)
        $raceWatch = [Diagnostics.Stopwatch]::StartNew()
        $raceTimer.Add_Tick({
            try {
                $dialog = $script:assistantDialog
                if ($raceWatch.Elapsed.TotalSeconds -gt 20) { throw 'Portable ownership test timed out.' }
                switch ($script:assistantStep) {
                    0 {
                        if (!$dialog.FindName('StartPortable').IsEnabled -or !$dialog.FindName('PortableFiles').SelectedItem) { break }
                        $dialog.FindName('Ask').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                        if ($dialog.FindName('Status').Text -notmatch 'Enter a question') { throw 'Empty question guidance was not shown.' }
                        $dialog.FindName('Question').Text = 'Can you check for issues?'
                        $dialog.FindName('Ask').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                        if ($dialog.FindName('Status').Text -notmatch 'Start selected model') { throw 'Unstarted model guidance was not shown.' }
                        $dialog.FindName('StartPortable').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                        if ($dialog.FindName('CancelRequest').IsEnabled) { throw 'Portable startup should not permit cancellation before handle transfer.' }
                        $dialog.Close()
                        if (!$dialog.IsVisible -or $dialog.FindName('Status').Text -notmatch 'Please wait') { throw 'Closing during portable startup did not wait.' }
                        $script:assistantStep = 1
                    }
                    1 {
                        if (!$state.PortableAI -or !$dialog.FindName('Ask').IsEnabled) { break }
                        if ($dialog.FindName('Models').SelectedItems.Count -ne 1) { throw 'Started portable model was not selected.' }
                        $state.PortableAI.FailStop = $true
                        $dialog.FindName('StopPortable').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                        $script:assistantStep = 2
                    }
                    2 {
                        if (!$dialog.FindName('Ask').IsEnabled) { break }
                        if (!$state.PortableAI -or $dialog.FindName('Status').Text -notmatch 'could not be stopped') { throw 'Stop failure lost the process handle.' }
                        $state.PortableAI.FailStop = $false
                        $dialog.FindName('StopPortable').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                        $script:assistantStep = 3
                    }
                    3 {
                        if ($state.PortableAI -or !$dialog.FindName('Ask').IsEnabled) { break }
                        $dialog.FindName('PortableFiles').SelectedItem = 'second.gguf'
                        $dialog.FindName('StartPortable').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                        $script:assistantStep = 4
                    }
                    4 {
                        if (!$state.PortableAI -or !$dialog.FindName('Ask').IsEnabled) { break }
                        if ($state.PortableAI.ModelFile -ne 'second.gguf') { throw 'The selected second model did not start.' }
                        $dialog.FindName('StopPortable').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                        $script:assistantStep = 5
                    }
                    5 {
                        if ($state.PortableAI -or !$dialog.FindName('Ask').IsEnabled) { break }
                        $script:assistantComplete = $true
                        $raceTimer.Stop(); $dialog.Close()
                    }
                }
            }
            catch { $script:assistantFailure = $_.Exception.Message; $raceTimer.Stop(); if ($dialog) { $dialog.Close() } }
        })
        try {
            $raceTimer.Start()
            Show-PulseAssistant
            if ($script:assistantFailure) { throw $script:assistantFailure }
            if (!$script:assistantComplete) { throw 'Portable ownership test did not finish.' }
        }
        finally { $raceTimer.Stop() }

        ## Failed startup can still leave an owned process if cleanup failed.
        ## Retain that handle so the user can explicitly retry stopping it.
        $script:assistantComplete = $false; $script:assistantStep = 0
        $failureTimer = [Windows.Threading.DispatcherTimer]::new()
        $failureTimer.Interval = [TimeSpan]::FromMilliseconds(100)
        $failureWatch = [Diagnostics.Stopwatch]::StartNew()
        $failureTimer.Add_Tick({
            try {
                $dialog = $script:assistantDialog
                if ($failureWatch.Elapsed.TotalSeconds -gt 20) { throw 'Failed startup ownership test timed out.' }
                switch ($script:assistantStep) {
                    0 {
                        if (!$dialog.FindName('StartPortable').IsEnabled -or !$dialog.FindName('PortableFiles').SelectedItem) { break }
                        $files = $dialog.FindName('PortableFiles')
                        [void] $files.Items.Add('failed.gguf')
                        $files.SelectedItem = 'failed.gguf'
                        $dialog.FindName('StartPortable').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                        $script:assistantStep = 1
                    }
                    1 {
                        if (!$dialog.FindName('Ask').IsEnabled) { break }
                        if (!$state.PortableAI -or $state.PortableAI.ModelFile -ne 'failed.gguf' -or
                            $dialog.FindName('Status').Text -notmatch 'may still be running') { throw 'Failed startup lost the retained process handle.' }
                        $dialog.FindName('StopPortable').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                        $script:assistantStep = 2
                    }
                    2 {
                        if ($state.PortableAI -or !$dialog.FindName('Ask').IsEnabled) { break }
                        $script:assistantComplete = $true
                        $failureTimer.Stop(); $dialog.Close()
                    }
                }
            }
            catch { $script:assistantFailure = $_.Exception.Message; $failureTimer.Stop(); if ($dialog) { $dialog.Close() } }
        })
        try {
            $failureTimer.Start()
            Show-PulseAssistant
            if ($script:assistantFailure) { throw $script:assistantFailure }
            if (!$script:assistantComplete) { throw 'Failed startup ownership test did not finish.' }
        }
        finally { $failureTimer.Stop() }

        ## Even explicit clicks must not start a runtime or call a provider
        ## when the app's read-only self-test flag is active.
        $SelfTest = $true
        $script:assistantComplete = $false
        $guardTimer = [Windows.Threading.DispatcherTimer]::new()
        $guardTimer.Interval = [TimeSpan]::FromMilliseconds(100)
        $guardTimer.Add_Tick({
            $guardTimer.Stop()
            try {
                $dialog = $script:assistantDialog
                if ($dialog.FindName('Runtime')) { throw 'The unused service selector was not removed.' }
                foreach ($name in 'FindPortable', 'StartPortable', 'RefreshModels', 'Ask', 'StopPortable') {
                    $dialog.FindName($name).RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
                    if ($dialog.FindName('Status').Text -notmatch 'disabled in self-test') { throw "Self-test did not block $name." }
                }
                if ($dialog.FindName('Models').Items.Count -or $state.PortableAI) { throw 'Self-test started a local AI request.' }
                $script:assistantComplete = $true
            }
            catch { $script:assistantFailure = $_.Exception.Message }
            finally { if ($dialog) { $dialog.Close() } }
        })
        try {
            $guardTimer.Start()
            Show-PulseAssistant
            if ($script:assistantFailure) { throw $script:assistantFailure }
            if (!$script:assistantComplete) { throw 'Assistant self-test guard did not finish.' }
        }
        finally { $guardTimer.Stop(); $window.Close() }
    }
    finally {
        if ([IO.File]::Exists($fakeClient)) { [IO.File]::Delete($fakeClient) }
        if ([IO.File]::Exists($fakePortable)) { [IO.File]::Delete($fakePortable) }
        if ([IO.Directory]::Exists($fakeLib)) { [IO.Directory]::Delete($fakeLib) }
        if ([IO.Directory]::Exists($temporary)) { [IO.Directory]::Delete($temporary) }
    }
    'Assistant preview, opt-in readings, portable model selection and offline UI passed.'
}
