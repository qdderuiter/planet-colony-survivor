# Runs local Blender/Godot jobs on the owner's PC with multi-lane scheduling, live logs, and dynamic resource scaling.
# Lanes (auto-detected unless -Lane is passed):
#   fast      (1 slot)  - Blender exports and standalone Godot --import (never blocked by soak/tests)
#   general   (2 slots) - Focused Godot tests, screenshots, and batched -ImportFirst runs
#   soak      (1 slot)  - Long multi-day sims (e.g. playtest_sim mode=spire), isolated + low priority
#   exclusive (all)     - Benchmarks / perf_report.tscn; drains all lanes so FPS timings stay clean
# Usage:
#   powershell -NoProfile -File tools/local-compute.ps1 -Status
#   powershell -NoProfile -File tools/local-compute.ps1 -Status -Tail 20
#   powershell -NoProfile -File tools/local-compute.ps1 -Label "#238 export" -Exe blender -ArgList "-b -P tools/blender/export_glb.py -- --asset wind_turbine"
#   powershell -NoProfile -File tools/local-compute.ps1 -Label "#N capture" -ImportFirst -Exe godot -ArgList "--path . --resolution 1600x900 --fixed-fps 60 res://tests/screenshot.tscn -- out=tmp.png seed=42"
#   powershell -NoProfile -File tools/local-compute.ps1 -Label "#283 perf" -Exclusive -Exe godot -ArgList "--path . --resolution 1600x900 --fixed-fps 60 res://tests/perf_report.tscn -- seed=42"
# -Exe accepts blender, godot or a full path. Set BLENDER_EXE / GODOT_EXE to override discovery.
[CmdletBinding()]
param(
    [string]$Exe,
    [string]$Label = 'unnamed job',
    [ValidateSet('auto', 'fast', 'general', 'soak', 'exclusive')]
    [string]$Lane = 'auto',
    [switch]$Exclusive,
    [switch]$ImportFirst,
    [int]$WaitMinutes = 60,
    [int]$MaxMinutes = 30,              # run-time limit per step; raise it for a long render/sim
    [switch]$Status,
    [int]$Tail = 0,                     # with -Status, print the last N lines of each active job's log
    [string]$ArgList = ''
)
$ErrorActionPreference = 'Stop'

$MaxShare = 0.80                        # hard 80% ceiling on owner's PC (owner, 2026-12-13)
$MinThreads = 2                         # healthy floor so jobs make progress
$ReserveRamBytes = [int64](3.5GB)       # keep >= 3.5 GB free for OS/IDE/browser
$EmergencyFreeRamBytes = [int64](1.5GB) # kill job if system free RAM drops below 1.5 GB
$MinRamCapBytes = [int64](2.0GB)
$MaxLogFiles = 100

