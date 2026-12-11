<#
.SYNOPSIS
  Builds a per-machine MSI for ungoogled-chromium from the official portable zip.

.EXAMPLE
  .\build.ps1                                   # default release, x64
  .\build.ps1 -ReleaseTag 159.0.1234.56-1.1     # a newer release
  .\build.ps1 -Arch arm64

.NOTES
  - Downloads the release zip from github.com/ungoogled-software/ungoogled-chromium-windows
    and checks it against the SHA-256 digest GitHub publishes for that asset.
  - Downloads WiX Toolset 3.14.1 binaries on first run (pinned SHA-256).
  - Output: .\out\ungoogled-chromium_<tag>_<arch>.msi
#>
[CmdletBinding()]
param(
    [string]$ReleaseTag = '158.0.8127.107-1.1',
    [ValidateSet('x64', 'arm64')]
    [string]$Arch = 'x64',
    # uBlock Origin Lite release (github.com/uBlockOrigin/uBOL-home). Bundled but only enabled with UBO_LITE=1.
    [string]$UBOLiteTag = '2026.1204.2038'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$Root     = $PSScriptRoot
$CacheDir = Join-Path $Root '.cache'
$ToolsDir = Join-Path $Root '.tools'
$OutDir   = Join-Path $Root 'out'
$WixDir   = Join-Path $ToolsDir 'wix314'
New-Item -ItemType Directory -Force $CacheDir, $ToolsDir, $OutDir | Out-Null

function Get-VerifiedFile([string]$Url, [string]$Path, [string]$Sha256) {
    if (-not (Test-Path $Path) -or (Get-FileHash $Path -Algorithm SHA256).Hash -ne $Sha256) {
        Write-Host "Downloading $Url"
        Invoke-WebRequest -Uri $Url -OutFile $Path -UseBasicParsing
    }
    $actual = (Get-FileHash $Path -Algorithm SHA256).Hash
    if ($actual -ne $Sha256) {
        Remove-Item $Path -Force
        throw "SHA-256 mismatch for $(Split-Path $Path -Leaf): expected $Sha256, got $actual"
    }
    Write-Host "Verified $(Split-Path $Path -Leaf) ($actual)"
}

# --- WiX Toolset 3.14.1 (MS-RL licensed, no install needed) ---
if (-not (Test-Path (Join-Path $WixDir 'candle.exe'))) {
    $wixZip = Join-Path $CacheDir 'wix314-binaries.zip'
    Get-VerifiedFile 'https://github.com/wixtoolset/wix3/releases/download/wix3141rtm/wix314-binaries.zip' `
        $wixZip '6AC824E1642D6F7277D0ED7EA09411A508F6116BA6FAE0AA5F2C7DAA2FF43D31'
    Expand-Archive $wixZip $WixDir -Force
}

# --- ungoogled-chromium portable zip, verified against GitHub's published digest ---
$assetName = "ungoogled-chromium_${ReleaseTag}_windows_${Arch}.zip"
$release = Invoke-RestMethod "https://api.github.com/repos/ungoogled-software/ungoogled-chromium-windows/releases/tags/$ReleaseTag"
$asset = $release.assets | Where-Object name -eq $assetName
if (-not $asset) { throw "Release $ReleaseTag has no asset named $assetName" }
if ($asset.digest -notmatch '^sha256:([0-9a-fA-F]{64})$') { throw "GitHub did not publish a SHA-256 digest for $assetName" }
$zipPath = Join-Path $CacheDir $assetName
Get-VerifiedFile $asset.browser_download_url $zipPath $Matches[1].ToUpper()

# --- Extract ---
$stage = Join-Path $CacheDir "stage-$ReleaseTag-$Arch"
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
Expand-Archive $zipPath $stage -Force
$sourceDir = (Get-ChildItem $stage -Directory | Select-Object -First 1).FullName
if (-not (Test-Path (Join-Path $sourceDir 'chrome.exe'))) { throw "chrome.exe not found in $sourceDir" }

# --- uBlock Origin Lite (unpacked Chromium build), verified against GitHub's published digest ---
$uboName = "uBOLite_$UBOLiteTag.chromium.zip"
$uboRelease = Invoke-RestMethod "https://api.github.com/repos/uBlockOrigin/uBOL-home/releases/tags/$UBOLiteTag"
$uboAsset = $uboRelease.assets | Where-Object name -eq $uboName
if (-not $uboAsset) { throw "uBOL release $UBOLiteTag has no asset named $uboName" }
if ($uboAsset.digest -notmatch '^sha256:([0-9a-fA-F]{64})$') { throw "GitHub did not publish a SHA-256 digest for $uboName" }
$uboZip = Join-Path $CacheDir $uboName
Get-VerifiedFile $uboAsset.browser_download_url $uboZip $Matches[1].ToUpper()
$uboDir = Join-Path $CacheDir "ubolite-$UBOLiteTag"
if (Test-Path $uboDir) { Remove-Item $uboDir -Recurse -Force }
Expand-Archive $uboZip $uboDir -Force
if (-not (Test-Path (Join-Path $uboDir 'manifest.json'))) { throw "manifest.json not found in $uboDir" }

# An unpacked extension's ID is derived from its folder path: SHA-256 of the UTF-16 path, first 16 bytes,
# each nibble mapped to a-p. Must match the --load-extension path in Product.wxs (default install folder only).
$uboInstallPath = 'C:\Program Files\ungoogled-chromium\extensions\ubolite'
$idHash = [Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::Unicode.GetBytes($uboInstallPath))
$uboId = -join ($idHash[0..15] | ForEach-Object { [char](97 + ($_ -shr 4)); [char](97 + ($_ -band 15)) })
Write-Host "uBOL extension ID (at $uboInstallPath): $uboId"

# MSI ProductVersion: first four numeric parts of the Chromium version (only the first three count for upgrades).
$productVersion = ($ReleaseTag -split '-')[0]
if ($productVersion -notmatch '^\d+\.\d+\.\d+\.\d+$') { throw "Unexpected release tag format: $ReleaseTag" }

# --- Build ---
$obj = Join-Path $CacheDir "obj-$Arch"
New-Item -ItemType Directory -Force $obj | Out-Null
$msi = Join-Path $OutDir "ungoogled-chromium_${ReleaseTag}_${Arch}.msi"

# Bundled icon choices: icons\icon1.ico .. iconN.ico, numbered with no gaps (APP_ICON=1..N).
$iconNums = @()
for ($n = 1; Test-Path (Join-Path $Root "icons\icon$n.ico"); $n++) { $iconNums += $n }
if (-not $iconNums) { throw "No icons\icon1.ico found (run icons\make-icons.ps1)." }
$iconList = $iconNums -join ';'
Write-Host "Icon choices: $iconList"

# New ProductCode per build (same as Id="*"), generated here so Product.wxs also knows its "packed" form,
# the key name Windows Installer uses under Classes\Installer\Products (needed to update the ARP icon in place).
$productCode = [guid]::NewGuid().ToString('D').ToUpper()
$h = $productCode -replace '-', ''
$rev = { param($s) -join $s.ToCharArray()[($s.Length - 1)..0] }
$packedCode = (& $rev $h.Substring(0, 8)) + (& $rev $h.Substring(8, 4)) + (& $rev $h.Substring(12, 4)) +
    (-join (0..7 | ForEach-Object { $b = $h.Substring(16 + 2 * $_, 2); $b[1] + $b[0] }))
Write-Host "ProductCode: {$productCode} (packed $packedCode)"

Push-Location $Root
try {
    & "$WixDir\heat.exe" dir $sourceDir -nologo -fips -ag -srd -sreg -scom -sfrag `
        -dr INSTALLFOLDER -cg ChromiumFiles -var var.SourceDir -out "$obj\Files.wxs"
    if ($LASTEXITCODE) { throw "heat failed ($LASTEXITCODE)" }

    & "$WixDir\heat.exe" dir $uboDir -nologo -fips -ag -srd -sreg -scom -sfrag `
        -dr UBOLITEDIR -cg UBOLiteFiles -var var.UBOLiteDir -out "$obj\UBOLite.wxs"
    if ($LASTEXITCODE) { throw "heat (uBOL) failed ($LASTEXITCODE)" }

    & "$WixDir\candle.exe" -nologo -fips -arch $Arch -ext WixUtilExtension `
        "-dSourceDir=$sourceDir" "-dUBOLiteDir=$uboDir" "-dUBOLiteTag=$UBOLiteTag" "-dUBOLiteId=$uboId" `
        "-dProductVersion=$productVersion" "-dReleaseTag=$ReleaseTag" "-dPlatform=$Arch" "-dIconList=$iconList" "-dProductCode=$productCode" "-dPackedProductCode=$packedCode" `
        -out "$obj\" Product.wxs "$obj\Files.wxs" "$obj\UBOLite.wxs"
    if ($LASTEXITCODE) { throw "candle failed ($LASTEXITCODE)" }

    # ICE61: expected from AllowSameVersionUpgrades. ICE38/43/57: false positives for per-machine shortcuts (ALLUSERS=1).
    & "$WixDir\light.exe" -nologo -ext WixUIExtension -ext WixUtilExtension -cultures:en-us -sice:ICE61 -sice:ICE38 -sice:ICE43 -sice:ICE57 `
        -out $msi "$obj\Product.wixobj" "$obj\Files.wixobj" "$obj\UBOLite.wixobj"
    if ($LASTEXITCODE) { throw "light failed ($LASTEXITCODE)" }
}
finally { Pop-Location }

$hash = (Get-FileHash $msi -Algorithm SHA256).Hash

# Record what was built (read by update.ps1 to decide whether a newer release needs a rebuild, and by -Install).
[ordered]@{
    ReleaseTag     = $ReleaseTag
    UBOLiteTag     = $UBOLiteTag
    Arch           = $Arch
    ProductVersion = $productVersion
    ProductCode    = "{$productCode}"
    Msi            = $msi
    Sha256         = $hash
    BuiltUtc       = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
} | ConvertTo-Json | Set-Content (Join-Path $OutDir "build-info_$Arch.json") -Encoding utf8

Write-Host ""
Write-Host "Built: $msi"
Write-Host "Size:  $([math]::Round((Get-Item $msi).Length / 1MB, 1)) MB"
Write-Host "SHA256: $hash"
