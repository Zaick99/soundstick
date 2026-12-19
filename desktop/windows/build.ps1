# Builds the two Windows downloads in dist\, both with Node.js, FFmpeg and yt-dlp inside:
#   SoundStick-<version>-windows-portable.exe   a single file, nothing to install
#   SoundStick-<version>-windows-setup.exe      the installer (needs Inno Setup 6)
# Usage: pwsh desktop/windows/build.ps1
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$PSNativeCommandUseErrorActionPreference = $true
Set-Location "$PSScriptRoot\..\.."
$version = (Get-Content package.json -Raw | ConvertFrom-Json).version
$node = 'v26.15.1'
$work = Join-Path ([IO.Path]::GetTempPath()) "soundstick-build-$PID"
$payload = "$work\payload"
New-Item -ItemType Directory -Force "$payload\runtime\yt-dlp", "$payload\app\desktop", dist | Out-Null

# Downloads a file and checks it against the list of SHA-256 published with it
function Get-Checked($base, $file, $sums) {
  Invoke-WebRequest "$base/$file" -OutFile "$work\$file" -MaximumRetryCount 3 -RetryIntervalSec 3
  $list = (Invoke-WebRequest "$base/$sums" -MaximumRetryCount 3 -RetryIntervalSec 3).Content
  if ($list -is [byte[]]) { $list = [Text.Encoding]::UTF8.GetString($list) }
  $line = $list -split "`n" | Where-Object { $_.Trim() -match "^([0-9a-fA-F]{64})\s+\*?$([regex]::Escape($file))$" } | Select-Object -First 1
  if (-not $line) { throw "$file is not in $sums" }
  $expected = $line.Trim().Substring(0, 64)
  $actual = (Get-FileHash "$work\$file" -Algorithm SHA256).Hash
  if ($actual -ne $expected) { throw "Wrong SHA-256 for $file" }
  Write-Host "$file  $actual"
}
$nodeName = "node-$node-win-x64"
$ffName = 'ffmpeg-n9.1-latest-win64-gpl-shared-9.1'
Get-Checked "https://nodejs.org/dist/$node" "$nodeName.zip" 'SHASUMS256.txt'
Get-Checked 'https://github.com/BtbN/FFmpeg-Builds/releases/download/latest' "$ffName.zip" 'checksums.sha256'
Get-Checked 'https://github.com/yt-dlp/yt-dlp/releases/latest/download' 'yt-dlp_win.zip' 'SHA2-256SUMS'
Expand-Archive "$work\$nodeName.zip" "$work\node"
Expand-Archive "$work\$ffName.zip" "$work\ffmpeg"
Expand-Archive "$work\yt-dlp_win.zip" "$payload\runtime\yt-dlp"
Copy-Item "$work\node\$nodeName\node.exe" "$payload\runtime"
Copy-Item "$work\ffmpeg\$ffName\bin\*" "$payload\runtime" -Exclude ffplay.exe

# The app itself
Copy-Item src, public, package.json, package-lock.json, LICENSE "$payload\app" -Recurse
Copy-Item desktop\parent.mjs, desktop\THIRD-PARTY.md "$payload\app\desktop"
Push-Location "$payload\app"
npm ci --omit=dev --no-fund --no-audit --loglevel=error
Pop-Location
$longest = (Get-ChildItem $payload -Recurse -File | ForEach-Object { $_.FullName.Length - $payload.Length } | Measure-Object -Maximum).Maximum
Write-Host "Longest path inside the package: $longest"
if ($longest -gt 170) { throw 'Paths too long for Windows' }

Set-Content "$work\Version.cs" "[assembly: System.Reflection.AssemblyVersion(`"$version.0`")]`n[assembly: System.Reflection.AssemblyFileVersion(`"$version.0`")]"
function Build-Launcher($out, $resources) {
  & "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /platform:x64 /optimize /codepage:65001 "/out:$out" `
    /win32icon:assets\icon.ico /win32manifest:desktop\windows\app.manifest '/resource:assets\icon.ico,icon.ico' @resources `
    /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll `
    desktop\windows\Program.cs "$work\Version.cs"
}

# Portable: one .exe with everything inside
[IO.Compression.ZipFile]::CreateFromDirectory($payload, "$work\payload.zip", 'Optimal', $false)
$hash = (Get-FileHash "$work\payload.zip" -Algorithm SHA256).Hash.Substring(0, 8).ToLower()
Set-Content "$work\payload.id" "$version-$hash" -NoNewline
Build-Launcher "dist\SoundStick-$version-windows-portable.exe" "/resource:$work\payload.zip,payload.zip", "/resource:$work\payload.id,payload.id"

# Installer: the same files, already unpacked, next to a small .exe
Build-Launcher "$payload\SoundStick.exe" @()
& "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" /Qp "/DVersion=$version" "/DPayload=$payload" "/O$PWD\dist" desktop\windows\installer.iss
Remove-Item $work -Recurse -Force
Get-Item dist\*.exe | ForEach-Object { '{0}  {1:N1} MB' -f $_.Name, ($_.Length / 1MB) }