$Logical = [Environment]::ProcessorCount
$MaxThreads = [Math]::Max($MinThreads, [int][Math]::Floor($Logical * $MaxShare))
$TotalRamBytes = [int64](Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
$MaxRamBytes = [int64]($TotalRamBytes * $MaxShare)

$StateDir = Join-Path $env:LOCALAPPDATA 'planet-colony-survivor'
$SlotsDir = Join-Path $StateDir 'slots'
$LogsDir = Join-Path $StateDir 'logs'
$StateFile = Join-Path $StateDir 'compute-job.json'           # legacy single-file pointer (kept updated best-effort)
$HistoryFile = Join-Path $StateDir 'compute-history.jsonl'    # one line per job, read by tools/workflow_metrics.py
New-Item -ItemType Directory -Force -Path $StateDir, $SlotsDir, $LogsDir | Out-Null

$GateMutexName = 'Global\PlanetColonySurvivorLocalCompute_ExclusiveGate'
$LogMutexName = 'Global\PlanetColonySurvivorLocalCompute_Log'
$LegacyMutexName = 'Global\PlanetColonySurvivorLocalCompute'

$AllSlotSpecs = @(
    @{ Name = 'fast';      Lane = 'fast';    Mutex = 'Global\PlanetColonySurvivorLocalCompute_Fast' }
    @{ Name = 'general-0'; Lane = 'general'; Mutex = 'Global\PlanetColonySurvivorLocalCompute_General_0' }
    @{ Name = 'general-1'; Lane = 'general'; Mutex = 'Global\PlanetColonySurvivorLocalCompute_General_1' }
    @{ Name = 'soak';      Lane = 'soak';    Mutex = 'Global\PlanetColonySurvivorLocalCompute_Soak' }
)

function Get-DynamicBudget {
    $cpuBusy = 0
    try {
        $perf = Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction Stop
        $cpuBusy = [int]$perf.PercentProcessorTime
    } catch {
        $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cpu -and $null -ne $cpu.LoadPercentage) { $cpuBusy = [int]$cpu.LoadPercentage }
    }
    $os = Get-CimInstance Win32_OperatingSystem
    $freeRam = [int64]$os.FreePhysicalMemory * 1024

    $freeCpuFrac = [Math]::Max(0.15, (100 - $cpuBusy) / 100.0)
    $threads = [int][Math]::Floor($freeCpuFrac * $Logical * $MaxShare)
    $threads = [Math]::Max($MinThreads, [Math]::Min($MaxThreads, $threads))

    $ramCap = $freeRam - $ReserveRamBytes
    $ramCap = [Math]::Max($MinRamCapBytes, [Math]::Min($MaxRamBytes, $ramCap))

    return [pscustomobject]@{
        CpuBusyPct   = $cpuBusy
        FreeRamGB    = [Math]::Round($freeRam / 1GB, 2)
        FreeRamBytes = $freeRam
        Threads      = $threads
        RamCapBytes  = $ramCap
        RamCapGB     = [Math]::Round($ramCap / 1GB, 2)
    }
}

function Test-MutexBusy([string]$mutexName) {
    $probe = $null
    try {
        $probe = New-Object System.Threading.Mutex($false, $mutexName)
        $free = $false
        try { $free = $probe.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $free = $true }
        if ($free) {
            try { $probe.ReleaseMutex() } catch { }
            return $false
        }
        return $true
    } finally {
        if ($probe) { $probe.Dispose() }
    }
}

function Get-SlotStatePath([string]$slotName) {
    return (Join-Path $SlotsDir "$slotName.json")
}

function Get-ActiveSlotStates {
    $active = @()
    foreach ($file in (Get-ChildItem -LiteralPath $SlotsDir -Filter '*.json' -ErrorAction SilentlyContinue)) {
        try {
            $state = Get-Content -Raw -LiteralPath $file.FullName | ConvertFrom-Json
            if ($state -and $state.state -eq 'running' -and $state.pid) {
                $alive = Get-Process -Id ([int]$state.pid) -ErrorAction SilentlyContinue
                if ($alive) {
                    $active += $state
                }
            }
        } catch { }
    }
    return $active
}

function Write-SlotState([string]$slotName, [System.Collections.IDictionary]$payload) {
    $path = Get-SlotStatePath $slotName
    $json = $payload | ConvertTo-Json -Depth 4
    Set-Content -Encoding UTF8 -LiteralPath $path -Value $json
    # Best-effort mirror to legacy compute-job.json when no pre-lanes caller holds the legacy mutex
    try {
        if (-not (Test-MutexBusy $LegacyMutexName)) {
            Set-Content -Encoding UTF8 -LiteralPath $StateFile -Value $json
        }
    } catch { }
}

function Clear-SlotState([string]$slotName, [string]$label, [string]$logPath) {
    $path = Get-SlotStatePath $slotName
    $payload = @{
        slot     = $slotName
        label    = $label
        state    = 'idle'
        finished = (Get-Date).ToString('s')
        logPath  = $logPath
    }
    try { Set-Content -Encoding UTF8 -LiteralPath $path -Value ($payload | ConvertTo-Json -Depth 4) } catch { }
}

function Format-ActiveSummary {
    $active = Get-ActiveSlotStates
    if ($active.Count -eq 0) { return 'none' }
    $parts = foreach ($s in $active) {
        $elapsed = ''
        try {
            $span = (Get-Date) - [datetime]::Parse($s.started)
            $elapsed = ("{0:N1}m" -f $span.TotalMinutes)
        } catch { }
        "[$($s.slot)] '$($s.label)' pid=$($s.pid) elapsed=$elapsed log=$($s.logPath)"
    }
    return ($parts -join '; ')
}

