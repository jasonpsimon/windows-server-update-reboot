# windows-server-update-reboot

PowerShell maintenance script for Windows game server hosts: gracefully stops configured game servers, installs pending Windows Updates via `PSWindowsUpdate`, logs output to `C:\UpdateLogs`, and performs a controlled reboot.

## Prerequisites

1. **Administrator privileges** (required to stop services/processes, install Windows Updates, and reboot).
2. **`PSWindowsUpdate` PowerShell module** (install once from an elevated PowerShell prompt):
   ```powershell
   Install-Module -Name PSWindowsUpdate -Force
   ```

## Usage

Run with default settings (from an elevated PowerShell prompt):

```powershell
.\update-restart.ps1
```

Customize server processes, wait timeouts, log folder, or an optional RCON pre-stop script:

```powershell
.\update-restart.ps1 `
    -ServerProcesses @('ShooterGameServer', 'ArkAscendedServer', '7DaysToDieServer', 'PalServer-Win64-Shipping-Cmd') `
    -GracefulWaitSeconds 45 `
    -LogDir 'C:\UpdateLogs' `
    -PreRebootDelaySeconds 60 `
    -PreStopScript 'C:\Scripts\rcon-save-and-exit.ps1'
```

## Graceful Shutdown & World Save Safety

The script attempts a graceful close (`CloseMainWindow()` / `Stop-Process`) and waits up to `-GracefulWaitSeconds` (default: `30`) before falling back to `$proc.Kill()`.

> **Important for headless game servers:** Console-only game servers (such as ARK, ARK: Survival Ascended, 7 Days to Die, and Palworld) may not flush world saves on window close alone. For maximum world-save safety, pass a `-PreStopScript` that sends your servers' RCON save/shutdown commands (e.g., `SaveWorld` / `DoExit` / `shutdown`) before process termination.

## Scheduling with Windows Task Scheduler

Create a Scheduled Task running as `SYSTEM` (or an Administrator account) with **"Run with highest privileges"** enabled:

- **Program/script:** `powershell.exe`
- **Arguments:** `-NoProfile -ExecutionPolicy Bypass -File "C:\path\to\update-restart.ps1"`

Update logs are automatically created under `C:\UpdateLogs\<COMPUTERNAME> - <YYYY-MM-DD> - MSUpdates.log`.

## License

Apache License 2.0 — see [LICENSE](LICENSE).
