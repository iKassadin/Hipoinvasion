param(
    [int]$Replicas = 200,
    [int]$TimeoutSec = 180,
    [switch]$Silent = $true
)

$ErrorActionPreference = 'Stop'

$root = 'C:/Users/fer/Desktop/Tools_MET/SLiM'
$outDir = Join-Path $root 'results'

if (-not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir | Out-Null
}

$logFile = Join-Path $outDir 'run_demography_clean.log'
if (Test-Path $logFile -PathType Container) { Remove-Item $logFile -Recurse -Force }
if (Test-Path $logFile) { Remove-Item $logFile -Force -ErrorAction SilentlyContinue }
New-Item -ItemType File -Path $logFile -Force | Out-Null

function Write-RunLog {
    param([string]$Message)
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message"
    Add-Content -Path $logFile -Value $line
    if (-not $Silent) { Write-Host $Message }
}

Get-ChildItem $outDir -Filter '*.tsv' -ErrorAction SilentlyContinue | Remove-Item -Force
Get-ChildItem $outDir -Filter '*.trees' -ErrorAction SilentlyContinue | Remove-Item -Force

$stdoutLog = Join-Path $env:TEMP 'slim_demography_stdout.log'
$stderrLog = Join-Path $env:TEMP 'slim_demography_stderr.log'

$scenarios = @(
    @{ Name = 'baseline';   File = 'hippo_baseline.slim';          Offset = 0 },
    @{ Name = 'invasion';   File = 'hippo_invasion_colombia.slim'; Offset = 1 },
    @{ Name = 'eutanasia80'; File = 'hippo_eutanasia80.slim';      Offset = 2 },
    @{ Name = 'extract30yr'; File = 'hippo_extract30yr.slim';      Offset = 3 }
)

$total = $scenarios.Count * $Replicas
$done = 0
$ok = 0
$fail = 0
$start = Get-Date

foreach ($s in $scenarios) {
    for ($rep = 1; $rep -le $Replicas; $rep++) {
        $done++
        $seed = 100 * $rep + $s.Offset
        $outFile = "/data/results/$($s.Name)_rep$rep.tsv"
        $treeFile = "/data/results/$($s.Name)_rep$rep.trees"

        $args = @(
            'run', '--rm',
            '-v', "${root}:/data",
            'tools-met-slim',
            '-s', "$seed",
            '-d', "OUT_FILE='$outFile'",
            '-d', "TREE_FILE='$treeFile'",
            "/data/$($s.File)"
        )

        $proc = Start-Process -FilePath 'docker' -ArgumentList $args -NoNewWindow -PassThru `
            -RedirectStandardOutput $stdoutLog -RedirectStandardError $stderrLog

        $finished = $proc.WaitForExit($TimeoutSec * 1000)
        if (-not $finished) {
            try { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue } catch {}
            $fail++
            Write-RunLog "TIMEOUT: $($s.Name) rep$rep seed=$seed (> ${TimeoutSec}s)"
        } else {
            if ($proc.ExitCode -eq 0) {
                $ok++
            } else {
                $fail++
                Write-RunLog "FAIL: $($s.Name) rep$rep seed=$seed exit=$($proc.ExitCode)"
            }
        }

        if (($done % 10) -eq 0) {
            Write-RunLog "[$done/$total] ok=$ok fail=$fail"
        }
    }
}

$elapsed = (Get-Date) - $start
$summary = @(
    'SLiM Simulation Summary',
    "Date: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
    'Scenarios: 4 (baseline, invasion, eutanasia80, extract30yr)',
    "Replicas per scenario: $Replicas",
    "Total runs: $total",
    "Successful: $ok",
    "Failed: $fail",
    "Total time: $($elapsed.ToString('hh\:mm\:ss'))",
    "Output directory: $outDir"
)
$summary | Out-File (Join-Path $outDir 'run_summary.txt') -Encoding utf8

Write-RunLog "DONE ok=$ok fail=$fail time=$($elapsed.ToString('hh\:mm\:ss'))"
Write-RunLog "Log: $logFile"
