# openGym - one-step setup for Windows
#
# Installs Git and Docker Desktop if they are missing, downloads openGym into
# %USERPROFILE%\openGym, starts it and opens http://localhost:8080.
# Safe to run again: it then just updates and starts openGym.
#
#   powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/gabriele-errico/openGym/main/install-windows.ps1 | iex"

# Continue, not Stop: Windows PowerShell 5.1 turns redirected stderr of git/docker into errors.
$ErrorActionPreference = 'Continue'
$Repo = 'https://github.com/gabriele-errico/openGym'
$Dir  = Join-Path $env:USERPROFILE 'openGym'
$Url  = 'http://localhost:8080'

function Say($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Fail($msg) { Write-Host "`n$msg" -ForegroundColor Red; Read-Host 'Press Enter to close'; exit 1 }
function Refresh-Path {
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
              [Environment]::GetEnvironmentVariable('Path', 'User')
}
function Docker-Up { try { docker info *> $null; return ($LASTEXITCODE -eq 0) } catch { return $false } }
function Have($cmd) { [bool](Get-Command $cmd -ErrorAction SilentlyContinue) }
function Winget-Install($id) {
  if (-not (Have 'winget')) { Fail "winget is missing. Install 'App Installer' from the Microsoft Store, then run this again." }
  winget install --id $id -e --accept-package-agreements --accept-source-agreements
  Refresh-Path
}

# 1. Git
if (-not (Have 'git')) {
  Say 'Installing Git...'
  Winget-Install 'Git.Git'
  if (-not (Have 'git')) { Fail 'Git was installed but is not on PATH yet. Close this window and run the command again.' }
}

# 2. Docker Desktop
$DockerExe = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
if (-not (Test-Path $DockerExe)) {
  Say 'Installing Docker Desktop (Windows will ask for permission)...'
  Winget-Install 'Docker.DockerDesktop'
  Write-Host ''
  Write-Host 'Docker Desktop is installed. Restart the PC, then run the same command again.' -ForegroundColor Yellow
  Write-Host '(On first start Docker Desktop asks you to accept its terms - accept, you can skip the sign-in.)' -ForegroundColor Yellow
  Read-Host 'Press Enter to close'
  exit 0
}

# 3. Start Docker and wait until it answers
Refresh-Path
$env:Path += ';' + (Join-Path $env:ProgramFiles 'Docker\Docker\resources\bin')
if (-not (Docker-Up)) {
  Say 'Starting Docker Desktop...'
  Start-Process $DockerExe
  $ok = $false
  for ($i = 0; $i -lt 90; $i++) {
    Start-Sleep -Seconds 2
    if (Docker-Up) { $ok = $true; break }
  }
  if (-not $ok) { Fail 'Docker did not start. Open Docker Desktop, accept its terms if asked, wait until it says "Engine running", then run this again.' }
}

# 4. Download or update openGym
if (Test-Path (Join-Path $Dir '.git')) {
  Say "Updating openGym in $Dir..."
  git -C $Dir pull --ff-only
} else {
  Say "Downloading openGym into $Dir..."
  git clone $Repo $Dir
  if ($LASTEXITCODE -ne 0) { Fail 'Download failed - check the internet connection and run this again.' }
}
Set-Location $Dir
if (-not (Test-Path '.env')) { Copy-Item '.env.example' '.env' }
# Keep a copy of this script next to openGym for the desktop shortcut
$Self = Join-Path $Dir 'install-windows.ps1'
if ($PSCommandPath -and ($PSCommandPath -ne $Self)) { Copy-Item $PSCommandPath $Self -Force }

# 5. Start it (the first run downloads ~140 MB of exercise media)
Say 'Starting openGym (the first time takes a few minutes)...'
docker compose pull
docker compose up -d
if ($LASTEXITCODE -ne 0) { Fail 'docker compose failed - see the messages above.' }

$up = $false
for ($i = 0; $i -lt 90; $i++) {
  try { Invoke-WebRequest "$Url/api/health" -UseBasicParsing -TimeoutSec 3 | Out-Null; $up = $true; break } catch { Start-Sleep -Seconds 2 }
}
if (-not $up) { Fail "openGym did not answer on $Url. Check with: cd $Dir; docker compose logs" }

# 6. Desktop shortcut that starts openGym again later
$Lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'openGym.lnk'
if (-not (Test-Path $Lnk)) {
  $s = (New-Object -ComObject WScript.Shell).CreateShortcut($Lnk)
  $s.TargetPath = 'powershell.exe'
  $s.Arguments = "-ExecutionPolicy Bypass -File `"$Dir\install-windows.ps1`""
  $s.WorkingDirectory = $Dir
  $s.Save()
}

Say "openGym is running: $Url"
Write-Host 'Your data lives in' (Join-Path $Dir 'data') '- back up that folder.'
Write-Host 'Stop it with: cd' $Dir '; docker compose down'
Start-Process $Url
