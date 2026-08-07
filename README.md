# git-flow-next + `git flow add preview` — Docker builder

Questo pacchetto compila una versione Windows di `git-flow-next` con la patch
`git flow add preview`, senza installare Go sull'host Windows.

## Requisiti

- Windows + PowerShell
- Docker Desktop avviato (Linux containers)
- accesso a GitHub e Docker Hub durante la build

## Build normale

Il comando piu' semplice e':

```cmd
build.cmd
```

Oppure direttamente da PowerShell:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\build.ps1
```

Lo script:

1. risolve il ref richiesto (`main` di default) nel suo SHA GitHub corrente;
2. legge il `go.mod` di quello SHA immutabile;
3. ricava automaticamente la versione Go richiesta;
4. usa l'immagine Docker ufficiale `golang:<version>` con `GOTOOLCHAIN=local`;
5. scarica esattamente quello SHA di `gittower/git-flow-next`;
6. esegue `git apply --check` e applica la patch;
7. esegue `go mod download`, `go test ./...`, `go vet ./...`;
8. cross-compila per Windows;
9. esporta direttamente su NTFS con BuildKit in `dist\`.

Non rimane alcun container in esecuzione. La build puo' lasciare cache BuildKit,
che e' intenzionale per rendere i build successivi piu' rapidi; lo script non
esegue prune globale per non cancellare cache Docker appartenenti ad altri
progetti.

Output:

```text
dist\git-flow.exe
dist\git-flow.exe.sha256
dist\build-info.txt
```

## Build + installazione automatica

```cmd
build-install.cmd
```

oppure:

```powershell
.\build.ps1 -Install
```

L'installazione viene eseguita solo se esiste una singola copia inequivocabile
di `git-flow.exe`. Prima della sostituzione viene creato un backup timestampato.
Se la verifica post-installazione fallisce, il backup viene ripristinato.

Se hai piu' installazioni:

```powershell
.\diagnose-path.ps1
.\install.ps1 -TargetPath "C:\percorso\esatto\git-flow.exe"
```

## Build di un tag o commit specifico

Default, ultimo `main`:

```powershell
.\build.ps1
```

Tag:

```powershell
.\build.ps1 -GitRef "v1.2.0"
```

SHA:

```powershell
.\build.ps1 -GitRef "0123456789abcdef..."
```

Questo permette due modalita':

- `main`: minimo sforzo cognitivo, prende l'upstream piu' recente;
- tag/SHA: build riproducibile e auditabile.

## Aggiornamenti futuri

Per aggiornare git-flow-next mantenendo il comando custom basta rieseguire:

```powershell
.\build.ps1 -Install
```

Se upstream cambia in modo incompatibile, `git apply --check` fallisce e la
pipeline si ferma prima di test, build e installazione. La patch va quindi
aggiornata consapevolmente.
