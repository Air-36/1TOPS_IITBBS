@echo off
rem ===========================================================================
rem setup.bat - one-time setup of a WINDOWS host PC for the Pi 4 SPI-slave boot server
rem   (Linux / macOS: setup.sh). Double-click it, or run it in a Command Prompt here.
rem   1. finds Python 3 (the "py" launcher from python.org, else "python")
rem   2. makes a private environment .venv here with pyserial + pyelftools
rem   3. lists the COM ports and checks the Pi if it is connected and running
rem ===========================================================================
setlocal
cd /d "%~dp0"

echo == 1. Python 3
set "PY="
py -3 --version >nul 2>&1 && set "PY=py -3"
if not defined PY (
  python --version >nul 2>&1 && set "PY=python"
)
if not defined PY (
  echo   [FAIL] Python 3 not found. Install it from https://www.python.org/downloads/
  echo          ^(tick "Add python.exe to PATH" in the installer^), then run setup.bat again.
  goto :end
)
%PY% --version

echo == 2. Python packages (pyserial, pyelftools) into .venv
if not exist ".venv\Scripts\python.exe" (
  %PY% -m venv .venv
  if errorlevel 1 ( echo   [FAIL] could not create .venv & goto :end )
)
".venv\Scripts\python.exe" -m pip install -q --upgrade pip >nul 2>&1
".venv\Scripts\python.exe" -m pip install -q -r requirements.txt
if errorlevel 1 ( echo   [FAIL] pip install failed: check the internet connection & goto :end )
echo   [ok] installed into %CD%\.venv

echo == 3. COM ports
".venv\Scripts\python.exe" spi_host.py ports

echo == 4. Pi SPI slave
".venv\Scripts\python.exe" spi_host.py check
if errorlevel 1 (
  echo   [warn] the Pi did not answer ^(not connected or not powered yet^). When it is:  spi_host check
) else (
  echo   [ok] ready. Load a program with:  spi_host load images\step_test_mode0.bin
)
echo.
echo Usage:  spi_host check ^| ports ^| stat ^| time ^| load IMAGE [--mode 0^|1] [--port COMn]   (README.md)

:end
echo.
pause
endlocal
