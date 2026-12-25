## Invented application names and a temporary local file; no Windows inventory queries.
& {
    $ErrorActionPreference = 'Stop'
    $appRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    . (Join-Path $appRoot 'lib\ExpectedApps.ps1')
    $tempDirectory = Join-Path ([IO.Path]::GetTempPath()) ('pulse-apps-' + [guid]::NewGuid().ToString('N'))
    $file = Join-Path $tempDirectory 'expected-apps.json'
    try {
        $names = @(ConvertFrom-ExpectedAppLines "Example Editor`r`nexample editor`r`nOther App")
        if ($names.Count -ne 2) { throw 'Expected names were not deduplicated.' }
        Save-ExpectedApps $tempDirectory $names
        $loaded = @(Read-ExpectedApps $tempDirectory)
        if ($loaded.Count -ne 2 -or $loaded[0] -ne 'Example Editor') { throw 'Saved expected names did not round-trip.' }
        $rejected = $false
        try { Save-ExpectedApps $tempDirectory @("Example Editor`nUnexpected App") } catch { $rejected = $true }
        if (!$rejected -or @(Read-ExpectedApps $tempDirectory).Count -ne 2) { throw 'An embedded line break changed the saved list.' }
        $installed = @([pscustomobject] @{ Application = 'EXAMPLE EDITOR'; Version = '1.0' })
        $rows = @(Compare-ExpectedApps $loaded $installed $true)
        if ($rows[0].Result -ne 'Found' -or $rows[1].Result -ne 'Not found in available list') { throw 'Exact name comparison failed.' }
        if ((Compare-ExpectedApps @('Example Editor') $installed $false).Result -ne 'Unavailable') { throw 'Unavailable inventory was treated as a missing app.' }
        $rejected = $false
        try { ConvertFrom-ExpectedAppLines ('x' * 121) | Out-Null } catch { $rejected = $true }
        if (!$rejected) { throw 'Oversized names were accepted.' }
        $rejected = $false
        try { ConvertFrom-ExpectedAppLines ((1..101 | ForEach-Object { "App $_" }) -join "`n") | Out-Null } catch { $rejected = $true }
        if (!$rejected) { throw 'Too many names were accepted.' }
        [IO.File]::WriteAllText($file, '{"unexpected":true}')
        $rejected = $false
        try { Read-ExpectedApps $tempDirectory | Out-Null } catch { $rejected = $true }
        if (!$rejected) { throw 'Malformed local list was accepted.' }
        Save-ExpectedApps $tempDirectory @()
        if (@(Read-ExpectedApps $tempDirectory).Count -ne 0) { throw 'Empty list did not round-trip.' }
    }
    finally {
        if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) }
        if ([IO.Directory]::Exists($tempDirectory)) { [IO.Directory]::Delete($tempDirectory) }
    }

    ## Exercise the actual modal and check button with an invented snapshot.
    Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
    $SelfTest = $true
    $state = @{ View = 'Software'; TableRequest = $null; Work = @{}; TableTime = Get-Date; Rows = $installed; DataPath = '' }
    $ui = @{ RowCount = [pscustomobject] @{ Text = '1 of 1' } }
    $window = [Windows.Window]::new()
    $window.WindowStartupLocation = 'Manual'; $window.Left = -32000; $window.Top = -32000
    $window.ShowActivated = $false; $window.ShowInTaskbar = $false; $window.Show()
    $script:expectedTestError = $null
    $script:expectedTestComplete = $false
    function Write-PulseError { param ($Category, $Exception, $Directory, [switch] $Disabled) $script:expectedTestError = $Exception.ToString() }
    function Show-Notice { param ($Message) $script:expectedTestError = $Message }
    function Import-Layout {
        param ($Name)
        if ($Name -ne 'ExpectedApps') { throw 'Unexpected layout.' }
        [xml] $markup = Get-Content -LiteralPath (Join-Path $appRoot 'ui\ExpectedApps.xaml') -Raw
        $reader = [System.Xml.XmlNodeReader]::new($markup)
        try { $script:expectedTestDialog = [Windows.Markup.XamlReader]::Load($reader) }
        finally { $reader.Close() }
        $script:expectedTestDialog.WindowStartupLocation = 'Manual'
        $script:expectedTestDialog.Left = -32000; $script:expectedTestDialog.Top = -32000
        return $script:expectedTestDialog
    }
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $timer.Add_Tick({
        $timer.Stop()
        try {
            $dialog = $script:expectedTestDialog
            $dialog.FindName('Names').Text = "Example Editor`nOther App"
            $dialog.FindName('Check').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            $items = @($dialog.FindName('Results').ItemsSource)
            if ($items.Count -ne 2 -or $items[0].Result -ne 'Found' -or $items[1].Result -ne 'Not found in available list') {
                throw 'The application comparison window did not show the expected results.'
            }
            $script:expectedTestComplete = $true
        }
        catch { $script:expectedTestError = $_.Exception.Message }
        finally { $dialog.Close() }
    })
    try {
        $timer.Start(); Show-ExpectedApps
        if ($script:expectedTestError) { throw $script:expectedTestError }
        if (!$script:expectedTestComplete) { throw 'Expected-apps window did not finish its interaction check.' }
    }
    finally { $timer.Stop(); $window.Close() }
    'Expected application validation, persistence, comparison and window interaction passed.'
}
