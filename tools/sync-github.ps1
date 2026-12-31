param(
    [switch]$Sync
)

$ErrorActionPreference = "Stop"
$ProjectPath = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$TaskName = "Doom2-GitHub-Sync"
$ExpectedRemote = "https://github.com/nayokofarynight-arch/doom2.git"

function Invoke-Sync {
    Set-Location $ProjectPath
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        Write-Error "Git não foi encontrado."
        exit 1
    }

    $branch = (git branch --show-current).Trim()
    if ($LASTEXITCODE -ne 0 -or $branch -ne "main") {
        Write-Host "Pausado: a pasta não está na branch main."
        exit 1
    }

    $remote = (git remote get-url origin).Trim()
    if ($LASTEXITCODE -ne 0 -or $remote.TrimEnd("/") -ne $ExpectedRemote) {
        Write-Host "Pausado: o remoto origin não corresponde ao repositório esperado."
        exit 1
    }

    $changes = git status --porcelain
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Não foi possível verificar o estado do Git."
        exit 1
    }
    if ($changes) {
        Write-Host "Pausado: existem alterações locais. Elas foram preservadas."
        exit 0
    }

    git fetch origin main
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Falha ao buscar atualizações do GitHub."
        exit 1
    }

    git pull --ff-only origin main
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Pull não realizado. Verifique o estado do repositório."
        exit 1
    }

    Write-Host "Doom2 sincronizado com origin/main."
}

if ($Sync) {
    Invoke-Sync
    exit $LASTEXITCODE
}

Set-Location $ProjectPath
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    throw "Instale o Git for Windows e execute novamente."
}
if (-not (Test-Path (Join-Path $ProjectPath ".git"))) {
    throw "Coloque este arquivo dentro da pasta clonada do repositório doom2."
}
$remote = (git remote get-url origin).Trim()
if ($LASTEXITCODE -ne 0 -or $remote.TrimEnd("/") -ne $ExpectedRemote) {
    throw "Esta não parece ser a pasta local de nayokofarynight-arch/doom2."
}

$scriptPath = Join-Path $ProjectPath "tools\sync-github.ps1"
$quote = [char]34
$taskCommand = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File " + $quote + $scriptPath + $quote + " -Sync"
schtasks.exe /Create /SC MINUTE /MO 5 /TN $TaskName /TR $taskCommand /F
if ($LASTEXITCODE -ne 0) {
    throw "Não foi possível criar a tarefa agendada do Windows."
}

Write-Host "Sincronização automática configurada: verificação a cada 5 minutos."
Write-Host "Para remover a tarefa: schtasks.exe /Delete /TN Doom2-GitHub-Sync /F"
