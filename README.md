# PulseTool
Pulse is a Windows dashboard for viewing system performance, local device information, and connectivity. Double-click **Start Pulse.cmd** to open it.

## AI assistant

Select **AI assistant** at the top of Pulse. To use the included local model, choose **Start selected model**. Once it has started, enter a question and choose **Ask model**. Pulse finds and selects the model automatically; **Find portable models** and **Refresh models** are available if you need to try again. You can preview current Pulse readings and choose whether to include them. The portable model runs on this computer and can use substantial CPU and memory, so start it when that will not interrupt work. Stop it in the assistant when finished; Pulse also stops its own model when Pulse closes.

The model provides suggestions and does not run its answers as commands. Its answers can be wrong; review them before acting. The assistant has shortcuts to Pulse pages where you can choose available actions yourself. This local copy includes three portable models: Qwen2.5 1.5B, SmolLM2 1.7B, and Phi-3 Mini. The portable runtime loads one model at a time. To switch, select **Stop portable model**, choose another file in the portable model dropdown, and select **Start selected model**. Other compatible GGUF models can be placed in `ai/models`.

To move this version to another compatible Windows x64 computer, copy the complete Pulse folder, including `ai/runtime` and `ai/models`. Those large files are excluded from Git and an ordinary GitHub clone does not contain them. See [ai/README.md](ai/README.md) for package sources and licenses.

## Workstation support

- **Support snapshot** at the top of the window previews a report before saving it locally. Choose which sections to include and optionally add notes for IT; computer name, network details and recent error counts are optional. Review the file before sharing it. Use **Compare snapshots** there to save a local baseline and compare it with a later reading on the same computer. The baseline includes the computer name and configured service names.
- In **Support snapshot**, save an optional local workstation label such as Newsroom or Editing. The label is included in the report only if you select **Workstation label**.
- On **Applications**, choose **Expected apps** to save a local list of exact application names and compare it with the current Windows inventory. A name not found is not proof the application is absent: Windows may report a different name or an incomplete list.
- **Health center** summarizes readings, Windows-reported connectivity, servicing restart markers, and the services selected in Settings. Enter up to ten exact local service names separated by semicolons in the service-watch field. An unavailable result means Pulse could not determine the status.
- **Connectivity** lets you save up to ten host names or IP addresses for later checks. Enter a destination, select **Save entered host**, and select it from the list when needed. Ping, DNS and trace checks start only when requested. Saved destinations are stored locally under `%LOCALAPPDATA%\PulseConsole`.
- On **Wi-Fi**, use **Wi-Fi settings** to open Windows' wireless controls and choose a network. Windows handles password prompts and connection policies. On **Network adapters**, select an adapter and use its Windows network controls to change IP assignment, gateway or DNS. Record current settings and coordinate with IT before making changes; Windows may require permission and a change can interrupt connectivity.
- The **Connection timeline** button shows up to 200 Windows-reported status changes and user-started checks for the current Pulse session. It records monitoring gaps and remains in memory only; it can contain the destinations checked. Windows status and ping results alone do not establish an outage's cause.
- Select an alert for suggested next steps. The **Printers** page shows cached Windows queue information, configured connection type and printer-specific guidance; it doesn't actively test the printer.
- In **Settings → Disk space alerts**, choose a fixed local drive to watch or leave it blank for the system drive. Choose percent or GB and enter the amount of free space that triggers the alert. The free-space change uses readings retained in memory while Pulse is running, up to 15 minutes; it is not a forecast.
- With **Save numeric history and alert log locally** enabled in Settings, Pulse also records the watched drive's free space once a minute while running. Open **History** to see up to 30 days for the currently selected drive. Disabling local history stops future writes; existing history files remain in `%LOCALAPPDATA%\PulseConsole\DriveHistory`.
- **Updates** shows applicable, uninstalled updates from Windows' local update cache first, then installed hotfixes and up to 100 history entries. Opening or refreshing that page checks cached data only; it may be stale, incomplete or include optional updates. Open Windows Update for current status. Pulse does not install updates or start an online scan. **Hardware** includes Windows-reported desktop displays and present audio endpoints, which may be unavailable on some systems.
- On **Troubleshoot apps**, the recording controls can capture general system performance without selecting an application. Choose a duration or stop manually. Timed recordings stop at the selected deadline, even if monitoring is paused; paused intervals have no new samples. Recordings stay on the computer until removed.

## Code organization

Pulse uses a lightweight separation between data collection and presentation. `Pulse.ps1` starts the app and connects UI events. The XAML files in `ui` describe layouts; modules such as `lib/Telemetry.ps1` and `lib/Inventory.ps1` collect data. `lib/Workers.ps1` runs slower work in background PowerShell runspaces and returns results to the UI thread. `lib/Charts.ps1` and `lib/Tables.ps1` present those results. Shared state coordinates these parts, so this is a gradual separation rather than a full model-view pattern.

Functions use PowerShell's `Verb-Noun` convention where practical. Use descriptive parameter names and keep Windows queries outside rendering code when adding features.

## Running checks

From the project folder, run the read-only walkthrough in Windows PowerShell:

```powershell
powershell.exe -NoProfile -STA -ExecutionPolicy RemoteSigned -File .\Pulse.ps1 -SelfTest
```

The focused checks in `tests` use simulated inputs for their operations. For example, run the chart checks with:

```powershell
powershell.exe -NoProfile -STA -ExecutionPolicy RemoteSigned -File .\tests\Charts.Tests.ps1
```

## Local error log

Pulse records selected startup, interface and background worker failures in `%LOCALAPPDATA%\PulseConsole\errors.log`. Each entry contains a UTC time, a general category and an approved framework exception type; other types are recorded as `OtherException`. It does not include exception messages, hostnames, paths or collected readings. Repeated entries are limited to one per category and exception type per minute. Once the log reaches 128 KiB, Pulse starts a new log. You can delete it when Pulse is closed. Self-test mode does not write this log, and an unavailable log file does not stop the app.

The log inherits Windows permissions from its parent folder. Review those permissions if the computer or account is shared. Pulse uses Windows and .NET components installed on the computer, plus the separately bundled local AI runtime and model described above. It does not automatically download packages. Keep Windows and its components updated through your organization's normal process.

The launcher sets `RemoteSigned` for its PowerShell process. This can take precedence over stricter CurrentUser or LocalMachine settings; Group Policy takes precedence over it. `RemoteSigned` does not require locally created scripts to be signed, and execution policy is not a security boundary. For managed deployment, have IT assess code signing, application controls, and a location protected against unauthorized changes, particularly before running Pulse as administrator. See [Microsoft's execution policy documentation](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies?view=powershell-5.1).

Support reports, baselines, connection destinations, application lists and recordings may contain workstation or network information. Review them before sharing and store them according to your organization's practices. Pulse uses Windows' own Wi-Fi dialog for passwords and does not collect them.
