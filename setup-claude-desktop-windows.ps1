# openGym in Claude Desktop - one-step setup for Windows
#
# Lets Claude Desktop read your openGym data (workouts, routines, 1RM, body weight,
# muscle balance) through the MCP server in openGym\mcp. Uses your Claude plan,
# no API key. Installs Node.js if missing, installs the MCP server's packages and
# adds "opengym" to Claude Desktop's config, keeping any servers already there.
# Needs openGym installed by install-windows.ps1 (in %USERPROFILE%\openGym).
# Safe to run again.
#
#   powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/gabriele-errico/openGym/main/setup-claude-desktop-windows.ps1 | iex"

$ErrorActionPreference = 'Continue'
$Dir  = Join-Path $env:USERPROFILE 'openGym'
$Data = Join-Path $Dir 'data'
$Mcp  = Join-Path $Dir 'mcp'

function Say($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Fail($msg) { Write-Host "`n$msg" -ForegroundColor Red; Read-Host 'Press Enter to close'; exit 1 }
function Refresh-Path {
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
              [Environment]::GetEnvironmentVariable('Path', 'User')
}
function Have($cmd) { [bool](Get-Command $cmd -ErrorAction SilentlyContinue) }

# 1. openGym must be there, with data
if (-not (Test-Path (Join-Path $Mcp 'src\index.js'))) { Fail "openGym not found in $Dir. Install it first with install-windows.ps1." }
$DbFile = Join-Path $Data 'db.json'
if (-not (Test-Path $DbFile)) { Fail "No openGym data in $Data yet. Start openGym, sign in with your passkey, then run this again." }
if (Test-Path (Join-Path $Dir '.git')) {
  Say 'Updating openGym...'
  git -C $Dir pull --ff-only
}

# 2. Node.js
if (-not (Have 'node')) {
  Say 'Installing Node.js (Windows will ask for permission)...'
  if (-not (Have 'winget')) { Fail "winget is missing. Install 'App Installer' from the Microsoft Store, then run this again." }
  winget install --id OpenJS.NodeJS.LTS -e --accept-package-agreements --accept-source-agreements
  Refresh-Path
  if (-not (Have 'node')) { Fail 'Node.js was installed but is not on PATH yet. Close this window and run the command again.' }
}
$Node = (Get-Command node).Source

# 3. The MCP server's packages
Say 'Installing the openGym MCP server...'
Push-Location $Mcp
npm install --omit=dev --no-audit --no-fund
$ok = ($LASTEXITCODE -eq 0)
Pop-Location
if (-not $ok) { Fail 'npm install failed - see the messages above.' }

# 4. Which profile
$db = Get-Content $DbFile -Raw | ConvertFrom-Json
$users = @($db.users)
if ($users.Count -eq 0) { Fail 'openGym has no profile yet. Open http://localhost:8080, create your profile with a passkey, then run this again.' }
$Uid = $users[0].id
if ($users.Count -gt 1) {
  Write-Host "`nopenGym has several profiles:"
  for ($i = 0; $i -lt $users.Count; $i++) { Write-Host "  $($i + 1). $($users[$i].name) ($($users[$i].id))" }
  $n = [int](Read-Host 'Which one is yours? (number)')
  if ($n -lt 1 -or $n -gt $users.Count) { Fail 'No such profile.' }
  $Uid = $users[$n - 1].id
}

# 5. Claude Desktop config (normal installer and Microsoft Store version)
$Configs = @(Join-Path $env:APPDATA 'Claude\claude_desktop_config.json')
Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Packages') -Directory -Filter 'Claude_*' -ErrorAction SilentlyContinue | ForEach-Object {
  $Configs += Join-Path $_.FullName 'LocalCache\Roaming\Claude\claude_desktop_config.json'
}
$found = @($Configs | Where-Object { Test-Path (Split-Path $_) })
if ($found.Count -eq 0) { Fail 'Claude Desktop not found. Install it from https://claude.ai/download, open it once, then run this again.' }

$Server = [pscustomobject]@{
  command = $Node
  args    = @((Join-Path $Mcp 'src\index.js'))
  env     = [pscustomobject]@{ OPENGYM_DATA = $Data; OPENGYM_UID = $Uid }
}
$Utf8 = New-Object System.Text.UTF8Encoding($false)   # Claude Desktop does not want a BOM
foreach ($cfg in $found) {
  Say "Adding openGym to $cfg"
  if (Test-Path $cfg) {
    Copy-Item $cfg "$cfg.bak" -Force
    $raw = [IO.File]::ReadAllText($cfg)
    try { $json = if ($raw.Trim()) { $raw | ConvertFrom-Json } else { [pscustomobject]@{} } }
    catch { Fail "Could not read $cfg (not valid JSON). Fix it or delete it, then run this again." }
  } else { $json = [pscustomobject]@{} }
  if (-not $json.PSObject.Properties['mcpServers']) { $json | Add-Member mcpServers ([pscustomobject]@{}) }
  if ($json.mcpServers.PSObject.Properties['opengym']) { $json.mcpServers.opengym = $Server }
  else { $json.mcpServers | Add-Member opengym $Server }
  [IO.File]::WriteAllText($cfg, ($json | ConvertTo-Json -Depth 50), $Utf8)
}

Say 'Done.'
Write-Host 'Quit Claude Desktop completely (right-click its icon by the clock, Quit) and open it again.'
Write-Host 'Then ask it, for example: "What did I train this week?" or "What is my bench press 1RM?"'
Write-Host 'The server runs on this PC. Claude only sees what it reads to answer you, in that chat.'
Read-Host 'Press Enter to close'
