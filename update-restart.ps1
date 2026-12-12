#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Stops configured Windows game servers, installs Windows Updates, logs output, and reboots.
.DESCRIPTION
    Validates PSWindowsUpdate availability before touching running game servers, runs an optional
    -PreStopScript (e.g., RCON SaveWorld/DoExit for headless servers), sends CloseMainWindow() to
    servers with a visible window, waits up to -GracefulWaitSeconds, and falls back to $proc.Kill()
    for remaining processes. Installs Windows Updates with -IgnoreReboot inside try/catch so update
    errors are logged without leaving servers stranded offline, then performs a controlled reboot.
.NOTES
    When run as SYSTEM (Session 0) in Task Scheduler, game server windows in interactive sessions
    have MainWindowHandle == 0. For reliable world saves on headless or Session 0 servers, pass a
    -PreStopScript that sends RCON save/shutdown commands before process termination.
#>
[CmdletBinding()]
param(
    [string[]]$ServerProcesses = @(
        'ShooterGameServer',              # ARK: Survival Evolved
        'ArkAscendedServer',              # ARK: Survival Ascended
        'CrossArkChat',                   # CrossArkChat bridge
        '7DaysToDieServer',               # 7 Days to Die
        'PalServer-Win64-Shipping-Cmd'    # Palworld
    ),
    [int]$GracefulWaitSeconds = 30,
    [int]$BetweenServersDelaySeconds = 5,
    [string]$LogDir = 'C:\UpdateLogs',
    [int]$PreRebootDelaySeconds = 60,
    [string]$PreStopScript = ''
)

$ErrorActionPreference = 'Stop'

# Ensure log directory exists before writing output
if (-not (Test-Path -Path $LogDir)) {
    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
}

$LogFile = Join-Path $LogDir ("{0} - {1} - MSUpdates.log" -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd'))

function Write-Log {
    param([string]$Message)
    $entry = "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Write-Output $entry
    $entry | Out-File -FilePath $LogFile -Append -Encoding utf8
}

# Verify PSWindowsUpdate is installed BEFORE stopping any live game servers
Write-Log "Loading PSWindowsUpdate module..."
Import-Module PSWindowsUpdate -Force

# Optional pre-stop hook (e.g., RCON SaveWorld / DoExit for headless game servers)
if (-not [string]::IsNullOrWhiteSpace($PreStopScript)) {
    if (Test-Path -Path $PreStopScript) {
        Write-Log "Running pre-stop script: $PreStopScript"
        try {
            & $PreStopScript
        } catch {
            Write-Log "WARNING: Pre-stop script failed: $($_.Exception.Message)"
        }
    } else {
        Write-Log "WARNING: -PreStopScript path not found (skipping): $PreStopScript"
    }
}

# Request graceful close where a window handle is accessible, wait, then terminate remaining instances
foreach ($procName in $ServerProcesses) {
    $processes = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
    if ($processes.Count -eq 0) {
        Write-Log "Process not running: $procName"
        continue
    }

    Write-Log "Stopping $($processes.Count) instance(s) of $procName (wait up to ${GracefulWaitSeconds}s)..."
    foreach ($proc in $processes) {
        try {
            if ($proc.MainWindowHandle -ne [IntPtr]::Zero) {
                [void]$proc.CloseMainWindow()
            } else {
                Write-Log "No interactive window handle for $procName (PID $($proc.Id)); waiting for exit before termination (use -PreStopScript for RCON save/shutdown)."
            }
        } catch {
            Write-Log "Graceful close request failed for $procName (PID $($proc.Id)): $($_.Exception.Message)"
        }
    }

    $deadline = (Get-Date).AddSeconds($GracefulWaitSeconds)
    while ((Get-Date) -lt $deadline) {
        $remaining = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
        if ($remaining.Count -eq 0) { break }
        Start-Sleep -Seconds 2
    }

    $stillRunning = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
    if ($stillRunning.Count -gt 0) {
        Write-Log "Force-terminating $($stillRunning.Count) remaining instance(s) of $procName..."
        foreach ($proc in $stillRunning) {
            try {
                $proc.Kill()
                $proc.WaitForExit(5000) | Out-Null
            } catch {
                Write-Log "Failed to terminate $procName (PID $($proc.Id)): $($_.Exception.Message)"
            }
        }
    } else {
        Write-Log "Stopped $procName cleanly."
    }

    if ($BetweenServersDelaySeconds -gt 0) {
        Start-Sleep -Seconds $BetweenServersDelaySeconds
    }
}

# Install updates with -IgnoreReboot inside try/catch so errors are logged and reboot still proceeds
Write-Log "Checking and installing Windows Updates..."
try {
    Get-WindowsUpdate -Install -AcceptAll -IgnoreReboot -Verbose *>&1 |
        ForEach-Object {
            $line = $_.ToString()
            Write-Output $line
            $line | Out-File -FilePath $LogFile -Append -Encoding utf8
        }
    Write-Log "Windows Update pass finished."
} catch {
    Write-Log "ERROR during Windows Update: $($_.Exception.Message)"
    Write-Log "Proceeding with scheduled reboot so services recover cleanly."
}

Write-Log "Rebooting in ${PreRebootDelaySeconds} seconds..."
if ($PreRebootDelaySeconds -gt 0) {
    Start-Sleep -Seconds $PreRebootDelaySeconds
}

Restart-Computer -Force
