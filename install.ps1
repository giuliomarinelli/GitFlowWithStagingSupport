[CmdletBinding()]
param(
    [string]$SourcePath = (Join-Path $PSScriptRoot "dist\git-flow.exe"),
    [string]$TargetPath
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$SourcePath = [System.IO.Path]::GetFullPath($SourcePath)
if (-not (Test-Path $SourcePath)) {
    throw "Eseguibile non trovato: $SourcePath. Esegui prima .\build.ps1"
}

function Add-Candidate {
    param([System.Collections.Generic.HashSet[string]]$Set, [string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    try {
        $Full = [System.IO.Path]::GetFullPath($Path.Trim())
        if ((Test-Path $Full) -and ([System.IO.Path]::GetExtension($Full) -ieq ".exe")) {
            [void]$Set.Add($Full)
        }
    }
    catch {}
}

if ([string]::IsNullOrWhiteSpace($TargetPath)) {
    $Candidates = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($Cmd in @(Get-Command git-flow -All -ErrorAction SilentlyContinue)) {
        Add-Candidate $Candidates $Cmd.Source
    }

    foreach ($Line in @(& where.exe git-flow 2>$null)) {
        Add-Candidate $Candidates $Line
    }

    $Git = Get-Command git -ErrorAction SilentlyContinue
    if ($Git) {
        $ExecPath = (& git --exec-path).Trim()
        Add-Candidate $Candidates (Join-Path $ExecPath "git-flow.exe")
    }

    if ($Candidates.Count -eq 0) {
        throw @"
Non ho trovato un git-flow.exe esistente in modo inequivocabile.
Esegui .\diagnose-path.ps1 e poi specifica il target, per esempio:
  .\install.ps1 -TargetPath "C:\percorso\reale\git-flow.exe"
"@
    }

    if ($Candidates.Count -gt 1) {
        $List = ($Candidates | Sort-Object | ForEach-Object { "  $_" }) -join "`n"
        throw @"
Ho trovato piu' copie di git-flow.exe e non scelgo al posto tuo:
$List

Esegui .\diagnose-path.ps1 e poi:
  .\install.ps1 -TargetPath "C:\percorso\scelto\git-flow.exe"
"@
    }

    $TargetPath = @($Candidates)[0]
}

$TargetPath = [System.IO.Path]::GetFullPath($TargetPath)
if (-not (Test-Path $TargetPath)) {
    throw "Target inesistente: $TargetPath. Questo installer sostituisce solo un'installazione esistente."
}

$Timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
$Backup = "$TargetPath.backup-$Timestamp"

Write-Host "Source : $SourcePath" -ForegroundColor Cyan
Write-Host "Target : $TargetPath" -ForegroundColor Cyan
Write-Host "Backup : $Backup" -ForegroundColor Cyan

Copy-Item $TargetPath $Backup -Force

try {
    Copy-Item $SourcePath $TargetPath -Force

    & $TargetPath add preview --help *> $null
    if ($LASTEXITCODE -ne 0) {
        throw "Il nuovo binario non riconosce 'add preview'."
    }

    Write-Host "`nINSTALL OK" -ForegroundColor Green
    Write-Host "Backup conservato in: $Backup"
    Write-Host "`nVerifica finale consigliata in una nuova PowerShell e in Git Bash:"
    Write-Host "  git flow add preview --help"
}
catch {
    Write-Warning "Installazione/verifica fallita. Ripristino il backup..."
    Copy-Item $Backup $TargetPath -Force
    throw
}
