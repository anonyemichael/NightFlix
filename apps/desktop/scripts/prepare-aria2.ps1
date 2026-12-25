$ErrorActionPreference = "Stop"

$destination = Join-Path $PSScriptRoot "..\runtime\aria2"
$executable = Join-Path $destination "aria2c.exe"
if (Test-Path $executable) {
    Write-Host "Using existing aria2 runtime: $executable"
    exit 0
}

$archive = Join-Path $env:TEMP "aria2-1.37.0-win-64bit-build1.zip"
$extract = Join-Path $env:TEMP "nightflix-aria2-1.37.0"
$url = "https://github.com/aria2/aria2/releases/download/release-1.37.0/aria2-1.37.0-win-64bit-build1.zip"
$expected = "67d015301eef0b612191212d564c5bb0a14b5b9c4796b76454276a4d28d9b288"

Write-Host "Downloading verified aria2 runtime..."
Invoke-WebRequest -Uri $url -OutFile $archive
$sha = [System.Security.Cryptography.SHA256]::Create()
$stream = [System.IO.File]::OpenRead($archive)
try {
    $actual = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace("-", "").ToLowerInvariant()
}
finally {
    $stream.Dispose()
    $sha.Dispose()
}
if ($actual -ne $expected) {
    Remove-Item $archive -Force -ErrorAction SilentlyContinue
    throw "aria2 archive SHA-256 verification failed"
}

if (Test-Path $extract) { Remove-Item $extract -Recurse -Force }
New-Item -ItemType Directory -Force -Path $extract | Out-Null
tar -xf $archive -C $extract
if ($LASTEXITCODE -ne 0) {
    throw "aria2 archive extraction failed (tar exit code $LASTEXITCODE)"
}
$source = Join-Path $extract "aria2-1.37.0-win-64bit-build1"
New-Item -ItemType Directory -Force -Path $destination | Out-Null
Copy-Item -Path (Join-Path $source "*") -Destination $destination -Recurse -Force
if (-not (Test-Path $executable)) {
    throw "aria2c.exe was not found in the verified aria2 archive"
}
Write-Host "aria2 runtime is ready."
