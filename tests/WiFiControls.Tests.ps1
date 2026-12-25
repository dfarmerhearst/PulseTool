## Exercise the Wi-Fi settings link without opening Windows Settings or
## connecting to a network. Requires Windows PowerShell in STA mode.
& {
    $ErrorActionPreference = 'Stop'
    Add-Type -AssemblyName WindowsBase, PresentationCore, PresentationFramework
    . (Join-Path $PSScriptRoot '..\lib\Tables.ps1')
    $ui = @{
        Table = [Windows.Controls.DataGrid]::new()
        Related = [Windows.Controls.StackPanel]::new()
        RowActions = [Windows.Controls.StackPanel]::new()
        SelectionDetails = [Windows.Controls.TextBox]::new()
        SelectionTitle = [Windows.Controls.TextBlock]::new()
    }
    $state = @{ View = 'WiFi'; Columns = @('Adapter', 'Status') }
    $row = [pscustomobject] @{ Adapter = 'Example adapter'; Status = 'Connected' }
    [void] $ui.Table.Items.Add($row)
    $ui.Table.SelectedItem = $row
    function New-Button {
        param ($Content, $Style)
        $button = [Windows.Controls.Button]::new()
        $button.Content = $Content
        return $button
    }
    $script:openedTool = ''
    function Open-SystemTool { param ($Name) $script:openedTool = $Name }
    Show-Selection
    $links = @($ui.RowActions.Children | Where-Object { $_.Content -eq 'Change Wi-Fi in Windows' })
    if ($links.Count -ne 1 -or $links[0].ToolTip -notmatch 'password') { throw 'Wi-Fi settings link is missing or unclear.' }
    $links[0].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    if ($script:openedTool -ne 'Wi-Fi settings') { throw 'Wi-Fi settings link targeted the wrong tool.' }
    $state.View = 'Storage'
    Show-Selection
    if (@($ui.RowActions.Children | Where-Object { $_.Content -eq 'Change Wi-Fi in Windows' }).Count) {
        throw 'Wi-Fi settings link appeared on an unrelated page.'
    }
    'Wi-Fi connection settings link passed without opening Windows Settings.'
}