function Resolve-Lane([bool]$isBlender, [string]$argList, [string]$requestedLane, [bool]$exclusiveSwitch, [bool]$importFirst) {
    if ($exclusiveSwitch -or $requestedLane -eq 'exclusive') { return 'exclusive' }
    if ($requestedLane -ne 'auto') { return $requestedLane }
    if ($isBlender) { return 'fast' }
    if ($argList -match '(?i)perf_report\.tscn') { return 'exclusive' }
    if ($argList -match '(?i)(playtest_sim\.tscn.*mode=spire|mode=spire.*playtest_sim\.tscn|--soak\b|soak=1)') { return 'soak' }
    if (-not $importFirst -and $argList -match '(?i)--import(\s|$)' -and $argList -notmatch '\.tscn') { return 'fast' }
    return 'general'
}

function Get-LaneThreadTarget([string]$resolvedLane, $budget) {
    $activeCount = [Math]::Max(1, @(Get-ActiveSlotStates | Where-Object { $_.lane -ne 'soak' }).Count)
    switch ($resolvedLane) {
        'exclusive' { return $budget.Threads }
        'soak'      { return [Math]::Max($MinThreads, [Math]::Min(3, $budget.Threads)) }
        default     {
            $share = [int][Math]::Floor($budget.Threads / $activeCount)
            return [Math]::Max($MinThreads, [Math]::Min($budget.Threads, $share))
        }
    }
}

function Get-AffinityMask([string]$slotName, [int]$threads, [int]$logical) {
    $cap = [Math]::Min(62, $logical)
    $count = [Math]::Max(1, [Math]::Min($cap, $threads))
    $offset = switch ($slotName) {
        'general-1' { [Math]::Max(0, $cap - $count) }
        'soak'      { [Math]::Max(0, $cap - $count) }
        default     { 0 }
    }
    $mask = [int64]0
    for ($i = $offset; $i -lt ($offset + $count); $i++) {
        $mask = $mask -bor ([int64]1 -shl $i)
    }
    return [IntPtr]$mask
}

function Get-JobPriority([string]$resolvedLane, [int]$cpuBusyPct) {
    if ($resolvedLane -eq 'soak') {
        if ($cpuBusyPct -ge 50) { return 'Idle' }
        return 'BelowNormal'
    }
    if ($cpuBusyPct -ge 85) { return 'Idle' }
    return 'BelowNormal'
}

function Get-SafeSlug([string]$text) {
    $slug = ($text -replace '[^a-zA-Z0-9._-]+', '-').Trim('-')
    if (-not $slug) { return 'job' }
    if ($slug.Length -gt 40) { return $slug.Substring(0, 40).Trim('-') }
    return $slug
}

function Prune-OldLogs {
    try {
        $old = Get-ChildItem -LiteralPath $LogsDir -Filter '*.log' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -Skip $MaxLogFiles
        foreach ($f in $old) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
    } catch { }
}

function Write-HistoryEntry([System.Collections.IDictionary]$entry) {
    $logMutex = $null
    $locked = $false
    try {
        $logMutex = New-Object System.Threading.Mutex($false, $LogMutexName)
        try { $locked = $logMutex.WaitOne(5000) } catch [System.Threading.AbandonedMutexException] { $locked = $true }
        Add-Content -Encoding UTF8 -Path $HistoryFile -Value ($entry | ConvertTo-Json -Compress)
    } catch { } finally {
        if ($locked -and $logMutex) { try { $logMutex.ReleaseMutex() } catch { } }
        if ($logMutex) { $logMutex.Dispose() }
    }
}

function Try-AcquireMutex([System.Threading.Mutex]$m, [int]$timeoutMs) {
    try { return $m.WaitOne($timeoutMs) } catch [System.Threading.AbandonedMutexException] { return $true }
}

