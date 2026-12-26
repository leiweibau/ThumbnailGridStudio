param(
    [ValidateSet("win-x64", "win-arm64")]
    [string]$Architecture = "win-x64",
    [string]$ArchivePath
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$targetDir = Join-Path $root "Tools\$Architecture"

# Use versioned shared builds so FFmpeg and FFprobe use the same libraries.
if ($Architecture -eq "win-x64") {
    $package = "ffmpeg-9.1-full_build-shared"
    $url = "https://github.com/GyanD/codexffmpeg/releases/download/9.1/$package.zip"
    $sha256 = "d010a19b78d5eae62dca8d4c7f195acd56dae8ed6fb85f72821edd9437da2898"
    $license = "LICENSE"
} else {
    $package = "ffmpeg-n9.1-7-gb19b76de55-winarm64-gpl-shared-9.1"
    $url = "https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/autobuild-2026-11-30-12-45/$package.zip"
    $sha256 = "5345e39b2db418beea68b6a89786510136075ab01c2ac4907d2fca0a5279197a"
    $license = "LICENSE.txt"
}

$download = -not $ArchivePath
try {
    if ($download) {
        $ArchivePath = Join-Path $env:TEMP ("ffmpeg-" + [Guid]::NewGuid().ToString("N") + ".zip")
        Write-Host "Downloading $url"
        Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $ArchivePath
    }

    if ((Get-FileHash -LiteralPath $ArchivePath -Algorithm SHA256).Hash -ne $sha256) {
        throw "SHA-256 mismatch for $package.zip"
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $ArchivePath).Path)
    try {
        $files = $archive.Entries | Where-Object {
            $_.FullName -match "^$([regex]::Escape($package))/bin/(ffmpeg\.exe|ffprobe\.exe|[^/]+\.dll)$"
        }
        New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
        foreach ($entry in $files) {
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Join-Path $targetDir $entry.Name), $true)
        }
        [IO.Compression.ZipFileExtensions]::ExtractToFile(
            $archive.GetEntry("$package/$license"), (Join-Path $targetDir "LICENSE-FFmpeg.txt"), $true)
    } finally {
        $archive.Dispose()
    }
} finally {
    if ($download -and (Test-Path -LiteralPath $ArchivePath)) {
        Remove-Item -LiteralPath $ArchivePath -Force
    }
}
Write-Host "Installed FFmpeg and FFprobe 9.1 in $targetDir"
