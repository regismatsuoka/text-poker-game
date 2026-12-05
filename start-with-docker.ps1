Set-StrictMode -Version Latest

$scriptDirectory = Split-Path -Parent $MyInvocation.MyCommand.Definition
Push-Location $scriptDirectory
$exitCode = 0
try {
    docker image inspect text-poker-game *>$null
    if ($LASTEXITCODE -ne 0) {
        Write-Host 'Image "text-poker-game" not found. Building image...'
        & docker build -t text-poker-game .
        if ($LASTEXITCODE -ne 0) {
            Write-Error 'Failed to build Docker image.'
            $exitCode = $LASTEXITCODE
            return
        }
    }

    & docker run -it --name thunder-poker --rm text-poker-game @args
    $exitCode = $LASTEXITCODE
} finally {
    Pop-Location
}

exit $exitCode
