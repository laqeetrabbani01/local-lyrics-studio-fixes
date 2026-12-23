$ErrorActionPreference='Continue'
function Shot($n){ try{ Add-Type -AssemblyName System.Windows.Forms,System.Drawing; $b=[System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $bm=New-Object Drawing.Bitmap $b.Width,$b.Height; $g=[Drawing.Graphics]::FromImage($bm); $g.CopyFromScreen(0,0,0,0,$bm.Size); $s=New-Object IO.MemoryStream; $e=[Drawing.Imaging.ImageCodecInfo]::GetImageEncoders()|?{$_.MimeType -eq 'image/jpeg'}; $p=New-Object Drawing.Imaging.EncoderParameters 1; $p.Param[0]=New-Object Drawing.Imaging.EncoderParameter ([Drawing.Imaging.Encoder]::Quality),([long]45); $bm.Save($s,$e,$p); "IMG $n "+[Convert]::ToBase64String($s.ToArray()) }catch{"shot failed: $_"} }
[Environment]::OSVersion.Version.ToString(); $PSVersionTable.PSVersion.ToString()
# a sound card (these machines have none, and nothing plays without one)
try{ Start-Service audiosrv; Invoke-WebRequest https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack43.zip -OutFile C:\vb.zip -UseBasicParsing; Expand-Archive C:\vb.zip C:\vb; $cat=(Get-AuthenticodeSignature C:\vb\*win10.cat).SignerCertificate; if(!$cat){$cat=(Get-AuthenticodeSignature (Get-ChildItem C:\vb\*.cat|Select -First 1).FullName).SignerCertificate}; $st=New-Object Security.Cryptography.X509Certificates.X509Store 'TrustedPublisher','LocalMachine'; $st.Open('ReadWrite'); $st.Add($cat); $st.Close(); $x=Start-Process C:\vb\VBCABLE_Setup_x64.exe -ArgumentList '-i','-h' -PassThru; $null=$x.WaitForExit(40000); Start-Sleep 5; Get-CimInstance Win32_SoundDevice|fl Name,Status }catch{"sound: $_"}
"session: $((Get-Process -Id $PID).SessionId)"
winget --version
winget install --id 9PFHDD62MXS1 --source msstore --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 | Select -Last 15
$pk=Get-AppxPackage *AppleMusic*; $pk | fl Name,Version,PackageFamilyName,InstallLocation
if(!$pk){ 'not installed'; Shot none; exit 0 }
Add-Type -AssemblyName System.Speech
1..2|%{ $sp=New-Object System.Speech.Synthesis.SpeechSynthesizer; $sp.SetOutputToWaveFile("C:\song$_.wav"); $sp.Speak("This is song number $_. "+((1..60|%{"line $_ of the test. "}) -join '')); $sp.Dispose() }
choco install ffmpeg -y --no-progress | Select -Last 2
$env:Path=[Environment]::GetEnvironmentVariable('Path','Machine')+';'+$env:Path
1..2|%{ ffmpeg -y -loglevel error -i "C:\song$_.wav" -metadata title="Test Song $_" -metadata artist="Test Artist" -metadata album="Test Album" "C:\Users\Public\Music\Song $_.mp3" }
$app=(Get-StartApps|?{$_.Name -like '*Apple Music*'}); $app|fl
Start-Process "shell:AppsFolder\$($app.AppID)"; Start-Sleep 20; Shot started
Get-Process *Apple* | fl Name,Id,SessionId,MainWindowTitle
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
function Tree($e,$d=0){ if($d -gt 14){return}; $w=[Windows.Automation.TreeWalker]::ControlViewWalker; $c=$w.GetFirstChild($e); while($c){ $i=$c.Current; (' '*$d)+$i.ControlType.ProgrammaticName.Replace('ControlType.','')+" id=$($i.AutomationId) name=$($i.Name) class=$($i.ClassName)"; Tree $c ($d+1); $c=$w.GetNextSibling($c) } }
$ids=(Get-Process AppleMusic -ea 0).Id
$wins=[Windows.Automation.AutomationElement]::RootElement.FindAll('Children',[Windows.Automation.Condition]::TrueCondition)|?{$ids -contains $_.Current.ProcessId}
foreach($w in $wins){ "WINDOW $($w.Current.Name)"; Tree $w | Select -First 150 }

Add-Type -AssemblyName System.Windows.Forms
$A=[Windows.Automation.AutomationElement]; $root=$A::RootElement
function Wins { $ids=(Get-Process AppleMusic -ea 0).Id; $root.FindAll('Children',[Windows.Automation.Condition]::TrueCondition)|?{$ids -contains $_.Current.ProcessId} }
function Find($name,$prop=$A::NameProperty){ foreach($w in Wins){ $e=$w.FindFirst('Descendants',(New-Object Windows.Automation.PropertyCondition $prop,$name)); if($e){return $e} } }
function Press($e){ if(!$e){'  (not there)';return}; $p=$null; if($e.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$p)){$p.Invoke();"pressed $($e.Current.Name)"} elseif($e.TryGetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern,[ref]$p)){$p.Expand();"opened $($e.Current.Name)"} else {"no way to press $($e.Current.Name)"; $e.GetSupportedPatterns()|%{$_.ProgrammaticName}} }
function Dump($n,$max=170){ "=== $n"; foreach($w in Wins){ "WINDOW $($w.Current.Name) $($w.Current.ClassName)"; Tree $w | Select -First $max } }
# (a throwaway test machine: the app's licence is agreed to there, as anyone installing it does)
Press (Find 'Agree'); Start-Sleep 12; Dump 'after agree'; Shot agreed
foreach($n in 'Not Now','Continue','Skip','Start Listening','Got It'){ $e=Find $n; if($e){ Press $e; Start-Sleep 3 } }
Dump 'main'; Shot main
'--- open a file with it'
(Get-AppxPackage *AppleMusic*|Get-AppxPackageManifest).Package.Applications.Application|%{ "$($_.Id) $($_.Executable)" }
Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WindowsApps\Apple*"|%{$_.FullName}
Start-Process "$env:LOCALAPPDATA\Microsoft\WindowsApps\AppleMusic.exe" -ArgumentList '"C:\Users\Public\Music\Song 1.mp3"'
Start-Sleep 10; Dump 'after opening a file' 230; Shot opened
function Media {
$null=[Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager,Windows.Media.Control,ContentType=WindowsRuntime]
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTask=([System.WindowsRuntimeSystemExtensions].GetMethods()|?{$_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'})[0]
function Await($op,$t){ $k=$asTask.MakeGenericMethod($t).Invoke($null,@($op)); $null=$k.Wait(3000); $k.Result }
$m=Await ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
$ss=@($m.GetSessions()); "sessions: $($ss.Count)"
foreach($s in $ss){ $s.SourceAppUserModelId; $x=Await ($s.TryGetMediaPropertiesAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties]); $x|fl *; $s.GetTimelineProperties()|fl *; $s.GetPlaybackInfo()|fl *; $s.GetPlaybackInfo().Controls|fl * } }
Media; Start-Sleep 3; Media
$sl=Find 'LCDScrubber' ($A::AutomationIdProperty); if($sl){ $r=$sl.GetCurrentPattern([Windows.Automation.RangeValuePattern]::Pattern); 1..5|%{ "slider $($r.Current.Value) of $($r.Current.Maximum)"; Start-Sleep -m 700 }; $r.SetValue($r.Current.Maximum/2); Start-Sleep 1; "after set: $($r.Current.Value)" }
Press (Find 'Open Navigation'); Start-Sleep 2; Press (Find 'Sidebar Actions'); Start-Sleep 2; Dump 'sidebar menu'; Shot menu

'--- the helper'
$h="$PWD\app-src\app\server\assets\apple-music-win.ps1"
$i=New-Object Diagnostics.ProcessStartInfo 'powershell.exe',"-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$h`""; $i.UseShellExecute=$false; $i.RedirectStandardInput=$true; $i.RedirectStandardOutput=$true; $i.RedirectStandardError=$true
$hp=[Diagnostics.Process]::Start($i)
$ln=$hp.StandardOutput.ReadLineAsync()
function Hear($s){ $end=(Get-Date).AddSeconds($s); while((Get-Date) -lt $end){ if($script:ln.Wait(200)){ $l=$script:ln.Result; if($null -eq $l){'(ended)';return}; $l.Substring(0,[Math]::Min(500,$l.Length)); $script:ln=$hp.StandardOutput.ReadLineAsync() } } }
Hear 6
foreach($c in '{"n":1,"do":"watch","on":true}','{"n":2,"do":"seek","ms":40000}','{"n":3,"do":"pause"}','{"n":4,"do":"play"}','{"n":5,"do":"art","file":"C:\\art.bin"}','{"n":6,"do":"next"}','{"n":7,"do":"previous"}'){ "> $c"; $hp.StandardInput.WriteLine($c); Hear 3 }
"helper memory: $([int]($hp.WorkingSet64/1MB)) MB, cpu $($hp.TotalProcessorTime)"
$hp.StandardInput.Close(); if(!$hp.WaitForExit(5000)){'still there'}; $hp.StandardError.ReadToEnd()
Get-ChildItem "$env:USERPROFILE\Music" -Recurse | Select -First 40 FullName
