@echo off
rem spi_host.bat - run spi_host.py with the environment made by setup.bat (.venv), else Python 3
rem   spi_host check
rem   spi_host load images\step_test_mode0.bin
setlocal
set "HERE=%~dp0"
if exist "%HERE%.venv\Scripts\python.exe" goto :venv
py -3 --version >nul 2>&1
if not errorlevel 1 goto :launcher
python "%HERE%spi_host.py" %*
exit /b %errorlevel%
:launcher
py -3 "%HERE%spi_host.py" %*
exit /b %errorlevel%
:venv
"%HERE%.venv\Scripts\python.exe" "%HERE%spi_host.py" %*
exit /b %errorlevel%
