[CmdletBinding()]
param(
    [string]$GitRef = "main",
    [ValidateSet("amd64", "arm64", "386")]
    [string]$Arch = "amd64",
    [switch]$Install,
    [string]$TargetPath
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
Push-Location $Root

try {
    Write-Host "== git-flow-next preview builder ==" -ForegroundColor Cyan

    $Docker = Get-Command docker -ErrorAction SilentlyContinue
    if (-not $Docker) {
        throw "Docker CLI non trovato. Installa/avvia Docker Desktop e riprova."
    }

    & docker version --format '{{.Server.Version}}' *> $null
    if ($LASTEXITCODE -ne 0) {
        throw "Docker e' installato ma il daemon non risponde. Avvia Docker Desktop e riprova."
    }

    # Resolve the requested branch/tag to an immutable SHA first. This prevents
    # Docker cache from accidentally freezing an old `main` checkout forever.
    $EncodedRef = [uri]::EscapeDataString($GitRef)
    $CommitApi = "https://api.github.com/repos/gittower/git-flow-next/commits/$EncodedRef"
    Write-Host "Risolvo upstream '$GitRef'..."
    $Commit = Invoke-RestMethod -Uri $CommitApi -Headers @{ "User-Agent" = "git-flow-preview-builder" }
    $ResolvedSha = [string]$Commit.sha
    if ([string]::IsNullOrWhiteSpace($ResolvedSha)) {
        throw "GitHub non ha restituito uno SHA per '$GitRef'."
    }

    # Resolve the exact Go toolchain requested by that immutable source commit.
    # Prefer an explicit toolchain directive when present, otherwise use `go`.
    $GoModUrl = "https://raw.githubusercontent.com/gittower/git-flow-next/$ResolvedSha/go.mod"
    Write-Host "Leggo la versione Go richiesta dal commit $ResolvedSha..."
    $GoMod = (Invoke-WebRequest -UseBasicParsing -Uri $GoModUrl).Content

    $ToolchainMatch = [regex]::Match($GoMod, '(?m)^toolchain\s+go([0-9]+\.[0-9]+(?:\.[0-9]+)?)\s*$')
    $GoMatch = [regex]::Match($GoMod, '(?m)^go\s+([0-9]+\.[0-9]+(?:\.[0-9]+)?)\s*$')

    if ($ToolchainMatch.Success) {
        $GoVersion = $ToolchainMatch.Groups[1].Value
    }
    elseif ($GoMatch.Success) {
        $GoVersion = $GoMatch.Groups[1].Value
    }
    else {
        throw "Impossibile determinare la versione Go dal go.mod upstream."
    }

    Write-Host "Ref richiesto: $GitRef" -ForegroundColor Green
    Write-Host "Commit       : $ResolvedSha" -ForegroundColor Green
    Write-Host "Go esatto    : $GoVersion" -ForegroundColor Green
    Write-Host "Target       : windows/$Arch" -ForegroundColor Green

    if (Test-Path "dist") {
        Remove-Item "dist" -Recurse -Force
    }

    # --output uses BuildKit's local exporter: the artifact goes directly from
    # the build stage to .\dist on NTFS. docker build does not leave a running
    # container behind and we intentionally do not tag/store a runtime image.
    $BuildArgs = @(
        "build",
        "--pull",
        "--progress=plain",
        "--target", "artifact",
        "--build-arg", "GO_VERSION=$GoVersion",
        "--build-arg", "GIT_REF=$ResolvedSha",
        "--build-arg", "REQUESTED_REF=$GitRef",
        "--build-arg", "TARGET_GOOS=windows",
        "--build-arg", "TARGET_GOARCH=$Arch",
        "--output", "type=local,dest=dist",
        "."
    )

    Write-Host "`nBuild, test e cross-compilazione in Docker..." -ForegroundColor Cyan
    & docker @BuildArgs
    if ($LASTEXITCODE -ne 0) {
        throw "Docker build fallita. Nessun eseguibile viene installato."
    }

    $Exe = Join-Path $Root "dist\git-flow.exe"
    $Info = Join-Path $Root "dist\build-info.txt"
    if (-not (Test-Path $Exe)) {
        throw "Build completata ma dist\git-flow.exe non e' stato esportato."
    }
    if (-not (Test-Path $Info)) {
        throw "Build completata ma build-info.txt non e' stato esportato."
    }

    $Hash = (Get-FileHash -Algorithm SHA256 $Exe).Hash.ToLowerInvariant()
    Write-Host "`nBUILD OK" -ForegroundColor Green
    Write-Host "Eseguibile : $Exe"
    Write-Host "SHA-256    : $Hash"
    Write-Host "`nProvenienza:" -ForegroundColor Cyan
    Get-Content $Info | ForEach-Object { Write-Host "  $_" }

    if ($Install) {
        Write-Host "`nInstallazione richiesta..." -ForegroundColor Cyan
        $Installer = Join-Path $Root "install.ps1"
        if ($TargetPath) {
            & $Installer -SourcePath $Exe -TargetPath $TargetPath
        }
        else {
            & $Installer -SourcePath $Exe
        }
    }
    else {
        Write-Host "`nNessuna installazione automatica eseguita." -ForegroundColor Yellow
        Write-Host "Per vedere dove Git Flow e' installato: .\diagnose-path.ps1"
        Write-Host "Per installare con backup automatico: .\install.ps1"
        Write-Host "Oppure in un solo comando la prossima volta: .\build.ps1 -Install"
    }
}
finally {
    Pop-Location
}
