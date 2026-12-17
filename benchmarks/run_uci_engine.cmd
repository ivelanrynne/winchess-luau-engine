@echo off
setlocal
cd /d "%~dp0.."
where lune >nul 2>&1
if %errorlevel%==0 (
    lune run src/Adapters/Lune/uci.luau %*
) else (
    "%LOCALAPPDATA%\Microsoft\WinGet\Packages\Lune.Lune_Microsoft.Winget.Source_8wekyb3d8bbwe\lune.exe" run src/Adapters/Lune/uci.luau %*
)
