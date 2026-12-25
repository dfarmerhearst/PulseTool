## Local snapshots with invented Windows responses; no update scan or probe.
& {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot '..\lib\Inventory.ps1')
    function Get-DesktopScreens {
        [pscustomobject] @{ Primary = $true; BitsPerPixel = 32; Bounds = @{ Width = 1920; Height = 1080; X = 0; Y = 0 } }
    }
    function Get-PnpDevice {
        param ($Class, [switch] $PresentOnly)
        if ($Class -ne 'AudioEndpoint' -or !$PresentOnly) { throw 'Unexpected query.' }
        [pscustomobject] @{ FriendlyName = 'Example speakers'; Status = 'OK' }
    }
    $devices = @(Get-DisplayAudioRows)
    if ($devices.Count -ne 2 -or $devices[0].Status -ne 'Active' -or $devices[0].Details -notmatch '1920 x 1080' -or
        $devices[1].Component -ne 'Example speakers') { throw 'Display or audio snapshot failed.' }

    function Get-DesktopScreens { throw 'private computer name' }
    function Get-PnpDevice { throw 'private computer name' }
    $devices = @(Get-DisplayAudioRows)
    if (@($devices | Where-Object Status -eq 'Unavailable').Count -ne 2 -or ($devices | Out-String) -match 'private computer name') {
        throw 'Unavailable devices were not reported safely.'
    }

    function New-Object {
        param ($ComObject)
        if ($ComObject -ne 'Microsoft.Update.Session') { throw 'Unexpected object.' }
        $searcher = [pscustomobject] @{ Online = $true; CanAutomaticallyUpgradeService = $true }
        $searcher | Add-Member ScriptMethod Search {
            param ($Criteria)
            if ($this.Online -or $this.CanAutomaticallyUpgradeService -or $Criteria -ne 'IsInstalled=0 and IsHidden=0') {
                throw 'The pending update search was not restricted to local metadata.'
            }
            $collection = [pscustomobject] @{ Count = @($script:pendingTitles).Count; Entries = @($script:pendingTitles) }
            $collection | Add-Member ScriptMethod Item { param ($Index) [pscustomobject] @{ Title = $this.Entries[$Index] } }
            [pscustomobject] @{ ResultCode = $script:pendingCode; Updates = $collection }
        }
        $searcher | Add-Member ScriptMethod GetTotalHistoryCount { 140 }
        $searcher | Add-Member ScriptMethod QueryHistory {
            param ($Start, $Count)
            if ($Start -ne 0 -or $Count -ne 100) { throw 'History was not bounded.' }
            @([pscustomobject] @{ Title = 'Example update'; ResultCode = 4; Operation = 1; Date = [datetime] '2026-01-01' })
        }
        $session = [pscustomobject] @{ Searcher = $searcher }
        $session | Add-Member ScriptMethod CreateUpdateSearcher { $this.Searcher }
        $session
    }
    $script:pendingCode = 2
    $script:pendingTitles = @('Example pending update', 'Example optional update')
    $cached = Get-CachedPendingUpdates
    if ($cached.Count -ne 2 -or $cached.Titles[0] -ne 'Example pending update') { throw 'Cached pending update collection failed.' }
    $history = @(Get-LocalUpdateHistory)
    if ($history.Count -ne 1 -or $history[0].Description -notmatch 'Install / Failed' -or
        $history[0].Source -ne 'Windows Update history') { throw 'Update history result mapping failed.' }
    function Get-CimInstance { [pscustomobject] @{ HotFixID = 'KB123'; Description = 'Security update'; InstalledOn = [datetime] '2026-01-01' } }
    $updates = @(Get-InventoryUpdates)
    if ($updates.Count -ne 5 -or $updates[0]._PendingStatus -ne 'Pending' -or $updates[0]._PendingCount -ne 2 -or $updates[0]._PendingPartial -ne $false -or
        @($updates | Where-Object Source -eq 'Installed hotfixes').Count -ne 1 -or
        @($updates | Where-Object Source -eq 'Windows Update history').Count -ne 1) {
        throw 'Hotfix and history sources were not both reported.'
    }
    $sorted = @(Get-InventoryRows -View 'Updates')
    if ($sorted[0]._PendingStatus -ne 'Pending' -or $sorted[1]._PendingStatus -ne 'PendingItem' -or
        $sorted[2]._PendingStatus -ne 'PendingItem') { throw 'Pending updates were not placed before history.' }
    $script:pendingTitles = @()
    $updates = @(Get-InventoryUpdates)
    if ($updates[0]._PendingStatus -ne 'None' -or $updates[0]._PendingCount -ne 0 -or $updates[0].Description -notmatch 'stale') {
        throw 'An empty cache was not described accurately.'
    }
    $script:pendingCode = 3
    $updates = @(Get-InventoryUpdates)
    if ($updates[0]._PendingStatus -ne 'Unavailable' -or $null -ne $updates[0]._PendingCount -or $null -ne $updates[0]._PendingPartial) { throw 'A partial empty result was treated as a complete result.' }
    $script:pendingTitles = @('A partial result')
    $updates = @(Get-InventoryUpdates)
    if ($updates[0]._PendingStatus -ne 'Pending' -or !$updates[0]._PendingPartial -or $updates[0].Description -notmatch 'partial') { throw 'Partial pending results were not labeled.' }
    $script:pendingCode = 4
    $updates = @(Get-InventoryUpdates)
    if ($updates[0]._PendingStatus -ne 'Unavailable' -or $updates[0].Description -notmatch 'unavailable') { throw 'A failed cache search was not labeled unavailable.' }
    function Get-LocalUpdateHistory { throw 'private update failure' }
    $updates = @(Get-InventoryUpdates)
    if ($updates[-1].Description -ne 'Local history unavailable' -or ($updates | Out-String) -match 'private update failure') {
        throw 'Unavailable update history was not reported safely.'
    }
    function Get-CimInstance { throw 'Provider unavailable' }
    function Get-ChildItem {
        $package = [pscustomobject] @{ PSChildName = 'Package_for_KB456~example' }
        $package | Add-Member ScriptMethod GetValue { param ($Name) if ($Name -eq 'CurrentState') { 112 } }
        $package
    }
    $updates = @(Get-InventoryUpdates)
    if (@($updates | Where-Object { $_.Update -eq 'KB456' -and $_.Source -eq 'Local servicing' }).Count -ne 1) {
        throw 'Installed servicing package fallback failed.'
    }
    'Display, audio and bounded local update history snapshots passed.'
}
