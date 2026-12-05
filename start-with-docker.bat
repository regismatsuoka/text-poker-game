@echo off
setlocal
cd /d "%~dp0"

docker image inspect text-poker-game >nul 2>&1
if errorlevel 1 (
    echo Image "text-poker-game" not found. Building image...
    docker build -t text-poker-game .
    if errorlevel 1 (
        echo Error: Failed to build Docker image.
        exit /b %errorlevel%
    )
)

docker run -it --name thunder-poker --rm text-poker-game %*
exit /b %errorlevel%
