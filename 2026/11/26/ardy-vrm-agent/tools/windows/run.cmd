@echo off
rem Starts the app on the desktop (from an interactive scheduled task) with
rem the lab settings as environment variables. Layout under %%ROOT%%: app\,
rem web\, logs\, Seed-san.vrm. The control API listens on 127.0.0.1:18795.
set ROOT=%~dp0..\..
set WEB_DIR=%ROOT%\web\dist
set VRM_PATH=%ROOT%\Seed-san.vrm
set LOG_DIR=%ROOT%\logs
set CONTROL_PORT=18795
set AGENT=0
rem AVATARS: the number in %%ROOT%%\avatars.txt, if there is one.
if exist "%ROOT%\avatars.txt" set /p AVATARS=<"%ROOT%\avatars.txt"
start "" "%ROOT%\app\build\windows\x64\runner\Release\ardy_vrm_agent.exe"
>>"%ROOT%\logs\run.log" echo run=%ERRORLEVEL%