if ($Status) {
    $b = Get-DynamicBudget
    Write-Host ("System: CPU busy {0}% | Free RAM {1} GB | Dynamic budget: {2}/{3} threads, {4} GB cap (max {7}% = {5}t/{6} GB)" -f `
        $b.CpuBusyPct, $b.FreeRamGB, $b.Threads, $Logical, $b.RamCapGB, $MaxThreads, [Math]::Round($MaxRamBytes / 1GB, 1), [int]($MaxShare * 100))

    $gateBusy = Test-MutexBusy $GateMutexName
    $legacyBusy = Test-MutexBusy $LegacyMutexName
    Write-Host ("Exclusive gate: {0}" -f $(if ($gateBusy) { 'HELD (draining/running exclusive job)' } else { 'FREE' }))

    Write-Host "`nLanes:"
    foreach ($spec in $AllSlotSpecs) {
        $busy = Test-MutexBusy $spec.Mutex
        $statePath = Get-SlotStatePath $spec.Name
        if ($busy -and (Test-Path -LiteralPath $statePath)) {
            $s = Get-Content -Raw -LiteralPath $statePath | ConvertFrom-Json
            $elapsed = '?'
            try { $elapsed = "{0:N1} min" -f ((Get-Date) - [datetime]::Parse($s.started)).TotalMinutes } catch { }
            Write-Host ("  [{0,-9}] BUSY  '{1}' pid={2} elapsed={3} threads={4} ramCap={5}GB" -f $spec.Name, $s.label, $s.pid, $elapsed, $s.threads, $s.ramLimitGB)
            if ($s.cwd) { Write-Host ("              cwd: {0}" -f $s.cwd) }
            if ($s.logPath) {
                Write-Host ("              log: {0}" -f $s.logPath)
                if ($Tail -gt 0 -and (Test-Path -LiteralPath $s.logPath)) {
                    Write-Host "              --- last $Tail lines ---"
                    Get-Content -LiteralPath $s.logPath -Tail $Tail | ForEach-Object { Write-Host "              $_" }
                }
            }
        } elseif ($busy) {
            Write-Host ("  [{0,-9}] BUSY  (no state metadata)" -f $spec.Name)
        } else {
            Write-Host ("  [{0,-9}] FREE" -f $spec.Name)
        }
    }

    if ($legacyBusy) {
        Write-Host "`nLegacy single-slot mutex: BUSY (pre-lanes caller still running)"
        if (Test-Path -LiteralPath $StateFile) { Get-Content -Raw -LiteralPath $StateFile | Write-Host }
    }
    Write-Host "`nLogs dir: $LogsDir"
    exit 0
}

if (-not $Exe) { throw 'Pass -Exe blender|godot|<path>.' }

function Resolve-Tool([string]$name) {
    if (Test-Path -LiteralPath $name) { return (Resolve-Path -LiteralPath $name).Path }
    switch ($name.ToLowerInvariant()) {
        'blender' {
            if ($env:BLENDER_EXE) { return $env:BLENDER_EXE }
            $hit = Get-ChildItem 'C:\Program Files\Blender Foundation' -Recurse -Filter blender.exe -ErrorAction SilentlyContinue |
                Sort-Object FullName -Descending | Select-Object -First 1
            if ($hit) { return $hit.FullName }
        }
        'godot' {
            if ($env:GODOT_EXE) { return $env:GODOT_EXE }
            $searchParents = @((Split-Path -Parent (Split-Path -Parent $PSScriptRoot)))
            # T3 worktrees live under ~/.t3/worktrees, so also look next to the main checkout.
            $commonGit = git -C $PSScriptRoot rev-parse --path-format=absolute --git-common-dir 2>$null
            if ($commonGit) {
                $searchParents += (Split-Path -Parent (Split-Path -Parent $commonGit))
            }
            foreach ($parent in $searchParents) {
                $known = Join-Path $parent 'Godot_v4.8-stable_win64_console.exe'
                if (Test-Path -LiteralPath $known) { return $known }
                $any = Get-ChildItem -LiteralPath $parent -Filter 'Godot_v*-stable_win64_console.exe' -ErrorAction SilentlyContinue |
                    Sort-Object Name -Descending | Select-Object -First 1
                if ($any) { return $any.FullName }
            }
            $cmd = Get-Command 'godot*' -CommandType Application -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -notmatch 'mcp' } | Select-Object -First 1
            if ($cmd) { return $cmd.Source }
        }
    }
    $cmd = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    throw "Cannot find '$name'. Set BLENDER_EXE or GODOT_EXE, or pass a full path."
}

