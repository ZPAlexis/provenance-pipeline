# What the Windows launchers do (Stage 5a): each .bat in the folder above runs one action of this, in its window.
#   start      Docker Desktop started if it isn't, the newest 1.x fetched when online, the app and its database
#              started, the browser opened.
#   stop       a backup of the record, then the app and its database stopped. Nothing is removed.
#   connect    started if it isn't, then Claude Desktop opens the extension, to install.
#   uninstall  after a typed word: a last backup, then the app, the record and the images removed; the backups kept
#              unless you say otherwise.
# Written for Windows PowerShell 5.1, which every Windows 10 and 11 has. Plain ASCII: it reads a file without a BOM
# in the system's code page.
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("start", "stop", "connect", "uninstall")]
    [string] $Action
)

$Release = Split-Path -Parent $PSScriptRoot
$Port = if ($env:PROVENANCE_PIPELINE_PORT) { $env:PROVENANCE_PIPELINE_PORT } else { "3300" }
$Url = "http://localhost:$Port"
# Beside the release's folder, never inside it: deleting that folder keeps them.
if (-not $env:PROVENANCE_PIPELINE_BACKUPS) {
    $env:PROVENANCE_PIPELINE_BACKUPS = Join-Path $env:USERPROFILE "Provenance Pipeline Backups"
}
$Backups = $env:PROVENANCE_PIPELINE_BACKUPS
$Extension = Join-Path $Release "Provenance Pipeline.mcpb"
$Container = "provenance-pipeline"
$SourceLabel = "org.opencontainers.image.source=https://github.com/ZPAlexis/provenance-pipeline"
$Compose = @("compose", "--project-directory", $Release, "-f", (Join-Path $Release "compose.yaml"))

function Say([string] $Line = "") { Write-Host $Line }
function Stop-Here([string] $Line) { Say; Say $Line; exit 1 }
function Ask([string] $Question) { return (Read-Host $Question).Trim() }

# Windows marks a file downloaded from the web, and asks before running one. This one ran, so the others needn't ask.
Get-ChildItem -LiteralPath $Release -Recurse -File | Unblock-File -ErrorAction SilentlyContinue

function Find-Docker {
    $command = Get-Command docker.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    $installed = Join-Path $env:ProgramFiles "Docker\Docker\resources\bin\docker.exe"
    if (Test-Path -LiteralPath $installed) { return $installed }
    return $null
}

$Docker = Find-Docker
if (-not $Docker) {
    Stop-Here "Docker Desktop isn't installed. Install it (https://www.docker.com/products/docker-desktop/), open it once, then try again."
}
$env:PATH = (Split-Path -Parent $Docker) + ";" + $env:PATH # Docker's own helpers sit beside it

function Test-DockerRunning {
    & $Docker info *> $null
    return ($LASTEXITCODE -eq 0)
}

function Test-Running {
    $state = & $Docker inspect --format "{{.State.Running}}" $Container 2> $null
    return ($LASTEXITCODE -eq 0 -and "$state".Trim() -eq "true")
}

function Start-DockerDesktop {
    if (Test-DockerRunning) { return }
    Say "Starting Docker Desktop..."
    $app = Join-Path $env:ProgramFiles "Docker\Docker\Docker Desktop.exe"
    if (-not (Test-Path -LiteralPath $app)) {
        Stop-Here "Docker Desktop couldn't be opened. Open it yourself, wait until it says it is running, then try again."
    }
    Start-Process -FilePath $app
    for ($tries = 0; $tries -lt 90; $tries++) {
        Start-Sleep -Seconds 2
        if (Test-DockerRunning) { return }
    }
    Stop-Here "Docker Desktop didn't start within three minutes. Open it, wait until it says it is running, then try again."
}

function Start-App {
    [System.IO.Directory]::CreateDirectory($Backups) | Out-Null
    $key = Join-Path $Release "api-key.txt"
    if (-not (Test-Path -LiteralPath $key)) { [System.IO.File]::WriteAllText($key, "") }
    # The backups folder, kept in the release's .env too, so the guide's restore command finds it.
    $settings = Join-Path $Release ".env"
    if (-not (Select-String -LiteralPath $settings -Pattern "^PROVENANCE_PIPELINE_BACKUPS=" -Quiet -ErrorAction SilentlyContinue)) {
        [System.IO.File]::AppendAllText($settings, "PROVENANCE_PIPELINE_BACKUPS='$Backups'`n")
    }
    Say "Fetching the newest version (skipped when offline)..."
    & $Docker @Compose pull --ignore-pull-failures
    foreach ($image in @(& $Docker @Compose config --images 2> $null)) {
        & $Docker image inspect $image *> $null
        if ($LASTEXITCODE -ne 0) {
            Stop-Here "Couldn't download Provenance Pipeline (about 500 MB the first time). Check this computer's internet connection, then try again."
        }
    }
    Say "Starting Provenance Pipeline (the first start takes a little longer)..."
    & $Docker @Compose up --detach --wait --wait-timeout 300
    if ($LASTEXITCODE -ne 0) {
        & $Docker @Compose logs --tail 30 app
        Stop-Here "Provenance Pipeline didn't start: the lines above say why. Try again, or see the guide."
    }
    # Earlier versions an update left behind: never one in use, never another app's.
    & $Docker image prune --force --filter "label=$SourceLabel" *> $null
}

