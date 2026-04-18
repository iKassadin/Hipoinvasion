param(
    [Alias('Replicas')]
    [int]$N_REPLICAS = 200,
    [Alias('MaxConcurrent')]
    [int]$MAX_CONCURRENT = 16,
    [string]$RunId = (Get-Date -Format "yyyyMMdd_HHmmss"),
    [switch]$Silent = $true
)

$ErrorActionPreference = "Continue"
$dataDir = "C:\Users\fer\Desktop\Tools_MET\SLiM"
$outDir = Join-Path $dataDir "results_run_$RunId"
if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }
$containerOutDir = "/data/results_run_$RunId"

$logFile = Join-Path $outDir "run_parallel.log"
if (Test-Path $logFile -PathType Container) { Remove-Item $logFile -Recurse -Force }
if (Test-Path $logFile) { Remove-Item $logFile -Force -ErrorAction SilentlyContinue }
New-Item -ItemType File -Path $logFile -Force | Out-Null

function Write-RunLog {
    param([string]$Message)
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message"
    [System.IO.File]::AppendAllText($logFile, $line + [Environment]::NewLine)
    if (-not $Silent) { Write-Host $Message }
}

$scenarios = @(
    @{Name="baseline"; File="hippo_baseline.slim"},
    @{Name="invasion"; File="hippo_invasion_colombia.slim"},
    @{Name="eutanasia80"; File="hippo_eutanasia80.slim"},
    @{Name="extract30yr"; File="hippo_extract30yr.slim"}
)
$totalJobs = $scenarios.Count * $N_REPLICAS
Write-RunLog "============================================================"
Write-RunLog "SLiM Parallel Execution - Hippo Invasion Colombia"
Write-RunLog "Escenarios: $($scenarios.Count) | Replicas: $N_REPLICAS | Total: $totalJobs"
Write-RunLog "Hilos simultaneos: $MAX_CONCURRENT"
Write-RunLog "============================================================"

$allJobs = @()
$jobQueue = @()

foreach ($scn in $scenarios) {
    for ($rep = 1; $rep -le $N_REPLICAS; $rep++) {
        $seed = 100 * $rep + $scenarios.IndexOf($scn)
        $outFile = "$($scn.Name)_rep$rep.tsv"
        $treeFile = "$($scn.Name)_rep$rep.trees"
        
        $jobQueue += @{
            Scenario = $scn.Name
            File = $scn.File
            Replica = $rep
            Seed = $seed
            OutFile = $outFile
            TreeFile = $treeFile
        }
    }
}

$running = @()
$completed = 0
$failed = 0
$startTime = Get-Date

while ($jobQueue.Count -gt 0 -or $running.Count -gt 0) {
    while ($running.Count -lt $MAX_CONCURRENT -and $jobQueue.Count -gt 0) {
        $job = $jobQueue[0]
        $jobQueue = @($jobQueue | Select-Object -Skip 1)
        
        $dockerArgs = @(
            "run", "--rm",
            "-v", "${dataDir}:/data",
            "tools-met-slim",
            "-s", "$($job.Seed)",
            "-d", "OUT_FILE='$containerOutDir/$($job.OutFile)'",
            "-d", "TREE_FILE='$containerOutDir/$($job.TreeFile)'",
            "/data/$($job.File)"
        )
        
        $pwshJob = Start-Job -ScriptBlock {
            param($dockerArgs, $scnName, $rep, $seed)
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
                try {
                $PSNativeCommandUseErrorActionPreference = $false
                $output = (& docker @dockerArgs 2>&1 | Out-String)
                $exitCode = if ($LASTEXITCODE -eq $null) { -1 } else { [int]$LASTEXITCODE }
                    $sw.Stop()
                    [PSCustomObject]@{
                        Scenario = $scnName
                        Replica = $rep
                        Seed = $seed
                    ExitCode = $exitCode
                        ElapsedSec = $sw.Elapsed.TotalSeconds
                    Output = $output
                    }
                } catch {
                    $sw.Stop()
                    [PSCustomObject]@{
                        Scenario = $scnName
                        Replica = $rep
                        Seed = $seed
                        ExitCode = -999
                        ElapsedSec = $sw.Elapsed.TotalSeconds
                        Output = $_.Exception.Message
                    }
                }
        } -ArgumentList @(, $dockerArgs, $job.Scenario, $job.Replica, $job.Seed)
        
        $running += @{
            Job = $pwshJob
            Info = $job
            StartTime = Get-Date
        }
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
            Write-RunLog "[$pct%] $($r.Info.Scenario) rep$($r.Info.Replica) seed=$($r.Info.Seed) - $status (${elapsed}s)"
            
            if ($status -eq "FAIL" -and $stderrText.Length -gt 0) {
                Write-RunLog "  >> $stderrText"
            }
        } else {
            $stillRunning += $r
        }
    }
    $running = $stillRunning
}

$totalTime = (Get-Date) - $startTime
Write-RunLog "============================================================"
Write-RunLog "COMPLETADO"
Write-RunLog "Exitosos: $completed / $totalJobs"
Write-RunLog "Fallidos: $failed / $totalJobs"
Write-RunLog "Tiempo total: $($totalTime.ToString('hh\:mm\:ss'))"
Write-RunLog "============================================================"

$summaryFile = Join-Path $outDir "run_summary.txt"
@"
SLiM Simulation Summary
Date: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
Scenarios: $($scenarios.Count) (baseline, invasion, eutanasia80, extract30yr)
Replicas per scenario: $N_REPLICAS
Total runs: $totalJobs
Successful: $completed
Failed: $failed
Total time: $($totalTime.ToString('hh\:mm\:ss'))
Seeds: 100-$(100 * $N_REPLICAS + 2)
Output directory: $outDir
"@ | Out-File $summaryFile -Encoding UTF8

Write-RunLog "Resultados en: $outDir"
Write-RunLog "Log en: $logFile"
