param(
    [int]$ReplicasPerCell = 100,
    [int]$MaxConcurrent = 12,
    [int]$TimeoutSec = 3600,
    [string]$L_SIM = "1e9",
    [string[]]$HLevels = @("0.1", "0.3"),
    [string[]]$SLevels = @("-0.01", "-0.05"),
    [string]$RunId = (Get-Date -Format "yyyyMMdd_HHmmss"),
    [switch]$Silent = $true
)

$ErrorActionPreference = "Continue"
$dataDir = "C:\Users\fer\Desktop\Tools_MET\SLiM"
$baseOut = Join-Path $dataDir ("results_run_" + $RunId)
$outDir = Join-Path $baseOut "dfe_factorial"

if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }

$logFile = Join-Path $outDir "run_dfe_factorial.log"
if (Test-Path $logFile -PathType Container) { Remove-Item $logFile -Recurse -Force }
if (Test-Path $logFile) { Remove-Item $logFile -Force -ErrorAction SilentlyContinue }
New-Item -ItemType File -Path $logFile -Force | Out-Null

function Write-RunLog {
    param([string]$Message)
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message"
    Add-Content -Path $logFile -Value $line
    if (-not $Silent) { Write-Host $Message }
}

function To-Tag {
    param([string]$x)
    return ($x.Trim() -replace "\\.", "p")
}

$jobsQueue = @()
$comboIndex = 0
foreach ($h in $HLevels) {
    foreach ($s in $SLevels) {
        $hTag = To-Tag $h
        $sTag = To-Tag $s
        $comboDir = "h${hTag}_s${sTag}"
        $comboPath = Join-Path $outDir $comboDir
        if (-not (Test-Path $comboPath)) { New-Item -ItemType Directory -Path $comboPath -Force | Out-Null }

        for ($rep = 1; $rep -le $ReplicasPerCell; $rep++) {
            $seed = 300000 + ($comboIndex * 10000) + $rep
            $containerName = "slim_${RunId}_fac_${comboIndex}_rep${rep}".ToLower()

            $jobsQueue += @{
                ComboIndex = $comboIndex
                ComboDir = $comboDir
                H = $h
                S = $s
                Replica = $rep
                Seed = $seed
                ContainerName = $containerName
            }
        }

        $comboIndex++
    }
}

$totalJobs = $jobsQueue.Count
Write-RunLog "============================================================"
Write-RunLog "DFE Factorial Execution (h × mean(s))"
Write-RunLog "HLevels: $($HLevels -join ', ') | SLevels: $($SLevels -join ', ')"
Write-RunLog "Replicas per cell: $ReplicasPerCell | Total runs: $totalJobs"
Write-RunLog "Max concurrent: $MaxConcurrent | Timeout: ${TimeoutSec}s | L_SIM: $L_SIM"
Write-RunLog "Output: $outDir"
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
            "-d", "ENABLE_DELETERIOUS=T",
            "-d", "L_SIM=$L_SIM",
            "-d", "H_DELETERIOUS=$($jobInfo.H)",
            "-d", "DFE_MEAN_S=$($jobInfo.S)",
            "-d", "OUT_FILE='/data/results_run_$RunId/dfe_factorial/$($jobInfo.ComboDir)/DFE_rep$($jobInfo.Replica).tsv'",
            "-d", "TREE_FILE='/data/results_run_$RunId/dfe_factorial/$($jobInfo.ComboDir)/DFE_rep$($jobInfo.Replica).trees'",
            "/data/hippo_baseline_DFE.slim"
        )

        $pwshJob = Start-Job -ScriptBlock {
            param($dockerArgs, $comboDir, $rep, $seed, $h, $s)
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            try {
                $PSNativeCommandUseErrorActionPreference = $false
                $output = (& docker @dockerArgs 2>&1 | Out-String)
                $exitCode = if ($LASTEXITCODE -eq $null) { -1 } else { [int]$LASTEXITCODE }
                $sw.Stop()
                [PSCustomObject]@{
                    ComboDir = $comboDir
                    Replica = $rep
                    Seed = $seed
                    H = $h
                    S = $s
                    ExitCode = $exitCode
                    ElapsedSec = $sw.Elapsed.TotalSeconds
                    Output = $output
                }
            } catch {
                $sw.Stop()
                [PSCustomObject]@{
                    ComboDir = $comboDir
                    Replica = $rep
                    Seed = $seed
                    H = $h
                    S = $s
                    ExitCode = -999
                    ElapsedSec = $sw.Elapsed.TotalSeconds
                    Output = $_.Exception.Message
                }
            }
        } -ArgumentList @(, $dockerArgs, $jobInfo.ComboDir, $jobInfo.Replica, $jobInfo.Seed, $jobInfo.H, $jobInfo.S)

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
            Write-RunLog "[$pct%] $($r.Info.ComboDir) rep$($r.Info.Replica) seed=$($r.Info.Seed) (h=$($r.Info.H), s=$($r.Info.S)) - $status (${elapsed}s)"

            if ($status -eq "FAIL" -and $stderrText.Length -gt 0) {
                Write-RunLog "  >> $stderrText"
            }
        } elseif ($TimeoutSec -gt 0 -and ((Get-Date) - $r.StartTime).TotalSeconds -gt $TimeoutSec) {
            $failed++
            $pct = [math]::Round((($completed + $failed) / $totalJobs) * 100)
            $elapsed = [math]::Round(((Get-Date) - $r.StartTime).TotalSeconds, 1)
            Write-RunLog "[$pct%] $($r.Info.ComboDir) rep$($r.Info.Replica) seed=$($r.Info.Seed) (h=$($r.Info.H), s=$($r.Info.S)) - TIMEOUT (${elapsed}s > ${TimeoutSec}s)"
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
$summaryFile = Join-Path $outDir "run_summary_dfe_factorial.txt"
@"
DFE Factorial Simulation Summary
Date: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
HLevels: $($HLevels -join ', ')
SLevels: $($SLevels -join ', ')
Replicas per cell: $ReplicasPerCell
Total runs: $totalJobs
Successful: $completed
Failed: $failed
TimeoutSec: $TimeoutSec
L_SIM: $L_SIM
Total time: $($totalTime.ToString('hh\:mm\:ss'))
Output directory: $outDir
"@ | Out-File $summaryFile -Encoding UTF8

Write-RunLog "============================================================"
Write-RunLog "COMPLETADO"
Write-RunLog "Exitosos: $completed / $totalJobs"
Write-RunLog "Fallidos: $failed / $totalJobs"
Write-RunLog "Tiempo total: $($totalTime.ToString('hh\:mm\:ss'))"
Write-RunLog "Resumen: $summaryFile"
Write-RunLog "Log: $logFile"
Write-RunLog "============================================================"
