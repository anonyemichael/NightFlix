$ErrorActionPreference = "Stop"

$desktopRoot = Split-Path -Parent $PSScriptRoot
$repoRoot = Resolve-Path (Join-Path $desktopRoot "..\..")
$electronDist = Join-Path $desktopRoot "node_modules\electron\dist"
$out = Join-Path $desktopRoot "dist-electron\NightFlix-Test"
$resources = Join-Path $out "resources"
$appDir = Join-Path $resources "app"

if (-not (Test-Path (Join-Path $electronDist "electron.exe"))) {
    throw "Official Electron runtime was not found. Run npm ci first."
}

# Preserve the untouched, vendor-signed Electron runtime before pruning build tools.
if (Test-Path $out) { Remove-Item $out -Recurse -Force }
New-Item -ItemType Directory -Force -Path $out, $resources, $appDir | Out-Null
Copy-Item (Join-Path $electronDist "*") $out -Recurse -Force
Rename-Item (Join-Path $out "electron.exe") "NightFlix.exe"

$signature = Get-AuthenticodeSignature (Join-Path $out "NightFlix.exe")
if ($signature.Status -ne "Valid") {
    throw "The Electron runtime signature is not valid: $($signature.Status)"
}
Write-Host "Verified signed runtime: $($signature.SignerCertificate.Subject)"

# Keep only runtime npm dependencies. The app bundle is deliberately unpacked
# so the original signed Electron executable is not modified by resource editing.
Push-Location $desktopRoot
try {
    npm prune --omit=dev --legacy-peer-deps
    if ($LASTEXITCODE -ne 0) { throw "npm prune failed" }
}
finally { Pop-Location }

foreach ($name in @("package.json", "dist", "electron", "scripts", "public", "node_modules")) {
    $source = Join-Path $desktopRoot $name
    if (Test-Path $source) {
        Copy-Item $source $appDir -Recurse -Force
    }
}

$backendSource = Join-Path $repoRoot "services\backend"
$ariaSource = Join-Path $desktopRoot "runtime\aria2"
if (-not (Test-Path $backendSource)) { throw "Backend source is missing" }
if (-not (Test-Path (Join-Path $ariaSource "aria2c.exe"))) { throw "aria2 runtime is missing" }

Copy-Item $backendSource (Join-Path $resources "backend") -Recurse -Force
Copy-Item $ariaSource (Join-Path $resources "aria2") -Recurse -Force

$zipPath = Join-Path $desktopRoot "dist-electron\NightFlix-Test.zip"
if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
Compress-Archive -Path (Join-Path $out "*") -DestinationPath $zipPath -CompressionLevel Optimal
Write-Host "Created $zipPath"
