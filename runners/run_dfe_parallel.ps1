param(
    [ValidateSet("full", "neutral", "both")]
    [string]$Mode = "both",
    [int]$Replicas = 200,
    [int]$MaxConcurrent = 12,
    [int]$TimeoutSec = 3600,
    [string]$L_SIM = "1e9",
    [string]$RunId = (Get-Date -Format "yyyyMMdd_HHmmss"),
    [switch]$Silent = $true
)

$ErrorActionPreference = "Continue"
$dataDir = "C:\Users\fer\Desktop\Tools_MET\SLiM"
$baseOut = Join-Path $dataDir ("results_run_" + $RunId)
$dfeOut = Join-Path $baseOut "dfe"

if (-not (Test-Path $dfeOut)) { New-Item -ItemType Directory -Path $dfeOut -Force | Out-Null }

$logFile = Join-Path $dfeOut "run_dfe_parallel.log"
if (Test-Path $logFile -PathType Container) { Remove-Item $logFile -Recurse -Force }
if (Test-Path $logFile) { Remove-Item $logFile -Force -ErrorAction SilentlyContinue }
New-Item -ItemType File -Path $logFile -Force | Out-Null

function Write-RunLog {
    param([string]$Message)
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message"
    Add-Content -Path $logFile -Value $line
    if (-not $Silent) { Write-Host $Message }
}

$modes = @()
if ($Mode -eq "both") {
    $modes = @("full", "neutral")
} else {
    $modes = @($Mode)
}

$jobsQueue = @()
foreach ($m in $modes) {
    for ($rep = 1; $rep -le $Replicas; $rep++) {
        $seedOffset = if ($m -eq "full") { 100000 } else { 200000 }
        $seed = $seedOffset + $rep
        $prefix = if ($m -eq "full") { "DFE" } else { "NEUTRAL" }
        $outFile = "$prefix`_rep$rep.tsv"
        $treeFile = "$prefix`_rep$rep.trees"
        $enableDel = if ($m -eq "full") { "T" } else { "F" }

        $containerName = "slim_${RunId}_${prefix}_rep${rep}".ToLower()

        $jobsQueue += @{
            Mode = $m
            Replica = $rep
            Seed = $seed
            EnableDeleterious = $enableDel
            OutFile = $outFile
            TreeFile = $treeFile
            ContainerName = $containerName
        }
    }
}

$totalJobs = $jobsQueue.Count
Write-RunLog "============================================================"
Write-RunLog "DFE Parallel Execution"
Write-RunLog "Modes: $($modes -join ', ') | Replicas por modo: $Replicas"
Write-RunLog "Total runs: $totalJobs | Max concurrent: $MaxConcurrent"
Write-RunLog "Timeout por replica: ${TimeoutSec}s | L_SIM: $L_SIM"
Write-RunLog "Output: $dfeOut"
Write-RunLog "============================================================"

$running = @()
$completed = 0
$failed = 0
$startTime = Get-Date

