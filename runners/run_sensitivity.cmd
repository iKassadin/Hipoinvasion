@echo off
setlocal EnableExtensions EnableDelayedExpansion

REM Optional args:
REM   %1 = RUN_ID (e.g., 20260417_151401)
REM   %2 = N_REPS (default 50)

set "N_REPS=50"
if not "%~2"=="" set "N_REPS=%~2"

set "DATA_DIR=C:\Users\fer\Desktop\Tools_MET\SLiM"
set "RUN_ID=20260417_115338"
if not "%~1"=="" set "RUN_ID=%~1"
set "IMG=tools-met-slim"
set "SLIM_FILE=/data/hippo_baseline.slim"

set "HOST_OUT=%DATA_DIR%\results_run_%RUN_ID%"
set "OUT_BASE=/data/results_run_%RUN_ID%"

if not exist "%HOST_OUT%\sens_k" mkdir "%HOST_OUT%\sens_k"
if not exist "%HOST_OUT%\sens_mort" mkdir "%HOST_OUT%\sens_mort"

set "LOG_FILE=%HOST_OUT%\run_sensitivity.log"
if exist "%LOG_FILE%" del /f /q "%LOG_FILE%"

echo ============================================================>>"%LOG_FILE%"
echo Sensitivity runs (K and calf mortality) >>"%LOG_FILE%"
echo Date: %DATE% %TIME% >>"%LOG_FILE%"
echo Output: %HOST_OUT% >>"%LOG_FILE%"
echo ============================================================>>"%LOG_FILE%"

if exist "%HOST_OUT%\sens_k\K2000_rep%N_REPS%.tsv" (
  echo K sensitivity already present; skipping.>>"%LOG_FILE%"
  echo K sensitivity already present; skipping.
) else (
  call :RunK 1000 300000
  if errorlevel 1 exit /b 1
  call :RunK 1500 310000
  if errorlevel 1 exit /b 1
  call :RunK 2000 320000
  if errorlevel 1 exit /b 1
)

if exist "%HOST_OUT%\sens_mort\mort015017_rep%N_REPS%.tsv" (
  echo Mortality sensitivity already present; skipping.>>"%LOG_FILE%"
  echo Mortality sensitivity already present; skipping.
) else (
  call :RunMort 0.28 0.31 mort028031 400000
  if errorlevel 1 exit /b 1
  call :RunMort 0.20 0.22 mort020022 410000
  if errorlevel 1 exit /b 1
  call :RunMort 0.15 0.17 mort015017 420000
  if errorlevel 1 exit /b 1
)

echo DONE>>"%LOG_FILE%"
echo DONE
exit /b 0

:RunK
set "K=%~1"
set "SEED_OFF=%~2"
set "TREE_FILE=%OUT_BASE%/sens_k/K%K%_last.trees"

echo -- K_TOTAL=%K% (%N_REPS% reps) --
echo -- K_TOTAL=%K% (%N_REPS% reps) -- >>"%LOG_FILE%"

for /L %%R in (1,1,%N_REPS%) do (
  set /A SEED=%SEED_OFF% + %%R
  set "OUT_FILE=%OUT_BASE%/sens_k/K%K%_rep%%R.tsv"
  echo   rep%%R seed=!SEED! >>"%LOG_FILE%"
  docker run --rm -v "%DATA_DIR%:/data" %IMG% -s !SEED! -d K_TOTAL=%K% -d OUT_FILE='!OUT_FILE!' -d TREE_FILE='!TREE_FILE!' %SLIM_FILE% >>"%LOG_FILE%" 2>&1
  if errorlevel 1 (
    echo FAIL K%K% rep%%R seed=!SEED!>>"%LOG_FILE%"
    echo FAIL K%K% rep%%R
    exit /b 1
  )
)
exit /b 0

:RunMort
set "M0F=%~1"
set "M0M=%~2"
set "TAG=%~3"
set "SEED_OFF=%~4"
set "TREE_FILE=%OUT_BASE%/sens_mort/%TAG%_last.trees"

echo -- Mortality calves %M0F%/%M0M% (%TAG%) (%N_REPS% reps) --
echo -- Mortality calves %M0F%/%M0M% (%TAG%) (%N_REPS% reps) -- >>"%LOG_FILE%"

for /L %%R in (1,1,%N_REPS%) do (
  set /A SEED=%SEED_OFF% + %%R
  set "OUT_FILE=%OUT_BASE%/sens_mort/%TAG%_rep%%R.tsv"
  echo   rep%%R seed=!SEED! >>"%LOG_FILE%"
  docker run --rm -v "%DATA_DIR%:/data" %IMG% -s !SEED! -d MORT_0_F=%M0F% -d MORT_0_M=%M0M% -d OUT_FILE='!OUT_FILE!' -d TREE_FILE='!TREE_FILE!' %SLIM_FILE% >>"%LOG_FILE%" 2>&1
  if errorlevel 1 (
    echo FAIL %TAG% rep%%R seed=!SEED!>>"%LOG_FILE%"
    echo FAIL %TAG% rep%%R
    exit /b 1
  )
)
exit /b 0
