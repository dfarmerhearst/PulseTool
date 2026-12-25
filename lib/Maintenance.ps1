## Disk analysis and Windows maintenance
##
## The first half runs in a separate PowerShell session. Functions return
## data, never screen controls. The second half handles the WPF page.

function Format-MaintenanceSize {
    param ([long] $Bytes)

    if ($Bytes -ge 1TB) { return '{0:N2} TiB' -f ($Bytes / 1TB) }
    if ($Bytes -ge 1GB) { return '{0:N2} GiB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N1} MiB' -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return '{0:N1} KiB' -f ($Bytes / 1KB) }
    return "$Bytes B"
}

function Get-MaintenanceDirectory {
    param ([string] $Path)

    ## Require a local drive letter. Reject links and junctions in every
    ## ancestor, including a path reached through a subfolder of a link.
    if ($Path -notmatch '^[a-z]:\\') { throw 'Choose a local folder on a drive with a letter.' }
    $folder = [IO.DirectoryInfo]::new($Path)
    $drive = [IO.DriveInfo]::new($folder.Root.Name)
    if ($drive.DriveType -notin 'Fixed', 'Removable') { throw 'Choose a local disk or removable drive.' }
    if (!$folder.Exists) { throw 'This folder is unavailable. Check the path and access rights.' }

    for ($parent = $folder; $null -ne $parent; $parent = $parent.Parent) {
        if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw 'Choose a local folder outside links, junctions and cloud placeholders.'
        }
    }
    return $folder
}

function Find-MaintenanceDuplicates {
    param ($ByLength, $ProgressInfo)

    ## Size is an inexpensive first check. Hash only groups of files with the
    ## same positive length. Never open a file to change it during this scan.
    $hashGroups = @{}
    $checked = 0
    foreach ($matchesBySize in $ByLength.Values) {
        if ($matchesBySize.Count -lt 2) { continue }

        foreach ($file in $matchesBySize) {
            if ($ProgressInfo.Cancel) { return }
            $ProgressInfo.Text = "Comparing files with matching sizes. $checked hashes read."
            try {
                $size = $file.Length
                $time = $file.LastWriteTimeUtc
                $file.Refresh()
                if (!$file.Exists -or $file.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                    throw 'File replaced.'
                }
                $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
                $file.Refresh()
                if (!$hash -or !$file.Exists -or $file.Length -ne $size -or $file.LastWriteTimeUtc -ne $time) {
                    throw 'File changed during the comparison.'
                }
                if (!$hashGroups[$hash]) { $hashGroups[$hash] = [Collections.Generic.List[object]]::new() }
                $hashGroups[$hash].Add($file)
                $checked++
            }
            catch { $ProgressInfo.Skipped++ }
        }
    }

    ## Matching content may be intentional, or multiple names may refer
    ## to one physical file. This list has no delete action.
    $index = 0
    foreach ($pair in ($hashGroups.GetEnumerator() | Sort-Object { $_.Value[0].Length } -Descending)) {
        if ($pair.Value.Count -lt 2) { continue }
        $index++
        foreach ($file in $pair.Value) {
            [pscustomobject] @{
                Group  = $index
                Copies = $pair.Value.Count
                Size   = Format-MaintenanceSize $file.Length
                Path   = $file.FullName
                SHA256 = $pair.Key
                _Bytes = $file.Length
            }
        }
    }
}

