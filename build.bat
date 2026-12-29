@echo off
rem Builds build\WhitePS3Fix.exe. Needs Odin (https://odin-lang.org, dev-2026-12 or newer) and the Visual Studio build tools.
cd /d "%~dp0"
if "%VERSION%"=="" set VERSION=dev
if not exist build mkdir build
odin build src -out:build\WhitePS3Fix.exe -o:speed -vet -strict-style -subsystem:windows -define:VERSION=%VERSION%
