param(
  [Parameter(Mandatory=$true)][string]$PkgDir,
  [string]$ATV = "root@192.168.1.111",
  [string]$Password = "alpine",
  [string]$OutDir = ".\dist"
)

$ErrorActionPreference = "Stop"
$plink = "C:\ProgramData\chocolatey\bin\PLINK.EXE"
$pscp  = "C:\ProgramData\chocolatey\bin\PSCP.EXE"
if (-not (Test-Path $plink)) { $plink = "plink" }
if (-not (Test-Path $pscp))  { $pscp  = "pscp"  }

if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Force -Path $OutDir | Out-Null }

$controlPath = Join-Path $PkgDir "DEBIAN\control"
$controlText = Get-Content $controlPath -Raw
$pkgName = ([regex]::Match($controlText, "(?m)^Package:\s*(.+)$")).Groups[1].Value.Trim()
$pkgVer  = ([regex]::Match($controlText, "(?m)^Version:\s*(.+)$")).Groups[1].Value.Trim()
$pkgArch = ([regex]::Match($controlText, "(?m)^Architecture:\s*(.+)$")).Groups[1].Value.Trim()
$outDeb  = Join-Path $OutDir "${pkgName}_${pkgVer}_${pkgArch}.deb"

$tmp = "/tmp/pkg-build-" + [guid]::NewGuid().ToString("N")

Write-Host "==> Deploying $pkgName ($pkgVer) to $ATV"
& $plink -ssh -pw $Password -no-antispoof -batch $ATV "rm -rf $tmp && mkdir -p $tmp"
if ($LASTEXITCODE -ne 0) { throw "SSH mkdir failed" }
& $pscp  -scp -pw $Password -batch -r $PkgDir "$ATV`:$tmp/pkg"
if ($LASTEXITCODE -ne 0) { throw "SCP copy failed" }

Write-Host "==> Fixing permissions, pseudo-signing binaries, and building .deb on device"
$remote = @"
set -e
TMPDIR="$tmp"
find "`$TMPDIR/pkg" -type d -exec chmod 755 {} \;
find "`$TMPDIR/pkg" -type f -exec chmod 644 {} \;
chmod 755 "`$TMPDIR/pkg/DEBIAN"
for s in postinst prerm preinst postrm; do
  if [ -f "`$TMPDIR/pkg/DEBIAN/`$s" ]; then
    tr -d '\r' < "`$TMPDIR/pkg/DEBIAN/`$s" > "`$TMPDIR/pkg/DEBIAN/`$s.tmp"
    mv "`$TMPDIR/pkg/DEBIAN/`$s.tmp" "`$TMPDIR/pkg/DEBIAN/`$s"
    chmod 755 "`$TMPDIR/pkg/DEBIAN/`$s"
  fi
done
tr -d '\r' < "`$TMPDIR/pkg/DEBIAN/control" > "`$TMPDIR/pkg/DEBIAN/control.tmp"
mv "`$TMPDIR/pkg/DEBIAN/control.tmp" "`$TMPDIR/pkg/DEBIAN/control"
for d in "`$TMPDIR/pkg/usr/bin" "`$TMPDIR/pkg/usr/sbin"; do
  if [ -d "`$d" ]; then
    for f in "`$d"/*; do
      [ -f "`$f" ] || continue
      chmod 755 "`$f"
      ldid -S "`$f" 2>/dev/null || true
    done
  fi
done
if [ -d "`$TMPDIR/pkg/Library/MobileSubstrate/DynamicLibraries" ]; then
  for f in "`$TMPDIR/pkg/Library/MobileSubstrate/DynamicLibraries"/*.dylib; do
    [ -f "`$f" ] || continue
    chmod 755 "`$f"
    ldid -S "`$f" || true
  done
fi
if [ -d "`$TMPDIR/pkg/Library/Appliances" ]; then
  find "`$TMPDIR/pkg/Library/Appliances" -type f -name "Jellyfin" -exec chmod 755 {} \; -exec ldid -S {} \;
fi
if [ -d "`$TMPDIR/pkg/Applications/AppleTV.app/Appliances" ]; then
  find "`$TMPDIR/pkg/Applications/AppleTV.app/Appliances" -type f -name "Jellyfin" -exec chmod 755 {} \; -exec ldid -S {} \;
fi
dpkg-deb -b "`$TMPDIR/pkg" "`$TMPDIR/out.deb"
"@
$remote = $remote -replace "`r`n", "`n"
$bytes = [System.Text.Encoding]::UTF8.GetBytes($remote)
$b64 = [Convert]::ToBase64String($bytes)
& $plink -ssh -pw $Password -no-antispoof -batch $ATV "echo $b64 | base64 -d | sh"
if ($LASTEXITCODE -ne 0) { throw "Remote dpkg-deb build failed" }

Write-Host "==> Downloading built .deb to $outDeb"
& $pscp -scp -pw $Password -batch "$ATV`:$tmp/out.deb" $outDeb
if ($LASTEXITCODE -ne 0) { throw "SCP download failed" }

Write-Host "==> Installing on device"
& $plink -ssh -pw $Password -no-antispoof -batch $ATV "dpkg -i $tmp/out.deb && rm -rf $tmp"
if ($LASTEXITCODE -ne 0) { throw "dpkg -i failed" }
Write-Host "==> Installed $pkgName ($pkgVer) successfully."
