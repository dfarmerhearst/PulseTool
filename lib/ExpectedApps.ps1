## Expected application names are literal text. The comparison uses only the
## software snapshot already collected by the Applications page; it never
## starts an installer or checks executable contents or licenses.
function ConvertFrom-ExpectedAppLines {
    param ([string] $Text)
    $names = [Collections.Generic.List[string]]::new()
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($line in ($Text -split '\r?\n')) {
        $name = $line.Trim()
        if (!$name) { continue }
        if ($name.Length -gt 120 -or $name -match '[\x00-\x1f]') { throw 'Each name must be at most 120 characters on one line.' }
        if ($seen.Add($name)) { $names.Add($name) }
        if ($names.Count -gt 100) { throw 'Use at most 100 application names.' }
    }
    return $names.ToArray()
}

function Read-ExpectedApps {
    param ([string] $Directory)
    $file = Join-Path $Directory 'expected-apps.json'
    if (![IO.File]::Exists($file)) { return }
    if (([IO.FileInfo] $file).Length -gt 65536) { throw 'The saved expected-apps list is too large.' }
    $data = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file))
    if ($null -eq $data) { return }
    foreach ($value in @($data)) {
        if ($value -isnot [string] -or $value -match '[\r\n]') { throw 'The saved expected-apps list is invalid.' }
    }
    return ConvertFrom-ExpectedAppLines (@($data) -join "`n")
}

function Save-ExpectedApps {
    param ([string] $Directory, [string[]] $Names)
    ## Each array entry must remain one name. Do not silently turn embedded
    ## line breaks into additional entries when this function is called.
    foreach ($name in @($Names)) {
        if ($name -match '[\r\n]') { throw 'Each application name must be on one line.' }
    }
    $valid = @(ConvertFrom-ExpectedAppLines (@($Names) -join "`n"))
    [IO.Directory]::CreateDirectory($Directory) | Out-Null
    [IO.File]::WriteAllText((Join-Path $Directory 'expected-apps.json'), (ConvertTo-Json -InputObject $valid))
}

function Compare-ExpectedApps {
    param ([string[]] $Names, [object[]] $InstalledRows, [bool] $Available)
    $installed = @{}
    if ($Available) {
        foreach ($row in $InstalledRows) {
            $name = ([string] $row.Application).Trim()
            if ($name -and !$installed.ContainsKey($name)) { $installed[$name] = $row }
        }
    }
    foreach ($name in $Names) {
        $row = if ($Available) { $installed[$name] }
        [pscustomobject] @{
            Application = $name
            Result = if (!$Available) { 'Unavailable' } elseif ($row) { 'Found' } else { 'Not found in available list' }
            Details = if (!$Available) { 'Refresh the Applications page and try again.' }
                      elseif ($row -and $row.Version) { "Windows reports version $($row.Version)." }
                      elseif ($row) { 'Listed by Windows; version unavailable.' }
                      else { 'Windows inventory can be incomplete. Check with IT.' }
        }
    }
}

function Show-ExpectedApps {
    try {
        $dialog = Import-Layout 'ExpectedApps'
        $dialog.Resources.MergedDictionaries.Add($window.Resources)
        $dialog.Owner = $window
        $dialog.Height = [math]::Max($dialog.MinHeight, [math]::Min($dialog.Height, [Windows.SystemParameters]::WorkArea.Height - 20))
        $inputBox = $dialog.FindName('Names')
        $results = $dialog.FindName('Results')
        $status = $dialog.FindName('Status')
        $canCompare = $state.View -eq 'Software' -and !$state.TableRequest -and !$state.Work.Table -and
                      $ui.RowCount.Text -ne 'Unavailable' -and $null -ne $state.TableTime
        $installed = if ($canCompare) { @($state.Rows) } else { @() }
        try {
            if (!$SelfTest) { $inputBox.Text = (@(Read-ExpectedApps $state.DataPath) -join [Environment]::NewLine) }
        }
        catch { $status.Text = 'Could not read the saved list. Check the Pulse data folder.' }
        $dialog.FindName('Check').Add_Click({
            try {
                $names = @(ConvertFrom-ExpectedAppLines $inputBox.Text)
                $results.ItemsSource = @(Compare-ExpectedApps $names $installed $canCompare)
                $status.Text = if (!$names.Count) { 'Enter one expected application name per line.' }
                               elseif (!$canCompare) { 'Application inventory is unavailable or still loading. Close this window, refresh Applications, and try again.' }
                               else { 'Compared with the Applications snapshot. A missing name does not prove an app is absent.' }
            }
            catch { $status.Text = 'Check the list: use up to 100 names, each at most 120 characters.' }
        })
        $dialog.FindName('Save').Add_Click({
            try {
                $names = @(ConvertFrom-ExpectedAppLines $inputBox.Text)
                if (!$SelfTest) { Save-ExpectedApps $state.DataPath $names }
                $status.Text = if ($SelfTest) { 'Saving is disabled during the self-test.' } else { 'List saved locally for this Windows account.' }
            }
            catch { $status.Text = 'Could not save the list. Check the names and access to the Pulse data folder.' }
        })
        [void] $dialog.ShowDialog()
    }
    catch {
        Write-PulseError -Category Interface -Exception $_.Exception -Directory $state.DataPath -Disabled:$SelfTest
        Show-Notice 'Could not open the expected apps list. Check the Pulse files and try again.'
    }
}
