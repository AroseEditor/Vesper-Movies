param(
    [string]$Url = 'https://github.com/edde746/flutter-plezy/releases/download/windows-v3.47.1%2B2/flutter-plezy-windows-3.47.1.zip',
    [string]$Sha256 = '95ec830738a43eb2f3433db778efc1997b3270e912ce7ed9ba9b11a13a90feb2',
    [string]$ExpectedEngine = '5d531788691ec3404cac0cee66ead4007b177363'
)

$ErrorActionPreference = 'Stop'

$flutterCmd = Get-Command flutter.bat -ErrorAction SilentlyContinue
if (-not $flutterCmd) { $flutterCmd = Get-Command flutter }
$sdkRoot = Split-Path -Parent (Split-Path -Parent $flutterCmd.Source)

$stampPath = Join-Path $sdkRoot 'bin\cache\engine.stamp'
if (-not (Test-Path $stampPath)) {
    Write-Error "engine.stamp not found at $stampPath - run 'flutter precache --windows' first"
}
$stamp = (Get-Content $stampPath -Raw).Trim()
if ($stamp -ne $ExpectedEngine) {
    Write-Error "SDK engine.stamp is $stamp but the patched engine targets $ExpectedEngine - this flutter-plezy build is for a different SDK"
}

$engineDir = Join-Path $sdkRoot 'bin\cache\artifacts\engine'
if (-not (Test-Path $engineDir)) {
    Write-Error "engine cache not found: $engineDir - run 'flutter precache --windows' first"
}

$zip = Join-Path ([System.IO.Path]::GetTempPath()) 'flutter-plezy-windows.zip'

$ProgressPreference = 'SilentlyContinue'
Write-Output "Downloading patched engine from $Url ..."
Invoke-WebRequest -Uri $Url -OutFile $zip

$actual = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
if ($actual -ne $Sha256.ToLower()) {
    Remove-Item $zip -Force
    Write-Error "SHA256 mismatch: expected $Sha256 but got $actual"
}

Write-Output "Extracting patched engine into $engineDir ..."
Expand-Archive -Path $zip -DestinationPath $engineDir -Force
Remove-Item $zip -Force

Write-Output "Installed patched DComp engine (windows-x64, windows-x64-release)."
