param(
  [string]$ATV = "root@192.168.1.111",
  [string]$Password = "alpine",
  [string]$TargetIOS = "6.0"
)

$ErrorActionPreference = "Stop"
$packages = @("atv-ota-block", "atv-vpn", "atv-home-cleaner", "atv-jellyfin", "atv-remote", "atv-updater")

foreach ($p in $packages) {
  Write-Host "`n================ Building $p (iOS $TargetIOS) ================" -ForegroundColor Cyan
  wsl -d Ubuntu -- bash -c "cd /mnt/c/Users/simon/Downloads/ATV/packages/$p && make TARGET_IOS=$TargetIOS clean && make TARGET_IOS=$TargetIOS"
  if ($LASTEXITCODE -ne 0) { throw "Build failed for $p" }

  Write-Host "================ Deploying $p to $ATV ================" -ForegroundColor Green
  powershell -ExecutionPolicy Bypass -File .\scripts\deploy-pkg.ps1 -PkgDir ".\packages\$p\pkg" -ATV $ATV -Password $Password
  if ($LASTEXITCODE -ne 0) { throw "Deploy failed for $p" }
}

Write-Host "`nAll 4 packages built and installed on $ATV!" -ForegroundColor Green
