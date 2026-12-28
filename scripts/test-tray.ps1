# Installs the Windows tray app and runs it against a stand-in Claude Code session inside WSL, takes
# screenshots, and checks that nothing keeps running in WSL once the app is gone.
param(
  [Parameter(Mandatory)] [string] $Installer,
  [Parameter(Mandatory)] [string] $Distribution,
  [Parameter(Mandatory)] [string] $Screenshots
)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Screenshots | Out-Null
$Screenshots = (Resolve-Path $Screenshots).Path

function Save-Screen([string] $name) {
  Add-Type -AssemblyName System.Windows.Forms, System.Drawing
  $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $image = [System.Drawing.Bitmap]::new($bounds.Width, $bounds.Height)
  $graphics = [System.Drawing.Graphics]::FromImage($image)
  $graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
  $image.Save((Join-Path $Screenshots "$name.png"))
}

function Get-Engines {
  @(wsl.exe -d $Distribution -u root --exec pgrep -f 'engine/prbar --watch').Count
}

# The session, and a gh with one PR that the session is on.
$setup = @'
mkdir -p ~/.claude/sessions ~/.claude/projects/p ~/.local/bin
cat > ~/.local/bin/gh <<'GH'
#!/bin/sh
pr='{"number":12,"title":"Fix the sync job","url":"https://github.com/acme/shop/pull/12","isDraft":false,"headRefName":"sync","mergeable":"MERGEABLE","createdAt":"2026-12-20T10:00:00Z","author":{"login":"you"},"repository":{"nameWithOwner":"acme/shop"}}'
case "$*" in
  *requested:*) echo "{\"data\":{\"viewer\":{\"login\":\"you\"},\"requested\":{\"nodes\":[$pr]},\"reviewed\":{\"nodes\":[]}}}" ;;
  *) echo "{\"data\":{\"viewer\":{\"open\":{\"nodes\":[$pr]},\"merged\":{\"nodes\":[]}}}}" ;;
esac
GH
chmod +x ~/.local/bin/gh
echo '{"type":"pr-link","prNumber":12,"prRepository":"acme/shop"}' > ~/.claude/projects/p/s1.jsonl
echo "{\"pid\":$$,\"sessionId\":\"s1\",\"name\":\"An agent inside WSL\",\"cwd\":\"/root\",\"status\":\"waiting\",\"entrypoint\":\"cli\"}" > ~/.claude/sessions/s1.json
exec sleep 600
'@ -replace "`r", ''
$file = Join-Path $env:TEMP 'session.sh'
[IO.File]::WriteAllText($file, $setup)
$path = wsl.exe -d $Distribution -u root --exec wslpath -a $file.Replace('\', '/')
$session = Start-Process wsl.exe -ArgumentList '-d', $Distribution, '-u', 'root', '--exec', 'sh', $path -PassThru -WindowStyle Hidden

$setupApp = Start-Process $Installer -ArgumentList '/S' -Wait -PassThru
if ($setupApp.ExitCode -ne 0) { throw "the installer failed: $($setupApp.ExitCode)" }
$app = Get-ChildItem "$env:LOCALAPPDATA\PRBar" -Filter '*.exe' | Where-Object Name -NotMatch 'uninstall' | Select-Object -First 1
Write-Host "installed $($app.FullName)"

try {
  $process = Start-Process $app.FullName -ArgumentList '--show' -PassThru
  foreach ($i in 1..60) { if ((Get-Engines) -gt 0) { break }; Start-Sleep 1 }
  Start-Sleep 8
  Save-Screen 'panel'
  if ($process.HasExited) { throw "the app stopped: $($process.ExitCode)" }
  $running = Get-Engines
  Write-Host "engines in WSL: $running"
  if ($running -lt 1) { throw 'prbar is not running in WSL' }

  # As abrupt as a crash; prbar notices that its input is gone.
  Stop-Process -Id $process.Id -Force
  Start-Sleep 5
  $left = Get-Engines
  Write-Host "engines in WSL after the app is gone: $left"
  if ($left -ne 0) { throw 'prbar is still running in WSL' }
} finally {
  Save-Screen 'end'
  $session | Stop-Process -Force -ErrorAction SilentlyContinue
}
exit 0