function Invoke-ManagedProcess(
    [string]$exePath,
    [string]$stepArgs,
    [string]$stepLabel,
    [string]$resolvedLane,
    [string]$slotName,
    [bool]$isBlender,
    [int]$maxMinutes,
    [string]$logPath,
    [string]$jobStartedIso,
    [IO.StreamWriter]$logWriter
) {
    $budget = Get-DynamicBudget
    $currentThreads = Get-LaneThreadTarget $resolvedLane $budget
    if ($isBlender -and $stepArgs -notmatch '(^|\s)(--threads|-t)\s') {
        $stepArgs = "--threads $currentThreads $stepArgs"
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exePath
    $psi.Arguments = $stepArgs
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = (Get-Location).Path
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8

    $logWriter.WriteLine("=== [$((Get-Date).ToString('s'))] [$resolvedLane/$slotName] $stepLabel ===")
    $logWriter.WriteLine("CMD: `"$exePath`" $stepArgs")
    $logWriter.WriteLine("CWD: $($psi.WorkingDirectory)")

    $proc = [System.Diagnostics.Process]::Start($psi)
    try {
        $proc.PriorityClass = Get-JobPriority $resolvedLane $budget.CpuBusyPct
        $proc.ProcessorAffinity = Get-AffinityMask $slotName $currentThreads $Logical
    } catch { if (-not $proc.HasExited) { throw } }

    Write-SlotState $slotName @{
        slot       = $slotName
        lane       = $resolvedLane
        label      = $stepLabel
        state      = 'running'
        pid        = $proc.Id
        exe        = $exePath
        cwd        = $psi.WorkingDirectory
        started    = $jobStartedIso
        updated    = (Get-Date).ToString('s')
        threads    = $currentThreads
        ramLimitGB = $budget.RamCapGB
        logPath    = $logPath
    }
    Write-Host "Running '$stepLabel' [$resolvedLane/$slotName] (pid $($proc.Id)) on $currentThreads/$Logical threads (CPU $($budget.CpuBusyPct)% busy, RAM cap $($budget.RamCapGB) GB, Free $($budget.FreeRamGB) GB)."
    Write-Host "Log: $logPath"

    $outTask = $proc.StandardOutput.ReadLineAsync()
    $errTask = $proc.StandardError.ReadLineAsync()
    $runTime = [System.Diagnostics.Stopwatch]::StartNew()
    $lastScaleCheck = $runTime.Elapsed.TotalMilliseconds

    while ($true) {
        $didIO = $false
        if ($null -ne $outTask -and $outTask.IsCompleted) {
            $didIO = $true
            $line = $null
            try { $line = $outTask.GetAwaiter().GetResult() } catch { $outTask = $null }
            if ($null -ne $outTask) {
                if ($null -eq $line) {
                    $outTask = $null
                } else {
                    [Console]::Out.WriteLine($line)
                    $logWriter.WriteLine($line)
                    $outTask = $proc.StandardOutput.ReadLineAsync()
                }
            }
        }
        if ($null -ne $errTask -and $errTask.IsCompleted) {
            $didIO = $true
            $line = $null
            try { $line = $errTask.GetAwaiter().GetResult() } catch { $errTask = $null }
            if ($null -ne $errTask) {
                if ($null -eq $line) {
                    $errTask = $null
                } else {
                    [Console]::Error.WriteLine($line)
                    $logWriter.WriteLine("[stderr] $line")
                    $errTask = $proc.StandardError.ReadLineAsync()
                }
            }
        }

        if ($proc.HasExited -and $null -eq $outTask -and $null -eq $errTask) {
            break
        }

        if (-not $proc.HasExited -and $runTime.Elapsed.TotalMinutes -ge $maxMinutes) {
            $msg = "'$stepLabel' ran longer than $maxMinutes min and was stopped. Check $logPath for a parse error or a missing quit()."
            Write-Warning $msg
            $logWriter.WriteLine("=== TIMEOUT: $msg ===")
            & taskkill /PID $proc.Id /T /F | Out-Null
            return 124
        }

        if (-not $proc.HasExited -and ($runTime.Elapsed.TotalMilliseconds - $lastScaleCheck) -ge 2000) {
            $lastScaleCheck = $runTime.Elapsed.TotalMilliseconds
            $live = Get-DynamicBudget
            $targetThreads = Get-LaneThreadTarget $resolvedLane $live
            if ($targetThreads -ne $currentThreads -and -not $proc.HasExited) {
                try {
                    $proc.ProcessorAffinity = Get-AffinityMask $slotName $targetThreads $Logical
                    $proc.PriorityClass = Get-JobPriority $resolvedLane $live.CpuBusyPct
                    Write-Host "Scaled '$stepLabel' [$slotName] threads: $currentThreads -> $targetThreads/$Logical (CPU $($live.CpuBusyPct)% busy, Free RAM $($live.FreeRamGB) GB)."
                    $currentThreads = $targetThreads
                    Write-SlotState $slotName @{
                        slot       = $slotName
                        lane       = $resolvedLane
                        label      = $stepLabel
                        state      = 'running'
                        pid        = $proc.Id
                        exe        = $exePath
                        cwd        = $psi.WorkingDirectory
                        started    = $jobStartedIso
                        updated    = (Get-Date).ToString('s')
                        threads    = $currentThreads
                        ramLimitGB = $live.RamCapGB
                        logPath    = $logPath
                    }
                } catch { }
            }

            $tree = @($proc.Id) + @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($proc.Id)" -ErrorAction SilentlyContinue | ForEach-Object { $_.ProcessId })
            $ws = [int64]0
            foreach ($id in $tree) { $p = Get-Process -Id $id -ErrorAction SilentlyContinue; if ($p) { $ws += $p.WorkingSet64 } }
            if ($ws -gt $live.RamCapBytes -or $live.FreeRamBytes -lt $EmergencyFreeRamBytes) {
                $msg = "'$stepLabel' hit RAM safety boundary (job $([Math]::Round($ws / 1GB, 2)) GB / cap $($live.RamCapGB) GB, system free $($live.FreeRamGB) GB). Stopping to keep PC responsive."
                Write-Warning $msg
                $logWriter.WriteLine("=== RAM GUARD: $msg ===")
                & taskkill /PID $proc.Id /T /F | Out-Null
                return 137
            }
        }

        if (-not $didIO) {
            Start-Sleep -Milliseconds 100
        }
    }

    $proc.WaitForExit()
    $logWriter.WriteLine("=== [$((Get-Date).ToString('s'))] EXIT $($proc.ExitCode) ===")
    return $proc.ExitCode
}

$exePath = Resolve-Tool $Exe
$isBlender = [IO.Path]::GetFileNameWithoutExtension($exePath) -match '^blender'
$resolvedLane = Resolve-Lane $isBlender $ArgList $Lane ([bool]$Exclusive) ([bool]$ImportFirst)

$heldMutexes = New-Object System.Collections.Generic.List[System.Threading.Mutex]
$gateMutex = New-Object System.Threading.Mutex($false, $GateMutexName)
$slotName = $null
$logPath = $null
$logWriter = $null
$queuedAt = Get-Date
$startedAt = $null
$jobExit = $null
$deadline = $queuedAt.AddMinutes($WaitMinutes)

try {
    $reportedWait = $false
    if ($resolvedLane -eq 'exclusive') {
        $remainingMs = [int][Math]::Max(0, ($deadline - (Get-Date)).TotalMilliseconds)
        if (-not (Try-AcquireMutex $gateMutex $remainingMs)) {
            $jobExit = 75
            [Console]::Error.WriteLine("Timed out waiting for exclusive gate ($WaitMinutes min).")
            exit 75
        }
        $heldMutexes.Add($gateMutex)
        foreach ($spec in $AllSlotSpecs) {
            $m = New-Object System.Threading.Mutex($false, $spec.Mutex)
            $remainingMs = [int][Math]::Max(0, ($deadline - (Get-Date)).TotalMilliseconds)
            if (-not (Try-AcquireMutex $m 0)) {
                if (-not $reportedWait) {
                    Write-Host "Exclusive job '$Label' draining active lanes (up to $WaitMinutes min): $(Format-ActiveSummary)"
                    $reportedWait = $true
                }
                if (-not (Try-AcquireMutex $m $remainingMs)) {
                    $m.Dispose()
                    $jobExit = 75
                    [Console]::Error.WriteLine("Timed out draining lane '$($spec.Name)' for exclusive job.")
                    exit 75
                }
            }
            $heldMutexes.Add($m)
        }
        $slotName = 'exclusive'
    } else {
        $candidates = @($AllSlotSpecs | Where-Object { $_.Lane -eq $resolvedLane })
        $candidateMutexes = @()
        foreach ($spec in $candidates) {
            $candidateMutexes += [pscustomobject]@{
                Name  = $spec.Name
                Mutex = New-Object System.Threading.Mutex($false, $spec.Mutex)
            }
        }
        try {
            while ($true) {
                $remainingMs = [int][Math]::Max(0, ($deadline - (Get-Date)).TotalMilliseconds)
                if ($remainingMs -le 0) {
                    $jobExit = 75
                    [Console]::Error.WriteLine("Timed out waiting for lane '$resolvedLane' ($WaitMinutes min).")
                    exit 75
                }
                $gateFree = Try-AcquireMutex $gateMutex ([Math]::Min(250, $remainingMs))
                if ($gateFree) {
                    try { $gateMutex.ReleaseMutex() } catch { }
                    foreach ($c in $candidateMutexes) {
                        if (Try-AcquireMutex $c.Mutex 0) {
                            $heldMutexes.Add($c.Mutex)
                            $slotName = $c.Name
                            break
                        }
                    }
                    if ($slotName) { break }
                }
                if (-not $reportedWait) {
                    Write-Host "Lane '$resolvedLane' busy for '$Label' (waiting up to $WaitMinutes min). Active: $(Format-ActiveSummary)"
                    $reportedWait = $true
                }
                Start-Sleep -Milliseconds 250
            }
        } finally {
            foreach ($c in $candidateMutexes) {
                if (-not $heldMutexes.Contains($c.Mutex)) { $c.Mutex.Dispose() }
            }
        }
    }

    $startedAt = Get-Date
    $jobStartedIso = $startedAt.ToString('s')
    $stamp = $startedAt.ToString('yyyyMMdd-HHmmss')
    $slug = Get-SafeSlug $Label
    $logPath = Join-Path $LogsDir "$stamp-$slotName-$slug.log"
    Prune-OldLogs
    $logWriter = New-Object System.IO.StreamWriter($logPath, $true, [Text.UTF8Encoding]::new($false))
    $logWriter.AutoFlush = $true

    if ($ImportFirst) {
        if ($isBlender) {
            Write-Warning '-ImportFirst only applies to Godot; skipping import step for Blender.'
        } else {
            $importExit = Invoke-ManagedProcess $exePath '--headless --path . --import' "$Label (import)" $resolvedLane $slotName $false $MaxMinutes $logPath $jobStartedIso $logWriter
            if ($importExit -ne 0) {
                $jobExit = $importExit
                exit $importExit
            }
        }
    }

    $jobExit = Invoke-ManagedProcess $exePath $ArgList $Label $resolvedLane $slotName $isBlender $MaxMinutes $logPath $jobStartedIso $logWriter
    exit $jobExit
} finally {
    if ($logWriter) {
        try { $logWriter.Dispose() } catch { }
    }
    try {
        $endedAt = Get-Date
        $waitEnd = if ($startedAt) { $startedAt } else { $endedAt }
        $entry = [ordered]@{
            label    = $Label
            lane     = $resolvedLane
            slot     = $slotName
            exe      = [IO.Path]::GetFileNameWithoutExtension($exePath)
            queued   = $queuedAt.ToString('s')
            started  = if ($startedAt) { $startedAt.ToString('s') } else { $null }
            finished = $endedAt.ToString('s')
            waitMin  = [Math]::Round(($waitEnd - $queuedAt).TotalMinutes, 2)
            runMin   = if ($startedAt) { [Math]::Round(($endedAt - $startedAt).TotalMinutes, 2) } else { 0 }
            exit     = $jobExit
            logPath  = $logPath
        }
        Write-HistoryEntry $entry
    } catch { }
    if ($slotName) {
        Clear-SlotState $slotName $Label $logPath
    }
    for ($i = $heldMutexes.Count - 1; $i -ge 0; $i--) {
        $m = $heldMutexes[$i]
        try { $m.ReleaseMutex() } catch { }
        if ($m -ne $gateMutex) {
            try { $m.Dispose() } catch { }
        }
    }
    if ($gateMutex) {
        try { $gateMutex.Dispose() } catch { }
    }
}
