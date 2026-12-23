$ErrorActionPreference='Continue'
function Shot($n){ try{ Add-Type -AssemblyName System.Windows.Forms,System.Drawing; $b=[System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $bm=New-Object Drawing.Bitmap $b.Width,$b.Height; $g=[Drawing.Graphics]::FromImage($bm); $g.CopyFromScreen(0,0,0,0,$bm.Size); $s=New-Object IO.MemoryStream; $e=[Drawing.Imaging.ImageCodecInfo]::GetImageEncoders()|?{$_.MimeType -eq 'image/jpeg'}; $p=New-Object Drawing.Imaging.EncoderParameters 1; $p.Param[0]=New-Object Drawing.Imaging.EncoderParameter ([Drawing.Imaging.Encoder]::Quality),([long]45); $bm.Save($s,$e,$p); "IMG $n "+[Convert]::ToBase64String($s.ToArray()) }catch{"shot failed: $_"} }
[Environment]::OSVersion.Version.ToString(); $PSVersionTable.PSVersion.ToString()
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
# try opening a file with it, as a double click would
Start-Process "shell:AppsFolder\$($app.AppID)" -ArgumentList '"C:\Users\Public\Music\Song 1.mp3"' ; Start-Sleep 8; Shot opened
$null=[Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager,Windows.Media.Control,ContentType=WindowsRuntime]
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTask=([System.WindowsRuntimeSystemExtensions].GetMethods()|?{$_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'})[0]
function Await($op,$t){ $k=$asTask.MakeGenericMethod($t).Invoke($null,@($op)); $null=$k.Wait(3000); $k.Result }
$m=Await ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
"sessions: $($m.GetSessions().Count)"
foreach($s in $m.GetSessions()){ $s.SourceAppUserModelId; $x=Await ($s.TryGetMediaPropertiesAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties]); $x|fl *; $s.GetTimelineProperties()|fl *; $s.GetPlaybackInfo()|fl *; $s.GetPlaybackInfo().Controls|fl * }
Get-ChildItem "$env:USERPROFILE\Music" -Recurse | Select -First 40 FullName
