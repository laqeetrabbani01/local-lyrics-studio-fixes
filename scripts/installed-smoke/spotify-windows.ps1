# The Windows half of the Spotify test: the real Spotify, installed and run like a person's (spotify.mjs does the checks).
#
#   spotify-windows.ps1 install                  the latest Spotify from Spotify's own full installer, silently (the
#                                                way the private repo's spotify-dump workflow does it)
#   spotify-windows.ps1 launch <secs> <label> [patched]
#                                                start it (it can't sign in here), see it's still running after <secs>,
#                                                no crash; what its window loaded if it lets us look; its log; quit it
#   spotify-windows.ps1 quit                     Spotify closed (it locks its files while it runs)
#
# Env: SMOKE_OUT, SMOKE_PHASE (as smoke.mjs).
param([Parameter(Position = 0)][string]$Cmd, [Parameter(Position = 1)][string]$A1, [Parameter(Position = 2)][string]$A2, [Parameter(Position = 3)][string]$A3)
$ErrorActionPreference = "Continue"
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Out = if ($env:SMOKE_OUT) { $env:SMOKE_OUT } else { Join-Path (Get-Location) "smoke-out" }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Phase = if ($env:SMOKE_PHASE) { $env:SMOKE_PHASE } else { "spotify" }
$Dir = Join-Path $env:APPDATA "Spotify"
$Exe = Join-Path $Dir "Spotify.exe"

function Note([string]$check, $ok, [string]$detail = "") {
  $o = if ($ok -eq $true) { "true" } elseif ($ok -eq $false) { "false" } else { "null" }
  & node (Join-Path $Here "smoke.mjs") note --phase $Phase --check $check --ok $o --detail "$detail" | Out-Null
  $mark = if ($ok -eq $true) { "ok  " } elseif ($ok -eq $false) { "FAIL" } else { "skip" }
  Write-Host "$mark  $check $(if ($detail) { "— $detail" })"
}
function Running { Get-Process -Name "Spotify" -ErrorAction SilentlyContinue }
function QuitSpotify {
  Get-Process -Name "Spotify*" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  for ($n = 0; $n -lt 20; $n++) { if (-not (Running)) { return $true }; Start-Sleep 1 }
  return -not (Running)
}

switch ($Cmd) {
  "install" {
    $setup = Join-Path $env:RUNNER_TEMP "SpotifyFullSetupX64.exe"
    try { Invoke-WebRequest https://download.scdn.co/SpotifyFullSetupX64.exe -OutFile $setup -UseBasicParsing } catch { Note "download Spotify" $false $_.Exception.Message; exit 1 }
    Start-Process $setup -ArgumentList "/silent"
    $spa = Join-Path $Dir "Apps\xpui.spa"
    for ($i = 0; $i -lt 60; $i++) { if ((Test-Path $spa) -or (Test-Path (Join-Path $Dir "Apps\xpui\index.html"))) { break }; Start-Sleep 5 }
    # (the installer opens Spotify when it's done; give it its first start, then close it)
    Start-Sleep 20
    $null = QuitSpotify
    if (-not (Test-Path $Exe)) { Note "Spotify installed" $false "$Exe isn't there"; exit 1 }
    $v = (Get-Item $Exe).VersionInfo.ProductVersion
    $v | Set-Content -NoNewline (Join-Path $Out "spotify-version")
    $apps = (Get-ChildItem (Join-Path $Dir "Apps") -Name) -join ", "
    Note "Spotify installed silently" $true "version $v in $Dir; Apps: $apps"
    $sig = Get-AuthenticodeSignature $Exe
    Note "Spotify's signature valid (as shipped)" $(if ($sig.Status -eq "Valid") { $true } else { $null }) "$($sig.Status) $($sig.SignerCertificate.Subject)"
  }
  "quit" {
    if (-not (QuitSpotify)) { Note "Spotify closed" $false "still running"; exit 1 }
  }
  "launch" {
    $secs = if ($A1) { [int]$A1 } else { 20 }; $label = if ($A2) { $A2 } else { "Spotify" }
    $null = QuitSpotify
    $f = $label -replace '[^A-Za-z0-9]', '-'
    $since = Get-Date
    $cef = Join-Path $Out "spotify-$f-cef.log"
    $p = Start-Process -FilePath $Exe -WorkingDirectory $Dir -PassThru `
      -ArgumentList "--remote-debugging-port=9222", "--enable-logging", "--log-file=`"$cef`"", "--log-severity=info" `
      -RedirectStandardOutput (Join-Path $Out "spotify-$f-stdout.log") -RedirectStandardError (Join-Path $Out "spotify-$f-stderr.log")
    $cdp = @("spotify.mjs", "cdp", "--port", "9222", "--wait", "$secs", "--label", $label)
    if ($A3 -eq "patched") { $cdp += @("--patched", "true") }
    Push-Location $Here; & node @cdp; Pop-Location
    $left = $secs - ((Get-Date) - $since).TotalSeconds
    if ($left -gt 0) { Start-Sleep -Seconds ([int][math]::Ceiling($left)) }
    $alive = Running
    Note "${label}: Spotify starts and keeps running $secs s" ([bool]$alive) "$(if ($alive) { "pids $(($alive | ForEach-Object Id) -join ',')" } else { "gone (first process exit code $($p.ExitCode))" })"
    $crash = @()
    try {
      $crash = @(Get-WinEvent -FilterHashtable @{ LogName = "Application"; ProviderName = @("Application Error", "Windows Error Reporting"); StartTime = $since } -ErrorAction Stop |
        Where-Object { $_.Message -match "Spotify" })
    } catch { }
    $dumps = @(Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA "Spotify"), $Dir -Recurse -Include *.dmp -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $since })
    foreach ($e in $crash) { $e.Message | Add-Content (Join-Path $Out "spotify-crash-events.txt") }
    Note "${label}: no Spotify crash" (($crash.Count + $dumps.Count) -eq 0) "$(if ($crash.Count) { ($crash[0].Message -split "`n")[0] }) $(($dumps | ForEach-Object FullName) -join ', ')"
    $null = QuitSpotify
    $logs = @($cef, (Join-Path $Out "spotify-$f-stdout.log"), (Join-Path $Out "spotify-$f-stderr.log"))
    Push-Location $Here; & node spotify.mjs spotify-log --label $label @logs; Pop-Location
    if (-not $alive -or $crash.Count -or $dumps.Count) { exit 1 }
  }
  default { Write-Error "usage: spotify-windows.ps1 install|launch|quit"; exit 2 }
}
exit 0
