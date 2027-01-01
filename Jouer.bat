@echo off
rem Lance Bataille de Guerre 2 (Godot 4.8 installe par winget). Echap ouvre la pause, F1 rappelle les touches.
rem Les options apres le nom passent au jeu : "Jouer.bat --solo --mode=ffa --bots=12", "Jouer.bat --host", "Jouer.bat --join=192.168.1.20".
set GODOT=%LOCALAPPDATA%\Microsoft\WinGet\Packages\GodotEngine.GodotEngine_Microsoft.Winget.Source_8wekyb3d8bbwe\Godot_v4.8-stable_win64.exe
if not exist "%GODOT%" (
    echo Godot introuvable : %GODOT%
    echo Installez-le avec : winget install GodotEngine.GodotEngine
    pause
    exit /b 1
)
rem Deux cartes NVIDIA : le jeu prend la seconde (RTX 5080). Effacer ces deux lignes pour revenir au choix de Godot.
set GPU=
for /f %%n in ('nvidia-smi --query-gpu^=name --format^=csv^,noheader 2^>nul ^| "%SystemRoot%\System32\find.exe" /c "RTX"') do if %%n==2 set GPU=--gpu-index 1
start "" "%GODOT%" --path "%~dp0game" %GPU% -- %*
