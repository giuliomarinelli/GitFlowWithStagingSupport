[CmdletBinding()]
param()

$ErrorActionPreference = "Continue"

Write-Host "== PowerShell / Windows PATH ==" -ForegroundColor Cyan
$Commands = @(Get-Command git-flow -All -ErrorAction SilentlyContinue)
if ($Commands.Count -eq 0) {
    Write-Host "Get-Command: nessun git-flow trovato nel PATH PowerShell."
}
else {
    $Commands | Select-Object CommandType, Source | Format-Table -AutoSize
}

Write-Host "`nwhere.exe git-flow:" -ForegroundColor Cyan
& where.exe git-flow 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Host "  nessun risultato"
}

Write-Host "`n== Git for Windows ==" -ForegroundColor Cyan
$Git = Get-Command git -ErrorAction SilentlyContinue
if (-not $Git) {
    Write-Host "git.exe non trovato."
    exit 1
}
Write-Host "git.exe      : $($Git.Source)"
$ExecPath = (& git --exec-path).Trim()
Write-Host "git exec-path: $ExecPath"

$ExecCandidates = @(
    (Join-Path $ExecPath "git-flow.exe"),
    (Join-Path $ExecPath "git-flow")
)
foreach ($Candidate in $ExecCandidates) {
    if (Test-Path $Candidate) {
        Write-Host "git-flow nel git exec-path: $Candidate" -ForegroundColor Green
    }
}

Write-Host "`nVersione risolta da Git:" -ForegroundColor Cyan
& git flow version

Write-Host "`nSe PowerShell e Git Bash risolvono copie diverse, non sostituirle alla cieca." -ForegroundColor Yellow
Write-Host "In Git Bash puoi verificare anche con:"
Write-Host "  type -a git-flow"
Write-Host "  which -a git-flow"
