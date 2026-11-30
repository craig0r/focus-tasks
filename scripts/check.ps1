# Format check, analyze and test every package. Run from anywhere:
#   .\scripts\check.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

function Invoke-Step([string]$dir, [string[]]$commands) {
    Push-Location (Join-Path $root $dir)
    try {
        foreach ($cmd in $commands) {
            Write-Host "[$dir] $cmd" -ForegroundColor Cyan
            Invoke-Expression $cmd
            if ($LASTEXITCODE -ne 0) { throw "[$dir] '$cmd' failed ($LASTEXITCODE)" }
        }
    } finally { Pop-Location }
}

Invoke-Step 'packages/core' @('dart pub get', 'dart format --set-exit-if-changed .', 'dart analyze --fatal-infos', 'dart test')
Invoke-Step 'server'        @('dart pub get', 'dart format --set-exit-if-changed .', 'dart analyze --fatal-infos', 'dart test')
Invoke-Step 'app'           @('flutter pub get', 'dart format --set-exit-if-changed lib test', 'flutter analyze --fatal-infos', 'flutter test')

Write-Host 'All checks passed.' -ForegroundColor Green
