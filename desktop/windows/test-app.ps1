# Checks a built SoundStick.exe: the menu that opens by itself, a real sticker, a second start, Quit.
# Usage: pwsh desktop/windows/test-app.ps1 <SoundStick.exe> <folder that will hold runtime\> [picture of the menu]
param([string]$Exe, [string]$Root, [string]$Picture)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing
$env:SOUNDSTICK_DATA_DIR = "$env:RUNNER_TEMP\data"; $env:PORT = '3456'
$ui = [System.Windows.Automation.AutomationElement]

function Wait-For($what, $seconds, $check) {
  $limit = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $limit) { $found = & $check; if ($found) { return $found }; Start-Sleep -Milliseconds 300 }
  throw "Not seen in $seconds s: $what"
}
function Get-MenuItem($process, $name) {
  $mine = [System.Windows.Automation.PropertyCondition]::new($ui::ProcessIdProperty, $process.Id)
  $named = [System.Windows.Automation.PropertyCondition]::new($ui::NameProperty, $name)
  foreach ($window in $ui::RootElement.FindAll('Children', $mine)) { $window.FindFirst('Descendants', $named) }
}
function Get-Server { Get-Process node -ErrorAction Ignore | Where-Object Path -like "$Root*" }

$app = Start-Process $Exe -WorkingDirectory $env:RUNNER_TEMP -PassThru
Wait-For 'the menu at the start' 20 { Get-MenuItem $app 'Quit' } | Out-Null
$node = Wait-For 'the server' 120 { (Get-Server | Select-Object -First 1).Path }
$bin = Split-Path $node
& $node desktop/smoke-test.mjs http://127.0.0.1:3456 "$bin\ffmpeg.exe"

# A second start must leave and show the menu of the first one
$second = Start-Process $Exe -PassThru
if (-not $second.WaitForExit(15000)) { throw 'The second copy did not leave' }
Wait-For 'Open in browser, enabled' 10 { $item = Get-MenuItem $app 'Open in browser'; $item -and $item.Current.IsEnabled } | Out-Null
if ($Picture) {
  $area = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $image = [System.Drawing.Bitmap]::new($area.Width, $area.Height)
  [System.Drawing.Graphics]::FromImage($image).CopyFromScreen($area.Location, [System.Drawing.Point]::Empty, $area.Size)
  $image.Save($Picture)
}

(Get-MenuItem $app 'Quit').GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
if (-not $app.WaitForExit(15000)) { throw 'Quit did not close the app' }
if (Get-Server) { throw 'The server is still there after Quit' }

# If the launcher disappears the server must notice
$app = Start-Process $Exe -WorkingDirectory $env:RUNNER_TEMP -PassThru
Wait-For 'the server, second time' 60 { Get-Server } | Out-Null
Start-Sleep 3
Stop-Process -Id $app.Id -Force
Start-Sleep 6
if (Get-Server) { throw 'The server outlived the app' }
Get-Content "$env:SOUNDSTICK_DATA_DIR\soundstick-app.log"
Write-Host "ok: $Exe"