function Backup-Record {
    Say "Backing up your record..."
    # Given no input: it would take what the user types next, meant for the question after it.
    $null | & $Docker @Compose exec -T app bin/rails db:backup *> $null
    if ($LASTEXITCODE -ne 0) { return $false }
    Say "Backed up to $Backups"
    return $true
}

switch ($Action) {
    "start" {
        Start-DockerDesktop
        Start-App
        Say
        Say "Provenance Pipeline is running: $Url"
        if (-not $env:PROVENANCE_PIPELINE_NO_BROWSER) { Start-Process $Url } # a check sets it
        if (Get-Process -Name "claude" -ErrorAction SilentlyContinue) {
            Say "Claude Desktop is open: quit it (from the tray too) and open it again, or turn the Provenance Pipeline extension off and on in its Extensions settings, so its tools connect."
        }
        Say "You can close this window. Stop Provenance Pipeline stops it."
    }

    "stop" {
        if (-not (Test-DockerRunning)) {
            Say "Docker Desktop isn't running, so Provenance Pipeline is already stopped."
            exit 0
        }
        if ((Test-Running) -and -not (Backup-Record)) {
            Say "The backup didn't work. Stopping anyway: your record is kept."
        }
        & $Docker @Compose stop
        Say
        Say "Stopped. Your record is kept: Start Provenance Pipeline brings it back."
    }

    "connect" {
        Start-DockerDesktop
        if (-not (Test-Running)) { Start-App }
        Say
        Say "Claude Desktop opens the extension: click Install."
        try {
            Start-Process -FilePath $Extension -ErrorAction Stop
        } catch {
            Start-Process explorer.exe -ArgumentList "/select,`"$Extension`""
            Stop-Here "Claude Desktop couldn't open it by itself. In Claude Desktop's Settings, open Extensions (under Desktop app), click Install Extension, and pick ""Provenance Pipeline.mcpb"" in the folder just opened."
        }
    }

    "uninstall" {
        Say "This removes Provenance Pipeline from this computer, and your record with it."
        Say "A last backup is made first. Your backups are kept unless you say otherwise at the end."
        if ((Ask "Type remove to go on, anything else to stop") -ne "remove") { Say "Nothing was removed."; exit 0 }
        Start-DockerDesktop
        & $Docker volume inspect provenance-pipeline_db *> $null
        if ($LASTEXITCODE -eq 0) {
            if (-not (Test-Running)) { & $Docker @Compose up --detach --wait --wait-timeout 300 *> $null }
            if (-not (Backup-Record)) {
                if ((Ask "The last backup didn't work. Type remove again to remove it all the same") -ne "remove") {
                    Say "Nothing was removed."
                    exit 0
                }
            }
        }
        Say "Removing the app, your record and its images..."
        & $Docker @Compose down --volumes --remove-orphans
        $images = @(& $Docker image ls --quiet --filter "label=$SourceLabel" | Sort-Object -Unique)
        if ($images.Count -gt 0) { & $Docker image rm --force @images *> $null }
        & $Docker image rm postgres:16 *> $null # kept if another container uses it

        Say
        $dumps = @(Get-ChildItem -LiteralPath $Backups -Filter "*.dump" -File -ErrorAction SilentlyContinue)
        if ($dumps.Count -gt 0) {
            Say "Your backups are in: $Backups"
            Say "They are the only copy of your record now. The guide says how to restore one."
            if ((Ask "Type delete to delete them too, anything else to keep them") -eq "delete") {
                $dumps | Remove-Item -Force
                if (-not (Get-ChildItem -LiteralPath $Backups -Force -ErrorAction SilentlyContinue)) {
                    Remove-Item -LiteralPath $Backups -Force -ErrorAction SilentlyContinue
                }
                Say "Deleted."
            } else {
                Say "Kept."
            }
        }
        Say
        Say "Provenance Pipeline is removed. What is left:"
        Say "- this folder: delete it yourself"
        Say "- the extension in Claude Desktop, if you installed it: in its Settings, Extensions (under Desktop app), Provenance Pipeline > Uninstall"
        Say "- Docker Desktop: uninstall it like any app if you no longer need it"
    }
}
