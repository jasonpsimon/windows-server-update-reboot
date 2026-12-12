<#
.SYNOPSIS
    Gracefully stops configured Windows game servers, installs Windows Updates, logs output, and reboots.
.DESCRIPTION
    Attempts a graceful window close (with configurable timeout) before falling back to force-killing
    each configured game server process, installs available Windows Updates via PSWindowsUpdate,
    writes a timestamped log to $LogDir, and performs a single controlled reboot.
.NOTES
    For dedicated servers that run headless without a main window (e.g., ARK, ASA, 7D2D, Palworld),
    configure an RCON save/exit command prior to running this script (or via -PreStopScript) so
    world saves flush cleanly before process termination.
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

# Ensure log directory exists before writing update output
if (-not (Test-Path -Path $LogDir)) {
    New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
}

$LogFile = Join-Path $LogDir ("{0} - {1} - MSUpdates.log" -f $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd'))

function Write-Log {
    param([string]$Message)
    $entry = "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Write-Output $entry
    Add-Content -Path $LogFile -Value $entry
}

# Optional pre-stop hook (e.g., RCON SaveWorld / DoExit for headless game servers)
if (-not [string]::IsNullOrWhiteSpace($PreStopScript) -and (Test-Path -Path $PreStopScript)) {
    Write-Log "Running pre-stop script: $PreStopScript"
    & $PreStopScript
}

# Gracefully stop configured game server processes, falling back to force kill after timeout
foreach ($procName in $ServerProcesses) {
    $processes = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
    if ($processes.Count -eq 0) {
        Write-Log "Process not running: $procName"
        continue
    }

    Write-Log "Stopping $($processes.Count) instance(s) of $procName (graceful wait: ${GracefulWaitSeconds}s)..."
    foreach ($proc in $processes) {
        try {
            if ($proc.MainWindowHandle -ne [IntPtr]::Zero) {
                [void]$proc.CloseMainWindow()
            } else {
                Stop-Process -Id $proc.Id -ErrorAction SilentlyContinue
            }
        } catch {
            Write-Log "Graceful stop request failed for $procName (PID $($proc.Id)): $($_.Exception.Message)"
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

# Ensure PSWindowsUpdate is available
Write-Log "Loading PSWindowsUpdate module..."
Import-Module PSWindowsUpdate -Force

# Install updates with -IgnoreReboot so log output flushes cleanly before our controlled reboot
Write-Log "Checking and installing Windows Updates..."
Get-WindowsUpdate -Install -AcceptAll -IgnoreReboot -Verbose *>&1 | Tee-Object -FilePath $LogFile -Append

Write-Log "Updates complete. Rebooting in ${PreRebootDelaySeconds} seconds..."
if ($PreRebootDelaySeconds -gt 0) {
    Start-Sleep -Seconds $PreRebootDelaySeconds
}

Restart-Computer -Force