function Get-MaintenanceScan {
    param ([string] $Path, [switch] $Duplicates, $ProgressInfo)

    $root = Get-MaintenanceDirectory $Path
    $byLength = @{}
    $buckets = [Collections.Generic.List[object]]::new()
    $pending = [Collections.Generic.Stack[object]]::new()
    $pending.Push(@{ Folder = $root; Bucket = $null })
    $count = 0
    [long] $total = 0
    $ProgressInfo.Skipped = 0
    $limit = if ($Duplicates) { 100000 } else { 500000 }

    ## A stack lets us walk deeply nested folders without calling the
    ## function recursively. Each descendant contributes to the same top
    ## level folder. Areas on the map represent logical file sizes.
    while ($pending.Count -gt 0) {
        if ($ProgressInfo.Cancel) { return }
        $entry = $pending.Pop()
        try {
            foreach ($item in $entry.Folder.EnumerateFileSystemInfos()) {
                if ($ProgressInfo.Cancel) { return }
                if ($count -ge $limit -or $pending.Count -ge 100000 -or $buckets.Count -ge 100000) {
                    throw 'Scan limit reached. Choose a smaller folder for a complete result.'
                }
                if ($item.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline)) {
                    $ProgressInfo.Skipped++
                    continue
                }

                $bucket = $entry.Bucket
                $folder = $item -is [IO.DirectoryInfo]
                if (!$Duplicates -and !$bucket) {
                    $bucket = [pscustomobject] @{
                        Name   = $item.Name
                        Kind   = if ($folder) { 'Folder' } else { 'File' }
                        Size   = ''
                        Files  = 0
                        Path   = $item.FullName
                        _Bytes = [long] 0
                    }
                    $buckets.Add($bucket)
                }
                if ($folder) {
                    $pending.Push(@{ Folder = $item; Bucket = $bucket })
                    continue
                }

                $count++
                $total += $item.Length
                if ($count % 250 -eq 0) { $ProgressInfo.Text = "Reading folder sizes. $count files inspected." }
                if ($Duplicates) {
                    if (!$item.Length) { continue }
                    if (!$byLength[$item.Length]) { $byLength[$item.Length] = [Collections.Generic.List[object]]::new() }
                    $byLength[$item.Length].Add($item)
                }
                else {
                    $bucket.Files++
                    $bucket._Bytes += $item.Length
                }
            }
        }
        catch [System.UnauthorizedAccessException] { $ProgressInfo.Skipped++ }
        catch [System.IO.IOException] { $ProgressInfo.Skipped++ }
        catch [System.Security.SecurityException] { $ProgressInfo.Skipped++ }
    }

    if ($Duplicates) {
        $rows = @(Find-MaintenanceDuplicates $byLength $ProgressInfo)
        $summary = "$($rows.Count) matches across $count files. Empty files excluded."
    }
    else {
        foreach ($bucket in $buckets) { $bucket.Size = Format-MaintenanceSize $bucket._Bytes }
        $rows = @($buckets | Sort-Object _Bytes -Descending)
        $summary = "$(Format-MaintenanceSize $total) across $count files. Select a block to inspect it."
    }
    if ($ProgressInfo.Skipped) { $summary += " Skipped $($ProgressInfo.Skipped) linked, unreadable or changed items." }
    [pscustomobject] @{ Rows = $rows; Summary = $summary }
}

