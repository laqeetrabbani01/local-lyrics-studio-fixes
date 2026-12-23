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

Add-Type -AssemblyName System.Windows.Forms
$A=[Windows.Automation.AutomationElement]; $root=$A::RootElement
function Wins { $ids=(Get-Process AppleMusic -ea 0).Id; $root.FindAll('Children',[Windows.Automation.Condition]::TrueCondition)|?{$ids -contains $_.Current.ProcessId} }
function Find($name,$prop=$A::NameProperty){ foreach($w in Wins){ $e=$w.FindFirst('Descendants',(New-Object Windows.Automation.PropertyCondition $prop,$name)); if($e){return $e} } }
function Press($e){ if(!$e){'  (not there)';return}; $p=$null; if($e.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$p)){$p.Invoke();"pressed $($e.Current.Name)"} elseif($e.TryGetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern,[ref]$p)){$p.Expand();"opened $($e.Current.Name)"} else {"no way to press $($e.Current.Name)"; $e.GetSupportedPatterns()|%{$_.ProgrammaticName}} }
function Dump($n,$max=170){ "=== $n"; foreach($w in Wins){ "WINDOW $($w.Current.Name) $($w.Current.ClassName)"; Tree $w | Select -First $max } }
# (a throwaway test machine: the app's licence is agreed to there, as anyone installing it does)
Press (Find 'Agree'); Start-Sleep 12; Dump 'after agree'; Shot agreed
foreach($n in 'Not Now','Continue','Skip','Start Listening','Close','Got It'){ $e=Find $n; if($e){ Press $e; Start-Sleep 3 } }
Dump 'main'; Shot main
'--- open a file with it'
(Get-AppxPackage *AppleMusic*|Get-AppxPackageManifest).Package.Applications.Application.Extensions.Extension|%{ $_.Category; $_.FileTypeAssociation.SupportedFileTypes.FileType -join ' '; $_.Protocol.Name; $_.AppExecutionAlias.ExecutionAlias.Alias }
$code='[ComImport,Guid("2e941141-7f97-4756-ba1d-9decde894a3d"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IAAM { int ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string id,[MarshalAs(UnmanagedType.LPWStr)] string a,int o,out uint pid); int ActivateForFile([MarshalAs(UnmanagedType.LPWStr)] string id,[MarshalAs(UnmanagedType.Interface)] IShellItemArray items,[MarshalAs(UnmanagedType.LPWStr)] string verb,out uint pid);} [ComImport,Guid("b63ea76d-1f85-456f-a19c-48159efa858b"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] public interface IShellItemArray {} [ComImport,Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")] class AAM {} public static class Act { [DllImport("shell32.dll",CharSet=CharSet.Unicode,PreserveSig=false)] static extern void SHCreateItemFromParsingName(string p,IntPtr b,[In,MarshalAs(UnmanagedType.LPStruct)] Guid g,[MarshalAs(UnmanagedType.Interface)] out object o); [DllImport("shell32.dll",PreserveSig=false)] static extern void SHCreateShellItemArrayFromShellItem([MarshalAs(UnmanagedType.Interface)] object i,[In,MarshalAs(UnmanagedType.LPStruct)] Guid g,[MarshalAs(UnmanagedType.Interface)] out IShellItemArray a); public static string Open(string id,string f){ object o; SHCreateItemFromParsingName(f,IntPtr.Zero,new Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe"),out o); IShellItemArray a; SHCreateShellItemArrayFromShellItem(o,new Guid("b63ea76d-1f85-456f-a19c-48159efa858b"),out a); uint pid; int hr=((IAAM)new AAM()).ActivateForFile(id,a,null,out pid); return hr.ToString("x")+" "+pid; } }'
Add-Type -TypeDefinition "using System; using System.Runtime.InteropServices; $code"
try{ [Act]::Open($app.AppID,'C:\Users\Public\Music\Song 1.mp3') }catch{"$_"}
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
Press (Find 'Sidebar Actions'); Start-Sleep 2; Dump 'sidebar menu'; Shot menu
Get-ChildItem "$env:USERPROFILE\Music" -Recurse | Select -First 40 FullName
