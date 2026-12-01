@echo off
rem Builds the app on Windows. Run it from an interactive scheduled task
rem (plugin symlinks are not readable from an ssh session). Layout under
rem %%ROOT%%: app\ (the Flutter app), web\dist\ (the built bridge page), logs\.
rem A short PUB_CACHE of its own: git dependencies (flutter_vrm,
rem flutter_scene) break in the shared cache.
set ROOT=%~dp0..\..
set PUB_CACHE=%USERPROFILE%\work\ardypc
if not exist "%ROOT%\logs" mkdir "%ROOT%\logs"
cd /d "%ROOT%\app"
call flutter pub get > "%ROOT%\logs\build.log" 2>&1
call flutter build windows --release >> "%ROOT%\logs\build.log" 2>&1
>>"%ROOT%\logs\build.log" echo build=%ERRORLEVEL%