function Get-LocalTempFolder {
    ## Ignore caller-supplied folder selections for cleanup. Windows must
    ## report the ordinary per-user Temp location on a fixed local drive.
    $local = [Environment]::GetFolderPath('LocalApplicationData')
    $folder = Get-MaintenanceDirectory ([IO.Path]::Combine($local, 'Temp'))
    $actual = [IO.DirectoryInfo]::new([IO.Path]::GetTempPath())
    $drive = [IO.DriveInfo]::new($folder.Root.Name)
    if ($drive.DriveType -ne 'Fixed' -or $actual.FullName.TrimEnd('\') -ine $folder.FullName) {
        throw 'Cleanup is available only for the standard local user Temp folder.'
    }
    return $folder
}

function Get-TempCandidate {
    param ([IO.FileInfo] $File, [IO.DirectoryInfo] $Folder)

    ## Limit the preview to ordinary, idle files directly under Temp.
    ## Exclude files that Windows marks as hidden, locked down or linked.
    $File.Refresh()
    $cutoff = [datetime]::UtcNow.AddDays(-7)
    $skip = [IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReparsePoint -bor
            [IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System -bor
            [IO.FileAttributes]::ReadOnly -bor [IO.FileAttributes]::Offline

    if (!$File.Exists -or $File.DirectoryName -ine $Folder.FullName -or
        $File.Name -match '[:*?]|[. ]$' -or ($File.Attributes -band $skip) -or
        $File.CreationTimeUtc -ge $cutoff -or $File.LastWriteTimeUtc -ge $cutoff) { return }

    [pscustomobject] @{
        Name     = $File.Name
        Size     = Format-MaintenanceSize $File.Length
        Modified = $File.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')
        Path     = $File.FullName
        _Bytes   = $File.Length
        _Created = $File.CreationTimeUtc.Ticks
        _Written = $File.LastWriteTimeUtc.Ticks
    }
}

function Get-TempPreview {
    $folder = Get-LocalTempFolder
    $rows = @(foreach ($file in $folder.EnumerateFiles()) {
        try { Get-TempCandidate $file $folder }
        catch { continue }
    })
    $total = ($rows | Measure-Object -Property _Bytes -Sum).Sum
    [pscustomobject] @{
        Rows = @($rows | Sort-Object _Bytes -Descending)
        Summary = "$($rows.Count) eligible files, $(Format-MaintenanceSize $total). Select a file to review before recycling."
    }
}

function Resolve-TempCandidate {
    param ($Row)

    $folder = Get-LocalTempFolder
    if (!$Row.Name -or $Row.Name -match '[\\/:*?]|[. ]$') { throw 'Invalid temporary file name.' }
    $file = [IO.FileInfo]::new([IO.Path]::Combine($folder.FullName, $Row.Name))
    if ($file.FullName -cne $Row.Path) { throw 'Path differs from the preview.' }

    ## Compare the fresh file against the exact preview. A newer file at
    ## the same path, a redirected directory or a changed size cancels it.
    $current = Get-TempCandidate $file $folder
    if (!$current -or $current._Written -ne $Row._Written -or $current._Bytes -ne $Row._Bytes -or
        $current._Created -ne $Row._Created) {
        throw 'This item has changed. Preview the folder again.'
    }
    return $file
}

function Send-TempCandidateToBin {
    param ($Row, [switch] $Confirmed)

    if (!$Confirmed) { throw 'An explicit confirmation is required.' }

    ## Ask Windows to use its Recycle Bin and honor native cancellation.
    ## This path never accepts a directory, wildcard or bulk selection.
    Add-Type -AssemblyName Microsoft.VisualBasic
    $file = Resolve-TempCandidate $Row
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile(
        $file.FullName, 'AllDialogs', 'SendToRecycleBin', 'ThrowException'
    )
    $result = Get-TempPreview
    $result.Summary = "Windows completed the recycle request. $($result.Summary)"
    return $result
}

function Get-RestoreInventory {
    ## The restore provider reports points already maintained by Windows.
    $points = Get-CimInstance -Namespace 'root\default' -ClassName SystemRestore -OperationTimeoutSec 15 -ErrorAction Stop
    foreach ($point in ($points | Sort-Object SequenceNumber -Descending)) {
        $created = $point.CreationTime
        if ($created -is [string] -and $created -match '^\d{14}') {
            $created = [datetime]::ParseExact($created.Substring(0, 14), 'yyyyMMddHHmmss', $null)
        }
        [pscustomobject] @{
            Number = $point.SequenceNumber
            Created = if ($created -is [datetime]) { $created.ToString('yyyy-MM-dd HH:mm:ss') } else { $created }
            Description = $point.Description
        }
    }
}

function Get-MaintenanceRecovery {
    param ([switch] $Create, [switch] $Confirmed)

    if ($Create -and !$Confirmed) { throw 'Confirm the restore point first.' }
    $rows = @(Get-RestoreInventory)
    $summary = "$($rows.Count) Windows restore points reported."
    if ($Create) {
        $description = 'Pulse checkpoint ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        ## Type 12 describes a settings change. Event 100 begins the request.
        ## Windows decides whether system protection and frequency allow it.
        $arguments = @{ Description = $description; RestorePointType = [uint32] 12; EventType = [uint32] 100 }
        $reply = Invoke-CimMethod -Namespace 'root\default' -ClassName SystemRestore -MethodName CreateRestorePoint -Arguments $arguments -ErrorAction Stop
        if ($reply.ReturnValue -ne 0) { throw "Windows returned restore status $($reply.ReturnValue)." }
        $rows = @(Get-RestoreInventory)
        $summary = if ($rows.Description -contains $description) { "Created $description." }
                   else { 'No new point reported yet. Check System Protection and the Windows creation interval.' }
    }
    [pscustomobject] @{ Rows = $rows; Summary = $summary }
}

function Get-MaintenanceVerification {
    param ([switch] $Confirmed)

    if (!$Confirmed) { throw 'Confirm the file integrity check first.' }
    $command = [Diagnostics.ProcessStartInfo]::new()
    $command.FileName = [IO.Path]::Combine([Environment]::SystemDirectory, 'sfc.exe')
    $command.Arguments = '/verifyonly'
    $command.UseShellExecute = $false
    $command.CreateNoWindow = $true
    $command.RedirectStandardOutput = $true
    $command.RedirectStandardError = $true
    $command.StandardOutputEncoding = [Text.Encoding]::Unicode

    $process = [Diagnostics.Process]::Start($command)
    try {
        $stderr = $process.StandardError.ReadToEndAsync()
        $output = $process.StandardOutput.ReadToEnd().Trim()
        $process.WaitForExit()
        $details = ($output + [Environment]::NewLine + $stderr.Result).Trim()
        if (!$details) { $details = 'No text returned. Check the Windows CBS log.' }
        [pscustomobject] @{
            Rows = @()
            Text = $details
            Summary = "Windows System File Checker finished with exit code $($process.ExitCode). See its verdict below."
        }
    }
    finally { $process.Dispose() }
}

## Background work. Only the dispatcher thread below touches WPF controls.
## This worker has a fixed set of commands and never executes a folder name.
$maintenanceJob = {
    param ($Root, $Operation, $Path, $Selection, $ProgressInfo, $Confirmed)

    $ErrorActionPreference = 'Stop'
    . (Join-Path $Root 'lib\Maintenance.ps1')
    switch ($Operation) {
        'Map'        { Get-MaintenanceScan $Path -ProgressInfo $ProgressInfo }
        'Duplicates' { Get-MaintenanceScan $Path -Duplicates -ProgressInfo $ProgressInfo }
        'Preview'    { Get-TempPreview }
        'Recycle'    { Send-TempCandidateToBin $Selection -Confirmed:$Confirmed }
        'Restore'    { Get-MaintenanceRecovery }
        'Create'     { Get-MaintenanceRecovery -Create -Confirmed:$Confirmed }
        'Verify'     { Get-MaintenanceVerification -Confirmed:$Confirmed }
        default      { throw 'Unknown maintenance action.' }
    }
}

function Test-MaintenanceBusy {
    return [bool] ($state.Maintenance.Pending -and $state.Maintenance.Operation -in 'Verify', 'Create', 'Recycle')
}

function Start-MaintenanceWork {
    param (
        [ValidateSet('Map', 'Duplicates', 'Preview', 'Recycle', 'Verify', 'Create', 'Restore')]
        [string] $Operation,
        $Path, $Selection, [switch] $Confirmed, [switch] $Drill, [switch] $Back
    )

    $m = $state.Maintenance
    if ($m.Pending) { return }
    $message = switch ($Operation) {
        'Map'        { 'Measuring files and folders...' }
        'Duplicates' { 'Grouping files by size...' }
        'Preview'    { 'Checking file ages in your local Temp folder...' }
        'Recycle'    { 'Waiting for Windows to finish the recycle request...' }
        'Verify'     { 'System File Checker is verifying Windows files. This may take several minutes.' }
        'Create'     { 'Waiting for Windows to create a restore point...' }
        'Restore'    { 'Reading restore points...' }
        default      { return }
    }
    if ($Operation -in 'Create', 'Verify', 'Recycle' -and (!$Confirmed -or $SelfTest)) {
        throw 'This action requires confirmation outside the read-only test.'
    }

    $m.Operation = $Operation
    $m.Progress = [hashtable]::Synchronized(@{ Cancel = $false; Text = $message; Skipped = 0 })
    $m.Request = @{ Path = $Path; Drill = $Drill; Back = $Back }
    $m.Worker = [PowerShell]::Create()
    try {
        $m.Worker.AddScript($maintenanceJob.ToString()) | Out-Null
        foreach ($argument in @($appRoot, $Operation, $Path, $Selection, $m.Progress, [bool] $Confirmed)) {
            $m.Worker.AddArgument($argument) | Out-Null
        }
        $m.Pending = $m.Worker.BeginInvoke()
        $m.Status.Text = $message
        $m.Running.Visibility = 'Visible'
        $m.Cancel.Visibility = if ($Operation -in 'Map', 'Duplicates') { 'Visible' } else { 'Collapsed' }
        $m.Cancel.IsEnabled = $true
        foreach ($key in 'Modes', 'Action', 'Go', 'Previous', 'SelectedAction', 'Extra', 'Results', 'Map') {
            $m[$key].IsEnabled = $false
        }
    }
    catch {
        if (!$SelfTest) { Write-PulseError -Category Operation -Exception $_.Exception -Directory $state.DataPath }
        $m.Worker.Dispose()
        $m.Pending = $null
        $m.Status.Text = 'Could not start the maintenance request. Try again.'
    }
}

function Stop-Maintenance {
    $m = $state.Maintenance
    if (!$m.Pending) { return }
    $m.Progress.Cancel = $true
    $m.Worker.Stop()
    $m.Worker.Dispose()
    $m.Pending = $null
}

function Update-Maintenance {
    $m = $state.Maintenance
    if (!$m.Pending) { return }
    if (!$m.Pending.IsCompleted) {
        if (!$m.Progress.Cancel) { $m.Status.Text = $m.Progress.Text }
        return
    }

    try {
        $output = $m.Worker.EndInvoke($m.Pending)
        if ($m.Progress.Cancel) { $m.Status.Text = 'Scan stopped. Previous results are unchanged.'; return }
        if ($output.Count -ne 1) { throw 'The maintenance worker did not return a complete report.' }
        if ($m.Operation -in 'Map', 'Duplicates') {
            ## Keep the previous folder until the new one has been read.
            if ($m.Request.Drill) { $m.Parents.Push($m.Folder) }
            elseif ($m.Request.Back) { $m.Parents.Pop() | Out-Null }
            elseif ($m.Request.Path -ne $m.Folder) { $m.Parents.Clear() }
            $m.Folder = $m.Request.Path
            $m.Location.Text = $m.Folder
            $m.Location.ToolTip = $m.Folder
            $m.Action.Visibility = 'Visible'
            $m.Previous.Visibility = if ($m.Parents.Count) { 'Visible' } else { 'Collapsed' }
        }
        Show-MaintenanceReport $output[0]
    }
    catch {
        if (!$SelfTest) { Write-PulseError -Category Operation -Exception $_.Exception -Directory $state.DataPath }
        $m.Status.Text = switch ($m.Operation) {
            { $_ -in 'Map', 'Duplicates' } { 'Could not inspect the folder. Check that it is a local, accessible folder and try again.' }
            'Preview' { 'Could not read the local Temp folder. Check access and try again.' }
            'Recycle' { 'The file could not be recycled. Refresh the preview and check the selection.' }
            'Verify' { 'The Windows file check could not finish. Check administrator access and try again.' }
            default { 'The maintenance request could not finish. Try again.' }
        }
        if ($m.Operation -in 'Restore', 'Create') { $m.Status.Text += ' Check administrator access and System Protection.' }
    }
    finally {
        $m.Status.ToolTip = $m.Status.Text
        $m.Worker.Dispose()
        $m.Pending = $null
        $m.Running.Visibility = $m.Cancel.Visibility = 'Collapsed'
        foreach ($key in 'Modes', 'Action', 'Go', 'Previous', 'SelectedAction', 'Extra', 'Results', 'Map') {
            $m[$key].IsEnabled = $true
        }
    }
}

## Draw a treemap by repeatedly splitting a rectangle into two groups.
## The split follows the byte totals, so large folders get more screen area.
function Add-MaintenanceTiles {
    param ([object[]] $Items, [double] $Left, [double] $Top, [double] $Width, [double] $Height, $Offset = 0)

    if (!$Items.Count -or $Width -lt 5 -or $Height -lt 5) { return }
    if ($Items.Count -gt 1) {
        $sum = ($Items | Measure-Object _Bytes -Sum).Sum
        $first = 0.0
        $split = 0
        do {
            $first += $Items[$split]._Bytes
            $split++
        } while ($split -lt ($Items.Count - 1) -and $first -lt $sum / 2)

        $head = $Items[0..($split - 1)]
        $tail = $Items[$split..($Items.Count - 1)]
        if ($Width -ge $Height) {
            $cut = $Width * $first / $sum
            Add-MaintenanceTiles $head $Left $Top $cut $Height $Offset
            Add-MaintenanceTiles $tail ($Left + $cut) $Top ($Width - $cut) $Height ($Offset + $split)
        }
        else {
            $cut = $Height * $first / $sum
            Add-MaintenanceTiles $head $Left $Top $Width $cut $Offset
            Add-MaintenanceTiles $tail $Left ($Top + $cut) $Width ($Height - $cut) ($Offset + $split)
        }
        return
    }

    $row = $Items[0]
    $canvas = $state.Maintenance.Map
    $colors = '#16594F', '#274D77', '#4B3D76', '#764453', '#705533', '#174F65'
    $tile = New-Button ''
    $tile.Width = $Width - 4
    $tile.Height = $Height - 4
    $tile.MinHeight = 0
    $tile.HorizontalContentAlignment = 'Stretch'
    $tile.Background = $colors[$Offset % $colors.Count]
    $tile.ToolTip = "$($row.Name)  /  $($row.Size)"
    if ($Width -ge 58 -and $Height -ge 33) {
        $content = [Windows.Controls.StackPanel]::new()
        $content.Children.Add((New-Label $row.Name 13 '#F8FAFF')) | Out-Null
        if ($Height -ge 56) {
            $size = New-Label $row.Size 17 '#FFFFFF'
            $size.FontWeight = 'SemiBold'
            $content.Children.Add($size) | Out-Null
        }
        $tile.Content = $content
    }
    $tile.Tag = $row
    $tile.Add_Click({
        $m = $state.Maintenance
        if ($this.Tag.Kind -eq 'Other') {
            $m.Status.Text = 'Remaining entries are listed in the table. Choose a folder row to inspect it.'
            return
        }
        $m.Results.SelectedItem = $this.Tag
        $m.Results.ScrollIntoView($this.Tag)
    })
    [Windows.Controls.Canvas]::SetTop($tile, $Top + 2)
    [Windows.Controls.Canvas]::SetLeft($tile, $Left + 2)
    $canvas.Children.Add($tile) | Out-Null
}

function Update-MaintenanceMap {
    $m = $state.Maintenance
    $m.Map.Children.Clear()
    if ($m.Mode -ne 'Map' -or !$m.Tiles.Count) { return }

    $m.Map.Height = [math]::Min(220.0, [math]::Max(90.0, $m.Root.ActualHeight * 0.28))
    Add-MaintenanceTiles $m.Tiles 0 0 $m.Map.ActualWidth $m.Map.Height
}

function Show-MaintenanceReport {
    param ($Report)

    $m = $state.Maintenance
    $m.Status.Text = $Report.Summary
    $m.Status.ToolTip = $Report.Summary
    $m.Map.Visibility = $m.Verification.Visibility = $m.Empty.Visibility = 'Collapsed'
    $m.Results.ItemsSource = $null
    $m.Results.Columns.Clear()
    $m.Results.Visibility = 'Visible'
    $m.Tiles = @()
    if ($m.Mode -eq 'Verify') {
        $m.Verification.Text = $Report.Text
        $m.Results.Visibility = 'Collapsed'
        $m.Verification.Visibility = 'Visible'
        $m.Verification.ScrollToEnd()
        return
    }
    if (!$Report.Rows.Count) {
        $m.EmptyTitle.Text = 'No matching entries'
        $m.EmptyHint.Text = $Report.Summary
        $m.Empty.Visibility = 'Visible'
        return
    }

    foreach ($name in $Report.Rows[0].PSObject.Properties.Name) {
        if ($name.StartsWith('_')) { continue }
        $weight = switch ($name) {
            'Path' { 3.4 }
            'Description' { 4 }
            'Name' { 2.5 }
            'Modified' { 2 }
            'Created' { 2 }
            'SHA256' { 1.3 }
            default { 1 }
        }
        $column = [Windows.Controls.DataGridTextColumn]::new()
        $column.Header = $name
        $column.Width = [Windows.Controls.DataGridLength]::new($weight, 'Star')
        $column.MinWidth = 78
        $column.Binding = [Windows.Data.Binding]::new($name)
        $column.SortMemberPath = if ($name -eq 'Size') { '_Bytes' } else { $name }
        $m.Results.Columns.Add($column)
    }
    $m.Results.ItemsSource = $Report.Rows

    ## Limit drawing cost while keeping every row in the table.
    if ($m.Mode -eq 'Map') {
        $positive = @($Report.Rows | Where-Object { $_._Bytes -gt 0 })
        $m.Tiles = @($positive | Select-Object -First 15)
        if ($positive.Count -gt 15) {
            $remaining = ($positive | Select-Object -Skip 15 | Measure-Object _Bytes -Sum).Sum
            $m.Tiles += [pscustomobject] @{
                Name = "Other items ($($positive.Count - 15))"
                Size = Format-MaintenanceSize $remaining
                Kind = 'Other'
                _Bytes = $remaining
            }
        }
        if ($m.Tiles.Count) { $m.Map.Visibility = 'Visible'; Update-MaintenanceMap }
    }
}

function Set-MaintenanceMode {
    param ([string] $Mode)

    $m = $state.Maintenance
    if ($m.Pending -or $m.Mode -eq $Mode) { return }
    $m.Mode = $Mode
    $m.Tiles = @()
    $m.Results.ItemsSource = $null
    $m.Results.Columns.Clear()
    $m.Map.Children.Clear()
    $m.Verification.Text = ''
    $m.Parents.Clear()
    foreach ($key in 'Action', 'Previous', 'Extra', 'SelectedAction', 'Map', 'Verification') {
        $m[$key].Visibility = 'Collapsed'
    }
    foreach ($button in $m.Modes.Children) {
        $button.Foreground = if ($button.Tag -eq $Mode) { '#6DE6CC' } else { '#AFC0D5' }
        $button.Background = if ($button.Tag -eq $Mode) { '#193C40' } else { 'Transparent' }
    }

    $m.Empty.Visibility = 'Visible'
    $m.Status.Text = 'Ready'
    $m.Selection.Text = ''
    $m.EmptyTitle.Text = $m.Names[$Mode]
    $m.Location.Text = if ($m.Folder) { $m.Folder } else { 'No folder selected' }
    $m.Go.Content = 'Choose folder'
    $m.Action.Content = 'Rescan'
    if ($Mode -in 'Map', 'Duplicates' -and $m.Folder) { $m.Action.Visibility = 'Visible' }

    switch ($Mode) {
        'Map' {
            $m.Help.Text = 'Explore the largest files and folders. Select a block or table row, then choose Inspect folder to zoom in.'
            $m.EmptyHint.Text = 'Choose a local folder to measure its contents. Links and cloud placeholders are skipped.'
        }
        'Duplicates' {
            $m.Help.Text = 'Group files by size, then compare SHA-256 hashes. Empty files, links and cloud placeholders are skipped.'
            $m.EmptyHint.Text = 'Choose a folder to find matching content. Duplicate files are left in place.'
        }
        'Preview' {
            $m.Help.Text = 'Review regular files created and last modified more than seven days ago in your local Temp folder. Subfolders are excluded.'
            $m.EmptyHint.Text = 'Start a preview. Select one file and review its path before deciding to recycle it.'
            $m.Go.Content = 'Preview files'
            $m.Location.Text = [IO.Path]::Combine([Environment]::GetFolderPath('LocalApplicationData'), 'Temp')
        }
        'Verify' {
            $m.Help.Text = 'Verify protected Windows system files with System File Checker. The verification can take several minutes and does not request repairs.'
            $m.EmptyHint.Text = 'Run Pulse as administrator to start verification. The report will appear here.'
            $m.Go.Content = 'Verify files'
            $m.Location.Text = 'sfc.exe /verifyonly'
        }
        'Restore' {
            $m.Help.Text = 'Review Windows restore points, request a new checkpoint or open the Windows recovery wizard. Personal files still need their own backup.'
            $m.EmptyHint.Text = 'List existing restore points. Windows may require administrator access and System Protection.'
            $m.Go.Content = 'List points'
            $m.Action.Content = 'Create point'
            $m.Extra.Content = 'Open System Restore'
            $m.Action.Visibility = $m.Extra.Visibility = 'Visible'
            $m.Location.Text = 'Windows System Protection'
        }
    }
    $m.Location.ToolTip = $m.Location.Text
    $m.Status.ToolTip = $null
}

function Invoke-MaintenanceChoice {
    param ([string] $Choice)

    $m = $state.Maintenance
    if ($m.Pending) { return }

    try {
        if ($Choice -eq 'Previous') {
            if ($m.Parents.Count) { Start-MaintenanceWork 'Map' $m.Parents.Peek() -Back }
            return
        }
        if ($Choice -eq 'Extra' -and $m.Mode -eq 'Restore') {
            if ($SelfTest) { return }
            $tool = [IO.Path]::Combine([Environment]::SystemDirectory, 'rstrui.exe')
            Start-Process -FilePath $tool -ErrorAction Stop
            return
        }
        if ($m.Mode -in 'Map', 'Duplicates') {
            if ($Choice -eq 'SelectedAction') {
                if ($m.Results.SelectedItem.Kind -eq 'Folder') {
                    Start-MaintenanceWork 'Map' $m.Results.SelectedItem.Path -Drill
                }
                return
            }
            if ($Choice -eq 'Action') { Start-MaintenanceWork $m.Mode $m.Folder; return }
            Add-Type -AssemblyName System.Windows.Forms
            $picker = [Windows.Forms.FolderBrowserDialog]::new()
            try {
                $picker.Description = 'Choose a local folder to inspect'
                $picker.ShowNewFolderButton = $false
                if ($m.Folder) { $picker.SelectedPath = $m.Folder }
                if ($picker.ShowDialog() -eq 'OK') { Start-MaintenanceWork $m.Mode $picker.SelectedPath }
            }
            finally { $picker.Dispose() }
            return
        }
        if ($m.Mode -in 'Preview', 'Restore' -and $Choice -eq 'Go') {
            Start-MaintenanceWork $m.Mode
            return
        }

        ## All three remaining operations require an explicit yes each time.
        if ($SelfTest) { return }
        if ($m.Mode -in 'Verify', 'Restore' -and !$isAdmin) {
            $m.Status.Text = 'Open Pulse as administrator to use this action.'
            return
        }
        $row = $m.Results.SelectedItem
        switch ($m.Mode) {
            'Preview' {
                if ($Choice -ne 'SelectedAction' -or !$row) { return }
                $operation = 'Recycle'
                $prompt = @(
                    'Ask Windows to move this file to the Recycle Bin?'
                    ''
                    $row.Path
                    "$($row.Size)    Modified $($row.Modified)"
                    ''
                    'Cancel if Windows offers permanent deletion.'
                ) -join [Environment]::NewLine
            }
            'Verify' {
                $operation = 'Verify'
                $prompt = 'Run sfc.exe /verifyonly now? This checks protected system files and can take several minutes.'
            }
            'Restore' {
                $operation = 'Create'
                $prompt = 'Request a new Windows restore point? This uses protected storage on this PC.'
            }
            default { return }
        }
        $answer = [Windows.MessageBox]::Show($window, $prompt, 'Confirm maintenance', 'YesNo', 'Warning', 'No')
        if ($answer -eq 'Yes') { Start-MaintenanceWork $operation -Selection $row -Confirmed }
    }
    catch {
        if (!$SelfTest) { Write-PulseError -Category Operation -Exception $_.Exception -Directory $state.DataPath }
        $m.Status.Text = 'The maintenance request could not be started. Check the selection and try again.'
    }
}

function Show-Maintenance {
    ## Preserve the current scan and selection when returning to the page.
    if (!$state.Maintenance.Mode) { Set-MaintenanceMode 'Map' }
    else { Update-MaintenanceMap }
}

function Initialize-Maintenance {
    $root = Import-Layout 'Maintenance'
    $m = @{
        Root = $root
        Parents = [Collections.Generic.Stack[string]]::new()
        Names = [ordered] @{
            Map = 'Disk map'
            Duplicates = 'Duplicate files'
            Preview = 'Temp cleanup'
            Verify = 'File integrity'
            Restore = 'Restore points'
        }
    }
    $state.Maintenance = $m
    $ui.Maintenance.Children.Add($root) | Out-Null
    $names = 'Modes','Help','Go','Action','Extra','Previous','Cancel','Location','Status','Running',
             'Map','Results','Empty','EmptyTitle','EmptyHint','Verification','Selection','SelectedAction'
    foreach ($key in $names) { $m[$key] = $root.FindName($key) }
    foreach ($key in $m.Names.Keys) {
        $button = New-Button $m.Names[$key]
        $button.Tag = $key
        $button.Padding = '12,8'
        $button.Margin = '0,0,4,2'
        $button.Add_Click({ Set-MaintenanceMode $this.Tag })
        $m.Modes.Children.Add($button) | Out-Null
    }
    foreach ($key in 'Action', 'Go', 'SelectedAction', 'Previous', 'Extra') {
        $m[$key].Add_Click({ Invoke-MaintenanceChoice $this.Name })
    }
    $m.Cancel.Add_Click({
        $m = $state.Maintenance
        $m.Progress.Cancel = $true
        $m.Cancel.IsEnabled = $false
        $m.Status.Text = 'Stopping after the current file...'
    })
    $m.Results.Add_SelectionChanged({
        $m = $state.Maintenance
        $row = $m.Results.SelectedItem
        $m.SelectedAction.Visibility = 'Collapsed'
        $m.Selection.Text = ''
        if (!$row) { return }
        $m.Selection.Text = if ($row.Path) { $row.Path } else { $row.Description }
        $m.Selection.ToolTip = $m.Selection.Text
        if ($m.Mode -eq 'Map' -and $row.Kind -eq 'Folder') {
            $m.SelectedAction.Content = 'Inspect folder'
            $m.SelectedAction.Visibility = 'Visible'
        }
        if ($m.Mode -eq 'Preview') {
            $m.SelectedAction.Content = 'Recycle selected file'
            $m.SelectedAction.Visibility = 'Visible'
        }
    })
    $root.Add_SizeChanged({ Update-MaintenanceMap })
    $m.Map.Add_SizeChanged({ Update-MaintenanceMap })
    Show-Maintenance
}
