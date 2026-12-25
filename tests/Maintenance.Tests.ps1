## Exercise maintenance against a tiny, private set of disposable files.
## The tests never invoke Windows cleanup, SFC or the restore provider.
& {
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
    $appRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
    . "$appRoot\lib\Dashboard.ps1"
    . "$appRoot\lib\Maintenance.ps1"

    $SelfTest = $true
    $state = @{}
    $ui = @{ Maintenance = [Windows.Controls.Grid]::new() }
    $window = Import-Layout 'Shell'
    $window.Content = $ui.Maintenance
    Initialize-Maintenance
    $m = $state.Maintenance

    function Wait-MaintenanceTest {
        $time = [Diagnostics.Stopwatch]::StartNew()
        while ($m.Pending) {
            if ($time.Elapsed.TotalSeconds -gt 20) { throw 'Maintenance test timed out.' }
            Update-Maintenance
            Start-Sleep -Milliseconds 30
        }
        $window.Content.Measure([Windows.Size]::new(910, 680))
        $window.Content.Arrange([Windows.Rect]::new(0, 0, 910, 680))
        $window.Content.UpdateLayout()
        $window.Dispatcher.Invoke([Action] {}, [Windows.Threading.DispatcherPriority]::ContextIdle)
    }

    function Assert-Refusal {
        param ([scriptblock] $Code)
        try { & $Code | Out-Null }
        catch { return }
        throw 'Unexpected approval of an invalid request.'
    }

    $testName = 'pulse-maintenance-' + [guid]::NewGuid().ToString('N')
    $testFolder = [IO.Directory]::CreateDirectory([IO.Path]::Combine([IO.Path]::GetTempPath(), $testName))
    $child = $testFolder.CreateSubdirectory('nested')
    $first = [IO.Path]::Combine($testFolder.FullName, 'example.tmp')
    $second = [IO.Path]::Combine($child.FullName, 'second.tmp')
    $other = [IO.Path]::Combine($testFolder.FullName, 'other.tmp')
    $empty = [IO.Path]::Combine($testFolder.FullName, 'empty.tmp')

    try {
        [IO.File]::WriteAllText($first, 'matched')
        [IO.File]::WriteAllText($second, 'matched')
        [IO.File]::WriteAllText($other, 'ignored')
        [IO.File]::WriteAllText($empty, '')

        Start-MaintenanceWork 'Map' $testFolder.FullName
        Wait-MaintenanceTest
        if ($m.Results.Items.Count -ne 4) { throw "Disk map failed. $($m.Status.Text)" }
        if ($m.Map.Children.Count -ne 3) { throw 'Incorrect number of tiles.' }
        $click = [Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent)
        $tile = $m.Map.Children | Where-Object { $_.Tag.Kind -eq 'Folder' } | Select-Object -First 1
        $tile.RaiseEvent($click)
        if ($m.Results.SelectedItem.Files -ne 1) { throw 'Folder tile did not select the nested files.' }
        $m.SelectedAction.RaiseEvent($click)
        Wait-MaintenanceTest
        if ($m.Folder -ne $child.FullName -or $m.Results.Items.Count -ne 1) { throw 'Folder inspection failed.' }
        $m.Previous.RaiseEvent($click)
        Wait-MaintenanceTest
        if ($m.Folder -ne $testFolder.FullName) { throw 'Back did not restore the previous folder.' }

        $m.Modes.Children[1].RaiseEvent($click)
        $m.Action.RaiseEvent($click)
        Wait-MaintenanceTest
        if ($m.Results.Items.Count -ne 2) { throw "Duplicate scan failed. $($m.Status.Text)" }
        if ($m.Results.Items[0].SHA256 -ne $m.Results.Items[1].SHA256) { throw 'Mismatched hashes in the same group.' }

        ## The helper below points the preview test at this fixture only.
        function Get-LocalTempFolder { return $testFolder }
        if ((Get-TempPreview).Rows.Count -ne 0) { throw 'Fresh file appeared in the preview.' }
        $old = [datetime]::UtcNow.AddDays(-9)
        [IO.File]::SetCreationTimeUtc($first, $old)
        [IO.File]::SetLastWriteTimeUtc($first, $old)
        [IO.File]::SetCreationTimeUtc($second, $old)
        [IO.File]::SetLastWriteTimeUtc($second, $old)
        Set-MaintenanceMode 'Preview'
        $report = Get-TempPreview
        Show-MaintenanceReport $report
        if ($report.Rows.Count -ne 1) { throw 'Preview failed to enforce direct file and age checks.' }
        $row = $report.Rows[0]
        if ((Resolve-TempCandidate $row).FullName -ne $first) { throw 'The preview failed revalidation.' }
        Assert-Refusal { Resolve-TempCandidate ([pscustomobject] @{ Name = '..\file'; Path = $first }) }
        [IO.File]::AppendAllText($first, 'changed')
        Assert-Refusal { Resolve-TempCandidate $row }
        Assert-Refusal { Get-MaintenanceDirectory '\\example\unavailable' }
        Assert-Refusal { Start-MaintenanceWork 'Recycle' -Selection $row -Confirmed }
        Assert-Refusal { Start-MaintenanceWork 'Create' -Confirmed }
        Assert-Refusal { Start-MaintenanceWork 'Verify' -Confirmed }
        Assert-Refusal { Start-MaintenanceWork 'Unknown' }

        ## Provider errors can contain private paths. A failed worker must
        ## report the problem without copying those details to the UI.
        $privateFolder = Join-Path $testFolder.FullName 'private-missing-folder'
        Start-MaintenanceWork 'Map' $privateFolder
        Wait-MaintenanceTest
        if ($m.Status.Text -notmatch 'Could not inspect the folder' -or $m.Status.Text.Contains($privateFolder)) {
            throw 'Failed scan did not show a safe and useful message.'
        }

        Set-MaintenanceMode 'Verify'
        Show-MaintenanceReport ([pscustomobject] @{ Summary = 'Fixture'; Text = 'Verification output' })
        Set-MaintenanceMode 'Restore'
        Show-MaintenanceReport ([pscustomobject] @{
            Summary = 'Fixture'
            Rows = @([pscustomobject] @{ Number = 3; Created = '2025-01-01'; Description = 'Example' })
        })
        if ($m.Results.Items.Count -ne 1) { throw 'Restore point example did not load.' }
        Write-Output 'Maintenance fixture passed. No real cleanup, verification or restore action ran.'
    }
    finally {
        Stop-Maintenance
        ## Only remove files created above. Neither directory call is recursive.
        foreach ($path in $first, $second, $other, $empty) {
            if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
        }
        $child.Delete()
        $testFolder.Delete()
    }
}
