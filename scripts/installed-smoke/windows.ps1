# The Windows half of the installed-app smoke test: install (the NSIS setup, silently), start, check, quit and
# uninstall the real Local Lyrics, the way a person's computer does. smoke.mjs does the rest.
#
#   windows.ps1 install <setup.exe> <version>   run the setup with /S; check what it registered
#   windows.ps1 start                           open it from its Start menu shortcut, wait for its process
#   windows.ps1 alive <label>                   still running, no "Application Error" for it
#   windows.ps1 quit <label>                    close it like Windows / the installer does (taskkill, then /F)
#   windows.ps1 uninstall <state.json>          the uninstaller, silently; the person's songs and settings stay
#   windows.ps1 screenshot <name>
#
# Env: SMOKE_OUT (results, as smoke.mjs), SMOKE_PHASE (the phase shown in the table).
param([Parameter(Position = 0)][string]$Cmd, [Parameter(Position = 1)][string]$A1, [Parameter(Position = 2)][string]$A2)
$ErrorActionPreference = "Continue"
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Out = if ($env:SMOKE_OUT) { $env:SMOKE_OUT } else { Join-Path (Get-Location) "smoke-out" }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Phase = if ($env:SMOKE_PHASE) { $env:SMOKE_PHASE } else { "windows" }
$Proc = "Local Lyrics"
$Shortcut = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Local Lyrics.lnk"

function Note([string]$check, $ok, [string]$detail = "") {
  $o = if ($ok -eq $true) { "true" } elseif ($ok -eq $false) { "false" } else { "null" }
  & node (Join-Path $Here "smoke.mjs") note --phase $Phase --check $check --ok $o --detail "$detail" | Out-Null
  $mark = if ($ok -eq $true) { "ok  " } elseif ($ok -eq $false) { "FAIL" } else { "skip" }
  Write-Host "$mark  $check $(if ($detail) { "— $detail" })"
}
# what the installer registered for this user (Settings › Apps reads the same)
function Installed {
  Get-ChildItem "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall" -ErrorAction SilentlyContinue |
    ForEach-Object { Get-ItemProperty $_.PSPath } | Where-Object { $_.DisplayName -like "Local Lyrics*" } | Select-Object -First 1
}
# the main process (Electron's helpers run the same exe with --type=…)
function MainProc {
  $c = Get-CimInstance Win32_Process -Filter "Name = 'Local Lyrics.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -notmatch "--type=" } | Select-Object -First 1
  if ($c) { [pscustomobject]@{ Id = $c.ProcessId; Path = $c.ExecutablePath } }
}
function AllProcs { Get-Process -Name $Proc -ErrorAction SilentlyContinue }
function ExePath { $i = Installed; if ($i -and $i.InstallLocation) { Join-Path $i.InstallLocation "Local Lyrics.exe" } else { Join-Path $env:LOCALAPPDATA "Programs\Local Lyrics\Local Lyrics.exe" } }

