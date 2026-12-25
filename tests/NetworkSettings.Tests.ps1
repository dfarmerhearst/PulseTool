## Exercise the adapter settings link without opening Windows or changing it.
& {
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
    . (Join-Path $PSScriptRoot '..\lib\Inventory.ps1')
    . (Join-Path $PSScriptRoot '..\lib\NetworkSettings.ps1')

    if ((Get-NetworkAdapterTypeLabel 'Ethernet') -ne 'Ethernet' -or
        (Get-NetworkAdapterTypeLabel 'GigabitEthernet') -ne 'Ethernet' -or
        (Get-NetworkAdapterTypeLabel 'Wireless80211') -ne 'Wi-Fi' -or
        (Get-NetworkAdapterTypeLabel 'Tunnel') -ne 'Tunnel') { throw 'Adapter type labels failed.' }

    $ui = @{
        RowActions = [Windows.Controls.StackPanel]::new()
        SelectionDetails = [Windows.Controls.TextBox]::new()
    }
    $script:openedTool = $null
    $script:notice = $null
    function New-Button { param ($Content, $Style) $button = [Windows.Controls.Button]::new(); $button.Content = $Content; return $button }
    function Show-Notice { param ($Message) $script:notice = $Message }
    function Open-SystemTool { param ($Name) $script:openedTool = $Name }
    $SelfTest = $false
    $name = "Example adapter & 'quoted'"
    Add-NetworkAdapterSettingsLink ([pscustomobject] @{ Adapter = $name })
    if ($ui.RowActions.Children.Count -ne 1 -or $ui.SelectionDetails.Text -notmatch 'select this adapter by name') {
        throw 'Adapter settings control or instructions are missing.'
    }
    $button = $ui.RowActions.Children[0]
    $button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    if ($script:openedTool -ne 'Network adapters' -or !$script:notice.Contains($name) -or $script:notice -notmatch 'right-click') {
        throw 'The control must open the fixed Windows tool and show the adapter name.'
    }
    $ui.RowActions.Children.Clear()
    Add-NetworkAdapterSettingsLink ([pscustomobject] @{ Adapter = '' })
    if ($ui.RowActions.Children.Count) { throw 'An empty adapter should not offer settings.' }
    'Adapter labels and the Windows network settings link passed.'
}
