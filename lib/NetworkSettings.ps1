## Open Windows' own adapter-management window for a selected inventory row.
## Pulse never passes the adapter name to a command or edits network settings.
function Add-NetworkAdapterSettingsLink {
    param ($Row)

    $name = [string] $Row.Adapter
    if ([string]::IsNullOrWhiteSpace($name)) { return }
    $ui.SelectionDetails.Text += [Environment]::NewLine + [Environment]::NewLine +
        'To change IP or DNS, open Windows adapter settings and select this adapter by name.'
    $button = New-Button 'Change IP / DNS in Windows' 'Link'
    $button.Tag = $name
    $button.Margin = '8,0,0,0'
    $button.ToolTip = 'Open Windows Network Connections. The adapter is not automatically selected.'
    $button.Add_Click({
        $adapterName = [string] $this.Tag
        Show-Notice "In Windows Network Connections, right-click '$adapterName' and choose Properties. Select Internet Protocol Version 4 (TCP/IPv4) or Version 6, then choose Properties to edit IP or DNS."
        if (!$SelfTest) { Open-SystemTool 'Network adapters' }
    })
    [void] $ui.RowActions.Children.Add($button)
}
