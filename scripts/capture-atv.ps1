param(
  [string]$OutFile = "C:\Users\simon\.gemini\antigravity\brain\a21786da-3483-4aab-af6f-397734d2840e\scratch\atv-frame.png",
  [string]$Device = "USB Video"
)
$dir = Split-Path -Parent $OutFile
if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
ffmpeg -hide_banner -loglevel error -y -f dshow -i "video=$Device" -frames:v 1 -update 1 "$OutFile"
if ($LASTEXITCODE -eq 0) {
  Write-Host "Captured frame to $OutFile"
} else {
  exit $LASTEXITCODE
}
