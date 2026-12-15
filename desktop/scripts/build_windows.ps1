param(
  [string]$OutDir = "",
  [string]$VersionLabel = "",
  [switch]$SkipInstaller
)

$ErrorActionPreference = "Stop"

$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if ([string]::IsNullOrWhiteSpace($OutDir)) {
  $OutDir = Join-Path $Root "dist"
}
if ([string]::IsNullOrWhiteSpace($VersionLabel)) {
  $pubspec = Get-Content (Join-Path $Root "pubspec.yaml")
  $verLine = $pubspec | Where-Object { $_ -match '^version:\s*(.+)$' } | Select-Object -First 1
  if ($verLine -match '^version:\s*([^+\s]+)') {
    $VersionLabel = $Matches[1]
  } else {
    $VersionLabel = "1.0.0"
  }
}
$VersionLabel = $VersionLabel.TrimStart('v')

Write-Host "==> [1/4] Building Rust idj_core.dll (release)..."
Push-Location (Join-Path $Root "rust")
try {
  cargo test --locked
  if ($LASTEXITCODE -ne 0) { throw "cargo test failed" }
  cargo build --locked --release
  if ($LASTEXITCODE -ne 0) { throw "cargo build --release failed" }
} finally {
  Pop-Location
}

$DllSrc = Join-Path $Root "rust\target\release\idj_core.dll"
if (-not (Test-Path $DllSrc)) {
  throw "Expected Rust library not found at $DllSrc"
}

Write-Host "==> [2/4] Building Flutter Windows x64 release app..."
Push-Location $Root
try {
  flutter pub get
  if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed" }
  $BuiltOk = $false
  for ($attempt = 1; $attempt -le 3; $attempt++) {
    flutter build windows --release
    if ($LASTEXITCODE -eq 0) {
      $BuiltOk = $true
      break
    }
    Write-Warning "flutter build windows --release failed (attempt $attempt/3); cleaning cached media_kit archives before retry..."
    Get-ChildItem -Path (Join-Path $Root "build\windows\x64") -Include "*.7z","*.zip" -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    if ($attempt -lt 3) {
      Start-Sleep -Seconds ($attempt * 10)
    }
  }
  if (-not $BuiltOk) { throw "flutter build windows --release failed after 3 attempts" }
} finally {
  Pop-Location
}

$ReleaseDir = Join-Path $Root "build\windows\x64\runner\Release"
$ExePath = Join-Path $ReleaseDir "iduanju_desktop.exe"
if (-not (Test-Path $ExePath)) {
  throw "Expected executable not found at $ExePath"
}

Write-Host "==> [3/4] Staging idj_core.dll alongside iduanju_desktop.exe..."
Copy-Item -Path $DllSrc -Destination (Join-Path $ReleaseDir "idj_core.dll") -Force

# A successful build on a developer/CI machine can hide missing runtime files.
# Reject incomplete portable bundles before publishing them to clean Windows PCs.
$RequiredFiles = @(
  "iduanju_desktop.exe",
  "idj_core.dll",
  "flutter_windows.dll",
  "libmpv-2.dll",
  "msvcp140.dll",
  "vcruntime140.dll",
  "vcruntime140_1.dll",
  "data\icudtl.dat",
  "data\app.so",
  "data\flutter_assets\AssetManifest.bin"
)
foreach ($RequiredFile in $RequiredFiles) {
  if (-not (Test-Path -LiteralPath (Join-Path $ReleaseDir $RequiredFile) -PathType Leaf)) {
    throw "Portable Windows bundle is missing required file: $RequiredFile"
  }
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$ZipName = "iDuanJu-$VersionLabel-windows-x64.zip"
$ZipPath = Join-Path $OutDir $ZipName
if (Test-Path $ZipPath) {
  Remove-Item $ZipPath -Force
}

Write-Host "==> [4/5] Packaging portable ZIP: $ZipPath ..."
$StageRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("idj_win_stage_" + [System.Guid]::NewGuid().ToString("N"))
$AppFolder = Join-Path $StageRoot "iDuanJu-$VersionLabel-windows-x64"
New-Item -ItemType Directory -Force -Path $AppFolder | Out-Null
try {
  Copy-Item -Path (Join-Path $ReleaseDir "*") -Destination $AppFolder -Recurse -Force
  Compress-Archive -Path $AppFolder -DestinationPath $ZipPath -CompressionLevel Optimal
} finally {
  if (Test-Path $StageRoot) {
    Remove-Item $StageRoot -Recurse -Force
  }
}

$Hash = (Get-FileHash -Path $ZipPath -Algorithm SHA256).Hash.ToLowerInvariant()
Set-Content -Path "$ZipPath.sha256" -Value "$Hash  $ZipName" -Encoding Ascii
Write-Host "==> Created Windows portable package: $ZipPath (SHA256: $Hash)"

if (-not $SkipInstaller) {
  Write-Host "==> [5/5] Building Windows installer EXE (Inno Setup)..."
  $IsccCmd = Get-Command iscc.exe -ErrorAction SilentlyContinue
  $IsccPath = if ($IsccCmd) { $IsccCmd.Source } else { "" }
  if (-not $IsccPath) {
    foreach ($Candidate in @(
      "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
      "${env:ProgramFiles}\Inno Setup 6\ISCC.exe",
      "${env:LOCALAPPDATA}\Programs\Inno Setup 6\ISCC.exe"
    )) {
      if (Test-Path -LiteralPath $Candidate -PathType Leaf) {
        $IsccPath = $Candidate
        break
      }
    }
  }
  if (-not $IsccPath) {
    throw "Inno Setup compiler (ISCC.exe) not found. Install Inno Setup 6 or pass -SkipInstaller."
  }

  $InstallerBase = "iDuanJu-$VersionLabel-windows-x64-setup"
  $InstallerName = "$InstallerBase.exe"
  $InstallerPath = Join-Path $OutDir $InstallerName
  if (Test-Path $InstallerPath) {
    Remove-Item $InstallerPath -Force
  }

  $InstallerStage = Join-Path ([System.IO.Path]::GetTempPath()) ("idj_win_inst_" + [System.Guid]::NewGuid().ToString("N"))
  New-Item -ItemType Directory -Force -Path $InstallerStage | Out-Null
  try {
    Copy-Item -Path (Join-Path $ReleaseDir "*") -Destination $InstallerStage -Recurse -Force
    Set-Content -Path (Join-Path $InstallerStage ".iduanju-installed") -Value $VersionLabel -Encoding Ascii
    $IssPath = Join-Path $PSScriptRoot "installer.iss"
    & $IsccPath "/DAppVersion=$VersionLabel" "/DSourceDir=$InstallerStage" "/DOutputDir=$OutDir" "/DOutputBaseName=$InstallerBase" $IssPath
    if ($LASTEXITCODE -ne 0) { throw "ISCC.exe failed with exit code $LASTEXITCODE" }
  } finally {
    if (Test-Path $InstallerStage) {
      Remove-Item $InstallerStage -Recurse -Force
    }
  }

  if (-not (Test-Path -LiteralPath $InstallerPath -PathType Leaf)) {
    throw "Expected installer executable not found at $InstallerPath"
  }
  $InstallerHash = (Get-FileHash -Path $InstallerPath -Algorithm SHA256).Hash.ToLowerInvariant()
  Set-Content -Path "$InstallerPath.sha256" -Value "$InstallerHash  $InstallerName" -Encoding Ascii
  Write-Host "==> Created Windows installer: $InstallerPath (SHA256: $InstallerHash)"
}
