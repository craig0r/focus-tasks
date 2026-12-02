# Builds the release app and the Inno Setup installer locally:
#   .\scripts\build-installer.ps1
# Output: app\build\installer\FocusTasks-Setup-<version>.exe
# Needs Inno Setup 6 (winget install JRSoftware.InnoSetup). Release
# installers are normally built by .github/workflows/release.yml instead.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root 'app'

$line = Select-String -Path (Join-Path $app 'pubspec.yaml') -Pattern '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)' | Select-Object -First 1
if (-not $line) { throw 'No version in app/pubspec.yaml' }
$version = $line.Matches[0].Groups[1].Value

$iscc = @(
  "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
  "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
  "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 not found (winget install JRSoftware.InnoSetup)' }

Push-Location $app
try {
  Write-Host "Building Focus Tasks $version (release)..." -ForegroundColor Cyan
  flutter build windows --release
  if ($LASTEXITCODE -ne 0) { throw 'flutter build failed' }
  Write-Host 'Building installer...' -ForegroundColor Cyan
  & $iscc "/DAppVersion=$version" 'installer\focus_tasks.iss'
  if ($LASTEXITCODE -ne 0) { throw 'ISCC failed' }
  Write-Host "Done: $app\build\installer\FocusTasks-Setup-$version.exe" -ForegroundColor Green
} finally { Pop-Location }
