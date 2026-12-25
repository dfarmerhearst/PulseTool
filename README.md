# PulseTool
Pulse is a Windows dashboard for viewing system performance, local device information, and connectivity. Double-click **Start Pulse.cmd** to open it.

## Workstation support

- **Support snapshot** at the top of the window previews a report before saving it locally. Choose which sections to include; computer name, network details and recent error counts are optional. Review the file before sharing it.
- **Health center** summarizes readings, Windows-reported connectivity, servicing restart markers, and the services selected in Settings. Enter up to ten exact local service names separated by semicolons in the service-watch field. An unavailable result means Pulse could not determine the status.
- **Connectivity** lets you save up to ten host names or IP addresses for later checks. Enter a destination, select **Save entered host**, and select it from the list when needed. Ping, DNS and trace checks start only when requested. Saved destinations are stored locally under `%LOCALAPPDATA%\PulseConsole`.
- In **Settings → Disk space alerts**, choose a fixed local drive to watch or leave it blank for the system drive. Choose percent or GB and enter the amount of free space that triggers the alert. The free-space change uses readings retained in memory while Pulse is running, up to 15 minutes; it is not a forecast.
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

Pulse records selected startup, interface and background worker failures in `%LOCALAPPDATA%\PulseConsole\errors.log`. Each entry contains a UTC time, a general category and an exception type; it does not include exception messages, hostnames, paths or collected readings. Repeated entries are limited to one per category and exception type per minute. Once the log reaches 128 KiB, Pulse starts a new log. You can delete it when Pulse is closed. Self-test mode does not write this log, and an unavailable log file does not stop the app.

The log inherits Windows permissions from its parent folder. Review those permissions if the computer or account is shared. Pulse uses Windows and .NET components installed on the computer; protect the app folder from changes by untrusted users, especially before running it as administrator. `RemoteSigned` is an execution policy and does not sign or verify locally created scripts.
