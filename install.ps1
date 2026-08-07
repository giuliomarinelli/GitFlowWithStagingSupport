[CmdletBinding()]
param(
    [string]$SourcePath,
    [string]$TargetPath,
    [switch]$Elevated,
    [string]$LogPath
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

function Get-FullPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    return [System.IO.Path]::GetFullPath($Path)
}

function Test-IsAdministrator {
    $Identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $Principal = New-Object Security.Principal.WindowsPrincipal($Identity)
    return $Principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Resolve-SourcePath {
    param([string]$RequestedPath)

    if (-not [string]::IsNullOrWhiteSpace($RequestedPath)) {
        $Resolved = Get-FullPath $RequestedPath
        if (-not (Test-Path $Resolved -PathType Leaf)) {
            throw "Eseguibile nuovo non trovato: $Resolved"
        }
        return $Resolved
    }

    $Candidates = New-Object System.Collections.Generic.List[string]
    $Candidates.Add((Join-Path $PSScriptRoot "dist\git-flow.exe"))

    $Parent = Split-Path -Parent $PSScriptRoot
    if (-not [string]::IsNullOrWhiteSpace($Parent)) {
        $Candidates.Add((Join-Path $Parent "dist\git-flow.exe"))
    }

    $Candidates.Add((Join-Path (Get-Location).Path "dist\git-flow.exe"))

    foreach ($Candidate in $Candidates) {
        $Full = Get-FullPath $Candidate
        if (Test-Path $Full -PathType Leaf) {
            return $Full
        }
    }

    throw @"
Non trovo dist\git-flow.exe.
Esegui prima la build oppure specifica esplicitamente:
  .\install-git-flow-v2.ps1 -SourcePath "C:\percorso\dist\git-flow.exe"
"@
}

function Get-DefaultTargetPath {
    $Git = Get-Command git.exe -ErrorAction SilentlyContinue
    if (-not $Git) {
        $Git = Get-Command git -ErrorAction SilentlyContinue
    }

    if ($Git -and $Git.Source) {
        $GitExe = Get-FullPath $Git.Source
        $GitCommandDirectory = Split-Path -Parent $GitExe
        $GitRoot = Split-Path -Parent $GitCommandDirectory
        $UsrBin = Join-Path $GitRoot "usr\bin"

        if (Test-Path $UsrBin -PathType Container) {
            return Join-Path $UsrBin "git-flow.exe"
        }
    }

    $FallbackDirectory = "C:\Program Files\Git\usr\bin"
    if (Test-Path $FallbackDirectory -PathType Container) {
        return Join-Path $FallbackDirectory "git-flow.exe"
    }

    throw @"
Non riesco a determinare automaticamente la directory di Git for Windows.
Specifica il target esplicitamente, per esempio:
  .\install-git-flow-v2.ps1 -TargetPath "C:\Program Files\Git\usr\bin\git-flow.exe"
"@
}

function Test-NeedsElevation {
    param([Parameter(Mandatory = $true)][string]$Path)

    $Roots = @($env:ProgramFiles, ${env:ProgramFiles(x86)}) |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        ForEach-Object { Get-FullPath $_ }

    foreach ($Root in $Roots) {
        if ($Path.StartsWith($Root, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }

    return $false
}

function Quote-ProcessArgument {
    param([Parameter(Mandatory = $true)][string]$Value)

    if ($Value.Contains('"')) {
        throw "Percorso non supportato per l'auto-elevazione (contiene virgolette): $Value"
    }

    return '"' + $Value + '"'
}

function Get-BackupPath {
    param(
        [Parameter(Mandatory = $true)][string]$OriginalPath,
        [Parameter(Mandatory = $true)][string]$Timestamp
    )

    $Candidate = "$OriginalPath.$Timestamp.bak"
    $Index = 1

    while (Test-Path $Candidate) {
        $Candidate = "$OriginalPath.$Timestamp.$Index.bak"
        $Index++
    }

    return $Candidate
}

function Restore-Backups {
    param([Parameter(Mandatory = $true)][System.Collections.ArrayList]$Backups)

    for ($Index = $Backups.Count - 1; $Index -ge 0; $Index--) {
        $Entry = $Backups[$Index]
        $Original = [string]$Entry.Original
        $Backup = [string]$Entry.Backup

        if (Test-Path $Backup -PathType Leaf) {
            if (Test-Path $Original -PathType Leaf) {
                Remove-Item $Original -Force
            }

            Move-Item $Backup $Original -Force
            Write-Host "Ripristinato: $Original" -ForegroundColor Yellow
        }
    }
}

function Invoke-GitFlowInstall {
    param(
        [Parameter(Mandatory = $true)][string]$ResolvedSource,
        [Parameter(Mandatory = $true)][string]$ResolvedTarget
    )

    $TargetDirectory = Split-Path -Parent $ResolvedTarget

    Write-Host "`n== Installazione git-flow-next con staging support ==" -ForegroundColor Cyan
    Write-Host "Source : $ResolvedSource"
    Write-Host "Target : $ResolvedTarget"

    if (-not (Test-Path $TargetDirectory -PathType Container)) {
        throw "La directory target non esiste: $TargetDirectory"
    }

    if ($ResolvedSource -ieq $ResolvedTarget) {
        throw "Source e target coincidono: $ResolvedTarget"
    }

    # Backup only actual Git Flow launchers in Git for Windows' target directory.
    # If none exist, a fresh install is valid and continues normally.
    $ExistingPaths = New-Object System.Collections.Generic.List[string]
    foreach ($Name in @("git-flow", "git-flow.exe", "git-flow.cmd", "git-flow.bat")) {
        $Candidate = Join-Path $TargetDirectory $Name
        if ((Test-Path $Candidate -PathType Leaf) -and ($Candidate -ine $ResolvedSource)) {
            $ExistingPaths.Add((Get-FullPath $Candidate))
        }
    }

    $Timestamp = Get-Date -Format "yyyyMMdd-HHmmssfff"
    $Backups = New-Object System.Collections.ArrayList
    $InstalledNewBinary = $false

    try {
        if ($ExistingPaths.Count -eq 0) {
            Write-Host "`nNessun Git Flow precedente trovato: procedo senza rinominare nulla." -ForegroundColor Yellow
        }
        else {
            Write-Host "`nGit Flow precedente trovato. Creo backup:" -ForegroundColor Cyan

            foreach ($OldPath in $ExistingPaths) {
                $BackupPath = Get-BackupPath -OriginalPath $OldPath -Timestamp $Timestamp
                Write-Host "  $OldPath"
                Write-Host "    -> $BackupPath" -ForegroundColor DarkGray
                Move-Item $OldPath $BackupPath -Force

                [void]$Backups.Add([pscustomobject]@{
                    Original = $OldPath
                    Backup   = $BackupPath
                })
            }
        }

        Write-Host "`nCopio il nuovo eseguibile..." -ForegroundColor Cyan
        Copy-Item $ResolvedSource $ResolvedTarget -Force
        $InstalledNewBinary = $true

        if (-not (Test-Path $ResolvedTarget -PathType Leaf)) {
            throw "La copia del nuovo git-flow.exe non risulta presente nel target."
        }

        Write-Host "Verifico direttamente il nuovo eseguibile installato..." -ForegroundColor Cyan
        & $ResolvedTarget add preview --help *> $null
        if ($LASTEXITCODE -ne 0) {
            throw "Il binario installato non riconosce 'add preview'."
        }

        Write-Host "`nINSTALL OK" -ForegroundColor Green
        Write-Host "Nuovo Git Flow: $ResolvedTarget"

        if ($Backups.Count -gt 0) {
            Write-Host "`nBackup conservati:" -ForegroundColor Cyan
            foreach ($Entry in $Backups) {
                Write-Host "  $($Entry.Backup)"
            }
        }
        else {
            Write-Host "Nessun backup creato: non esisteva un Git Flow precedente."
        }

        Write-Host "`nVersione del binario installato:" -ForegroundColor Cyan
        & $ResolvedTarget version

        # This is intentionally a secondary diagnostic. A PATH shadow outside
        # Git's target directory must not roll back an otherwise valid install.
        Write-Host "`nVerifico anche il dispatch 'git flow'..." -ForegroundColor Cyan
        & git flow add preview --help *> $null
        if ($LASTEXITCODE -eq 0) {
            Write-Host "git flow add preview: OK" -ForegroundColor Green
            & git flow version
        }
        else {
            Write-Warning "Il binario e' installato correttamente, ma 'git flow' viene ancora risolto altrove o non lo vede."
            Write-Host "Risoluzione Windows corrente:" -ForegroundColor Yellow
            try {
                & where.exe git-flow
            }
            catch {
                Write-Host "  where.exe non ha trovato git-flow."
            }
            Write-Host "Chiudi e riapri il terminale; in Git Bash puoi anche eseguire: hash -r" -ForegroundColor Yellow
        }
    }
    catch {
        $Failure = $_
        Write-Warning "Installazione/verifica diretta fallita. Eseguo rollback..."

        if ($InstalledNewBinary -and (Test-Path $ResolvedTarget -PathType Leaf)) {
            Remove-Item $ResolvedTarget -Force
        }

        Restore-Backups -Backups $Backups
        throw $Failure
    }
}

$ResolvedSource = Resolve-SourcePath -RequestedPath $SourcePath

Write-Host "Verifico il nuovo binario prima di toccare l'installazione corrente..." -ForegroundColor Cyan
& $ResolvedSource add preview --help *> $null
if ($LASTEXITCODE -ne 0) {
    throw "Il nuovo binario non riconosce 'add preview'. Installazione annullata."
}

if ([string]::IsNullOrWhiteSpace($TargetPath)) {
    $TargetPath = Get-DefaultTargetPath
}

$ResolvedTarget = Get-FullPath $TargetPath

if ((Test-NeedsElevation -Path $ResolvedTarget) -and -not (Test-IsAdministrator)) {
    if ($Elevated) {
        throw "Lo script risulta marcato come elevato, ma non dispone dei privilegi amministrativi richiesti."
    }

    Write-Host "La destinazione e' sotto Program Files: richiedo privilegi amministrativi..." -ForegroundColor Yellow

    $Shell = Get-Command pwsh.exe -ErrorAction SilentlyContinue
    if (-not $Shell) {
        $Shell = Get-Command powershell.exe -ErrorAction Stop
    }

    $ElevationLog = Join-Path $env:TEMP ("git-flow-install-" + [Guid]::NewGuid().ToString("N") + ".log")

    $ArgumentString = @(
        "-NoProfile"
        "-ExecutionPolicy Bypass"
        "-File $(Quote-ProcessArgument $PSCommandPath)"
        "-SourcePath $(Quote-ProcessArgument $ResolvedSource)"
        "-TargetPath $(Quote-ProcessArgument $ResolvedTarget)"
        "-Elevated"
        "-LogPath $(Quote-ProcessArgument $ElevationLog)"
    ) -join " "

    $Process = Start-Process `
        -FilePath $Shell.Source `
        -Verb RunAs `
        -ArgumentList $ArgumentString `
        -Wait `
        -PassThru

    if (Test-Path $ElevationLog -PathType Leaf) {
        Write-Host "`n== Output installazione elevata ==" -ForegroundColor Cyan
        Get-Content $ElevationLog
    }

    if ($Process.ExitCode -ne 0) {
        throw "L'installazione elevata e' terminata con codice $($Process.ExitCode). Vedi l'output sopra."
    }

    if (Test-Path $ElevationLog -PathType Leaf) {
        Remove-Item $ElevationLog -Force -ErrorAction SilentlyContinue
    }

    return
}

$TranscriptStarted = $false
try {
    if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
        Start-Transcript -Path $LogPath -Force | Out-Null
        $TranscriptStarted = $true
    }

    Invoke-GitFlowInstall -ResolvedSource $ResolvedSource -ResolvedTarget $ResolvedTarget
}
catch {
    Write-Error $_ -ErrorAction Continue
    if ($Elevated) {
        exit 1
    }
    throw
}
finally {
    if ($TranscriptStarted) {
        try {
            Stop-Transcript | Out-Null
        }
        catch {
        }
    }
}

if ($Elevated) {
    exit 0
}