switch ($Cmd) {
  "install" {
    $setup = (Resolve-Path $A1).Path; $want = $A2
    if (AllProcs) { & $PSCommandPath quit "before install" }
    $before = Installed
    $p = Start-Process -FilePath $setup -ArgumentList "/S" -PassThru -Wait
    # (the setup can hand over to a copy of itself: wait for what it registers too)
    $i = $null
    for ($n = 0; $n -lt 90; $n++) { $i = Installed; if ($i -and $i.DisplayVersion -eq $want) { break }; Start-Sleep 1 }
    $how = if ($before) { " over $($before.DisplayVersion)" } else { "" }
    Note "setup ran silently$how" ($p.ExitCode -eq 0) "exit code $($p.ExitCode)"
    if (-not $i) { Note "registered in Apps" $false "no 'Local Lyrics' uninstall entry for this user"; exit 1 }
    Note "registered in Apps" ($i.DisplayVersion -eq $want) "$($i.DisplayName), version $($i.DisplayVersion) (expected $want)"
    $exe = ExePath
    if (-not (Test-Path $exe)) { Note "app installed" $false "$exe isn't there"; exit 1 }
    $fv = (Get-Item $exe).VersionInfo.ProductVersion
    Note "app installed" ($fv -like "$want*") "$exe, file version $fv"
    Note "Start menu shortcut" (Test-Path $Shortcut) $Shortcut
    # (locallyrics:// links: the app registers them itself when it first starts, as the installer opens it: checked in "alive")
    if ($i.DisplayVersion -ne $want -or $p.ExitCode -ne 0) { exit 1 }
  }
  "start" {
    [string](Get-Date -UFormat %s) | Set-Content (Join-Path $Out "started-at")
    (Get-Date).ToString("o") | Set-Content (Join-Path $Out "started-at-iso")
    # like clicking it in the Start menu
    if (Test-Path $Shortcut) { Start-Process -FilePath $Shortcut } else { Start-Process -FilePath (ExePath) }
    $m = $null
    for ($n = 0; $n -lt 60; $n++) { $m = MainProc; if ($m) { break }; Start-Sleep 1 }
    Note "app process started" ([bool]$m) "pid $($m.Id) $($m.Path)"
    if (-not $m) { exit 1 }
  }
  "alive" {
    $exe = ExePath
    $proto = Get-ItemProperty "HKCU:\Software\Classes\locallyrics\shell\open\command" -ErrorAction SilentlyContinue
    Note "locallyrics:// links open the app" ([bool]($proto -and $proto.'(default)' -like "*$exe*")) "$($proto.'(default)')"
    $m = MainProc
    Note "still running ($A1)" ([bool]$m) "pid $($m.Id)"
    $iso = Get-Content (Join-Path $Out "started-at-iso") -ErrorAction SilentlyContinue
    $since = if ($iso) { Get-Date $iso } else { (Get-Date).AddHours(-1) }
    $crash = @()
    try {
      $crash = @(Get-WinEvent -FilterHashtable @{ LogName = "Application"; ProviderName = @("Application Error", "Windows Error Reporting"); StartTime = $since } -ErrorAction Stop |
        Where-Object { $_.Message -match "Local Lyrics" })
    } catch { }
    foreach ($e in $crash) { $e.Message | Add-Content (Join-Path $Out "crash-events.txt") }
    Note "no crash events ($A1)" ($crash.Count -eq 0) $(if ($crash.Count) { ($crash[0].Message -split "`n")[0] } else { "" })
    if (-not $m -or $crash.Count) { exit 1 }
  }
  "quit" {
    if (-not (AllProcs)) { Note "quit ($A1)" $false "wasn't running"; exit 1 }
    # what Windows' own installers and Task Manager's End task try first: ask it to close
    & taskkill /IM "Local Lyrics.exe" 2>&1 | Out-Null
    $how = $null
    for ($n = 0; $n -lt 15; $n++) { if (-not (AllProcs)) { $how = "closed when asked (taskkill)"; break }; Start-Sleep 1 }
    if (-not $how) {
      # a tray app hides its window when asked to close it; the tray's Quit can't be clicked here, so the way the
      # setup itself ends it: /F
      & taskkill /F /T /IM "Local Lyrics.exe" 2>&1 | Out-Null
      for ($n = 0; $n -lt 15; $n++) { if (-not (AllProcs)) { $how = "ended with taskkill /F (it stays in the tray when asked to close)"; break }; Start-Sleep 1 }
    }
    if (-not $how) { Note "quit ($A1)" $false "still running after taskkill /F"; exit 1 }
    Start-Sleep 2
    Note "quit ($A1)" $(if ($how -like "closed*") { $true } else { $null }) $how
  }
  "uninstall" {
    $st = Get-Content $A1 -Raw | ConvertFrom-Json
    $i = Installed
    if (-not $i) { Note "uninstall" $false "nothing registered"; exit 1 }
    if (AllProcs) { & $PSCommandPath quit "before uninstall" }
    $dir = $i.InstallLocation
    # "C:\...\Uninstall Local Lyrics.exe" /currentuser
    $us = [string]$i.UninstallString
    $exe = if ($us -match '^"([^"]+)"\s*(.*)$') { $Matches[1] } else { $us }
    $rest = if ($us -match '^"([^"]+)"\s*(.*)$') { $Matches[2] } else { "" }
    $p = Start-Process -FilePath $exe -ArgumentList "$rest /S".Trim() -PassThru -Wait
    # (the uninstaller runs on from a copy of itself in the temp folder)
    for ($n = 0; $n -lt 90; $n++) { if (-not (Installed) -and -not (Test-Path (Join-Path $dir "Local Lyrics.exe"))) { break }; Start-Sleep 1 }
    Note "uninstalled silently" ((-not (Installed)) -and -not (Test-Path (Join-Path $dir "Local Lyrics.exe"))) "exit code $($p.ExitCode); $dir $(if (Test-Path $dir) { 'still has: ' + ((Get-ChildItem $dir -Name) -join ', ') } else { 'gone' })"
    Note "Start menu shortcut removed" (-not (Test-Path $Shortcut)) $Shortcut
    & schtasks /Query /TN "Local Lyrics update check" 2>&1 | Out-Null
    Note "update-check task removed" ($LASTEXITCODE -ne 0) ""
    $run = Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -ErrorAction SilentlyContinue
    Note "open-at-login entry removed" (-not ($run -and $run.PSObject.Properties.Name -contains "app.locallyrics.studio")) ""
    # the person's own things stay: songs, lyrics, settings
    $data = if ($env:LLS_HOME) { $env:LLS_HOME } else { Join-Path $env:USERPROFILE ".local-lyrics-studio" }
    Note "settings kept" (Test-Path (Join-Path $data "settings.json")) $data
    Note "song kept" (Test-Path $st.path) $st.path
  }
  "screenshot" {
    try {
      Add-Type -AssemblyName System.Windows.Forms, System.Drawing
      $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
      $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
      $g = [System.Drawing.Graphics]::FromImage($bmp)
      $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size)
      $bmp.Save((Join-Path $Out "$(if ($A1) { $A1 } else { 'screen' }).png"))
    } catch { Write-Host "(no screenshot: $($_.Exception.Message))" }
  }
  default { Write-Error "usage: windows.ps1 install|start|alive|quit|uninstall|screenshot"; exit 2 }
}
exit 0
