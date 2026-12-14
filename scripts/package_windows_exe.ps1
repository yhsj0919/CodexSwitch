#Requires -Version 5.1
<#
.SYNOPSIS
  使用 fastforge 打包 Windows EXE 安装包（Inno Setup）。

.DESCRIPTION
  1. 检查 fastforge / Inno Setup 6
  2. flutter pub get
  3. fastforge package --platform windows --targets exe

  产物目录：dist/<version>/
  例如：dist/1.0.0+1/codex_switch-1.0.0+1-windows-setup.exe

.PARAMETER SkipClean
  跳过 packaging 前的 flutter clean（默认会 clean）。

.PARAMETER AlsoZip
  额外打一份 zip 便携包。

.EXAMPLE
  .\scripts\package_windows_exe.ps1
  .\scripts\package_windows_exe.ps1 -SkipClean
  .\scripts\package_windows_exe.ps1 -AlsoZip
#>
[CmdletBinding()]
param(
  [switch]$SkipClean,
  [switch]$AlsoZip
)

$ErrorActionPreference = 'Stop'

function Write-Step([string]$Message) {
  Write-Host ""
  Write-Host "==> $Message" -ForegroundColor Cyan
}

$root = Resolve-Path (Join-Path $PSScriptRoot '..')
Set-Location $root
Write-Host "Project: $root"

# --- prerequisites ---
Write-Step "检查 fastforge"
$fastforge = Get-Command fastforge -ErrorAction SilentlyContinue
if (-not $fastforge) {
  Write-Host "未找到 fastforge，正在安装：dart pub global activate fastforge" -ForegroundColor Yellow
  dart pub global activate fastforge
  $env:Path = "$env:LOCALAPPDATA\Pub\Cache\bin;$env:Path"
  $fastforge = Get-Command fastforge -ErrorAction SilentlyContinue
  if (-not $fastforge) {
    throw "fastforge 安装后仍不可用，请确认 `%LOCALAPPDATA%\Pub\Cache\bin` 已加入 PATH。"
  }
}
fastforge --version

Write-Step "检查 Inno Setup 6"
$isccCandidates = @(
  $env:INNO_SETUP_PATH,
  "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
  "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
) | Where-Object { $_ -and $_.Trim() -ne '' }

$iscc = $null
foreach ($c in $isccCandidates) {
  if (Test-Path $c) {
    if ($c -like '*ISCC.exe') { $iscc = $c }
    elseif (Test-Path (Join-Path $c 'ISCC.exe')) { $iscc = Join-Path $c 'ISCC.exe' }
  }
}
if (-not $iscc) {
  $fromPath = Get-Command ISCC.exe -ErrorAction SilentlyContinue
  if ($fromPath) { $iscc = $fromPath.Source }
}
if (-not $iscc) {
  throw @"
未找到 Inno Setup 6（ISCC.exe）。
请安装：https://jrsoftware.org/isinfo.php
或设置环境变量 INNO_SETUP_PATH 指向安装目录 / ISCC.exe。
"@
}
Write-Host "ISCC: $iscc"

Write-Step "flutter pub get"
flutter pub get

$targets = 'exe'
if ($AlsoZip) { $targets = 'exe,zip' }

Write-Step "fastforge package (windows / $targets)"
$args = @(
  'package',
  '--platform', 'windows',
  '--targets', $targets
)
if ($SkipClean) {
  $args += '--skip-clean'
}

& fastforge @args
if ($LASTEXITCODE -ne 0) {
  throw "fastforge package 失败，退出码 $LASTEXITCODE"
}

Write-Step "完成"
$dist = Join-Path $root 'dist'
if (Test-Path $dist) {
  Get-ChildItem $dist -Recurse -File -Include *.exe,*.zip |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 10 |
    ForEach-Object { Write-Host ("  {0}" -f $_.FullName) }
} else {
  Write-Host "未找到 dist/ 目录，请查看上方日志。" -ForegroundColor Yellow
}
