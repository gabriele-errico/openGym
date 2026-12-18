# openNutrition - one-step setup for Windows (sister app of openGym)
#
# Installs Git and Docker Desktop if they are missing, downloads openNutrition into
# %USERPROFILE%\openNutrition, starts it, loads the starter food list once and opens
# http://localhost:3000. Safe to run again: it then just updates and starts openNutrition.
# Runs next to openGym (http://localhost:8080) without clashing.
#
#   powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/gabriele-errico/openGym/main/install-opennutrition-windows.ps1 | iex"

# Continue, not Stop: Windows PowerShell 5.1 turns redirected stderr of git/docker into errors.
$ErrorActionPreference = 'Continue'
$Repo     = 'https://github.com/DuarteSantos8/openNutrition'
$Dir      = Join-Path $env:USERPROFILE 'openNutrition'
$Url      = 'http://localhost:3000'
$GymUrl   = 'http://localhost:8080'
$ScriptUrl = 'https://raw.githubusercontent.com/gabriele-errico/openGym/main/install-opennutrition-windows.ps1'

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
# Set KEY=value in .env, replacing the line if it is there
function Set-EnvValue($file, $key, $value) {
  $lines = @(Get-Content $file)
  $found = $false
  $lines = $lines | ForEach-Object {
    if ($_ -match "^$key=") { $found = $true; "$key=$value" } else { $_ }
  }
  if (-not $found) { $lines += "$key=$value" }
  Set-Content -Path $file -Value $lines -Encoding ASCII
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

# 4. Download or update openNutrition
if (Test-Path (Join-Path $Dir '.git')) {
  Say "Updating openNutrition in $Dir..."
  git -C $Dir pull --ff-only
} else {
  Say "Downloading openNutrition into $Dir..."
  git clone $Repo $Dir
  if ($LASTEXITCODE -ne 0) { Fail 'Download failed - check the internet connection and run this again.' }
}
Set-Location $Dir

# First run only: .env with a random database password and the openGym link next door
$EnvFile = Join-Path $Dir '.env'
if (-not (Test-Path $EnvFile)) {
  Copy-Item '.env.example' $EnvFile
  $chars = [char[]]'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789'
  $pw = -join (1..32 | ForEach-Object { $chars | Get-Random })
  Set-EnvValue $EnvFile 'POSTGRES_PASSWORD' $pw
  Set-EnvValue $EnvFile 'APP_URL' $Url
  # Seen from inside the app container: localhost there is the container itself.
  Set-EnvValue $EnvFile 'OPENGYM_URL' 'http://host.docker.internal:8080'
  Set-EnvValue $EnvFile 'INTEGRATION_ORIGINS' $GymUrl
}
# Keep a copy of this script next to openNutrition for the desktop shortcut
$Self = Join-Path $Dir 'install-opennutrition-windows.ps1'
if ($PSCommandPath -and ($PSCommandPath -ne $Self)) { Copy-Item $PSCommandPath $Self -Force }
elseif (-not $PSCommandPath) {
  # Run through `irm | iex`: there is no file to copy, so fetch it
  try { Invoke-WebRequest $ScriptUrl -UseBasicParsing -OutFile $Self } catch { Write-Host 'Could not save a copy of this script; the desktop shortcut will not work.' -ForegroundColor Yellow }
}

# 5. Start it (prebuilt images: PostgreSQL + app)
Say 'Starting openNutrition (the first time takes a few minutes)...'
docker compose --profile tools pull
docker compose up -d
if ($LASTEXITCODE -ne 0) { Fail 'docker compose failed - see the messages above.' }

$up = $false
for ($i = 0; $i -lt 90; $i++) {
  try { Invoke-WebRequest "$Url/api/v1/health" -UseBasicParsing -TimeoutSec 3 | Out-Null; $up = $true; break } catch { Start-Sleep -Seconds 2 }
}
if (-not $up) { Fail "openNutrition did not answer on $Url. Check with: cd $Dir; docker compose logs app" }

# 6. Starter food list (USDA foods + supplement labels), once
$Seeded = Join-Path $Dir '.seeded'
if (-not (Test-Path $Seeded)) {
  Say 'Loading the starter food list...'
  docker compose --profile tools run --rm tools npm run db:seed
  if ($LASTEXITCODE -eq 0) { New-Item $Seeded -ItemType File | Out-Null }
  else { Write-Host 'Loading foods failed - the app works anyway; run this script again to retry.' -ForegroundColor Yellow }
}

# 7. Desktop shortcut that starts openNutrition again later
$Lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'openNutrition.lnk'
if (-not (Test-Path $Lnk)) {
  $s = (New-Object -ComObject WScript.Shell).CreateShortcut($Lnk)
  $s.TargetPath = 'powershell.exe'
  $s.Arguments = "-ExecutionPolicy Bypass -File `"$Dir\install-opennutrition-windows.ps1`""
  $s.WorkingDirectory = $Dir
  $s.Save()
}

Say "openNutrition is running: $Url"
Write-Host 'Create the first account: it becomes the admin.'
Write-Host 'Your data lives in the Docker volumes of' $Dir '- back up with: docker compose exec db pg_dump -U opennutrition opennutrition > backup.sql'
Write-Host 'Stop it with: cd' $Dir '; docker compose down'
Start-Process $Url