while ($jobsQueue.Count -gt 0 -or $running.Count -gt 0) {
    while ($running.Count -lt $MaxConcurrent -and $jobsQueue.Count -gt 0) {
        $jobInfo = $jobsQueue[0]
        $jobsQueue = @($jobsQueue | Select-Object -Skip 1)

        $dockerArgs = @(
            "run", "--rm",
            "--name", "$($jobInfo.ContainerName)",
            "-v", "${dataDir}:/data",
            "tools-met-slim",
            "-s", "$($jobInfo.Seed)",
            "-d", "ENABLE_DELETERIOUS=$($jobInfo.EnableDeleterious)",
            "-d", "L_SIM=$L_SIM",
            "-d", "OUT_FILE='/data/results_run_$RunId/dfe/$($jobInfo.OutFile)'",
            "-d", "TREE_FILE='/data/results_run_$RunId/dfe/$($jobInfo.TreeFile)'",
            "/data/hippo_baseline_DFE.slim"
        )

        $pwshJob = Start-Job -ScriptBlock {
            param($dockerArgs, $mode, $rep, $seed)
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            try {
                $PSNativeCommandUseErrorActionPreference = $false
                $output = (& docker @dockerArgs 2>&1 | Out-String)
                $exitCode = if ($LASTEXITCODE -eq $null) { -1 } else { [int]$LASTEXITCODE }
                $sw.Stop()
                [PSCustomObject]@{
                    Mode = $mode
                    Replica = $rep
                    Seed = $seed
                    ExitCode = $exitCode
                    ElapsedSec = $sw.Elapsed.TotalSeconds
                    Output = $output
                }
            } catch {
                $sw.Stop()
                [PSCustomObject]@{
                    Mode = $mode
                    Replica = $rep
                    Seed = $seed
                    ExitCode = -999
                    ElapsedSec = $sw.Elapsed.TotalSeconds
                    Output = $_.Exception.Message
                }
            }
        } -ArgumentList @(, $dockerArgs, $jobInfo.Mode, $jobInfo.Replica, $jobInfo.Seed)

        $running += @{ Job = $pwshJob; Info = $jobInfo; StartTime = (Get-Date) }
    }

    Start-Sleep -Seconds 1

    $stillRunning = @()
    foreach ($r in $running) {
        $state = (Get-Job -Id $r.Job.Id).State
        if ($state -eq "Completed" -or $state -eq "Failed") {
            $result = Receive-Job -Id $r.Job.Id -ErrorAction SilentlyContinue
            Remove-Job -Id $r.Job.Id -Force
            $stderrText = (($result | Select-Object -ExpandProperty Output -ErrorAction SilentlyContinue) | Out-String).Trim()

            if ($result -and $result.ExitCode -eq 0) {
                $completed++
                $status = "OK"
            } else {
                $failed++
                $status = "FAIL"
            }

            $pct = [math]::Round((($completed + $failed) / $totalJobs) * 100)
            $elapsed = if ($result) { [math]::Round($result.ElapsedSec, 1) } else { "?" }
            Write-RunLog "[$pct%] $($r.Info.Mode) rep$($r.Info.Replica) seed=$($r.Info.Seed) - $status (${elapsed}s)"

            if ($status -eq "FAIL" -and $stderrText.Length -gt 0) {
                Write-RunLog "  >> $stderrText"
            }
        } elseif ($TimeoutSec -gt 0 -and ((Get-Date) - $r.StartTime).TotalSeconds -gt $TimeoutSec) {
            $failed++
            $pct = [math]::Round((($completed + $failed) / $totalJobs) * 100)
            $elapsed = [math]::Round(((Get-Date) - $r.StartTime).TotalSeconds, 1)
            Write-RunLog "[$pct%] $($r.Info.Mode) rep$($r.Info.Replica) seed=$($r.Info.Seed) - TIMEOUT (${elapsed}s > ${TimeoutSec}s)"
            try { & docker rm -f $r.Info.ContainerName 2>&1 | Out-Null } catch {}
            try { Stop-Job -Id $r.Job.Id -Force -ErrorAction SilentlyContinue } catch {}
            try { Remove-Job -Id $r.Job.Id -Force -ErrorAction SilentlyContinue } catch {}
        } else {
            $stillRunning += $r
        }
    }
    $running = $stillRunning
}

$totalTime = (Get-Date) - $startTime
$summaryFile = Join-Path $dfeOut "run_summary_dfe.txt"
@"
DFE Simulation Summary
Date: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
Modes: $($modes -join ', ')
Replicas per mode: $Replicas
Total runs: $totalJobs
Successful: $completed
Failed: $failed
Total time: $($totalTime.ToString('hh\:mm\:ss'))
Output directory: $dfeOut
"@ | Out-File $summaryFile -Encoding UTF8

Write-RunLog "============================================================"
Write-RunLog "COMPLETADO"
Write-RunLog "Exitosos: $completed / $totalJobs"
Write-RunLog "Fallidos: $failed / $totalJobs"
Write-RunLog "Tiempo total: $($totalTime.ToString('hh\:mm\:ss'))"
Write-RunLog "Resumen: $summaryFile"
Write-RunLog "Log: $logFile"
Write-RunLog "============================================================"
