<#
.SYNOPSIS
  Checks GitHub for a newer ungoogled-chromium (and uBlock Origin Lite) release and rebuilds the MSI if there is one.

.EXAMPLE
  .\update.ps1                  # check, and rebuild if a newer release exists
  .\update.ps1 -CheckOnly       # only report (for alerts / RMM monitors)
  .\update.ps1 -Force           # rebuild with the latest releases even if nothing changed
  .\update.ps1 -PinUBOLite      # update Chromium only; keep the uBOL version last built
  .\update.ps1 -Install         # also install the newest MSI on this PC if it isn't installed (run elevated)

.NOTES
  ungoogled-chromium has no auto-update, so installed copies stay on the version in the MSI until a
  new MSI is deployed. Run this on a schedule (see README.md) and deploy the new MSI when it reports one,
  or add -Install to keep this PC itself up to date.

  -Install compares the installed copy's ProductCode with the last build's (out\build-info_<arch>.json); every
  build has its own, so it also catches a rebuild of the same version. The upgrade passes no properties: the remembered
  options (APP_ICON, CLEAR_ON_EXIT, FP_MASK, UBO_LITE) carry over and the others go back to their defaults. If the browser is open, Windows finishes replacing files at the next restart.

  Exit codes (for scheduled tasks / RMM scripts):
    0  already up to date (and, with -Install, already installed)
    2  newer release found (-CheckOnly), or a new MSI was built, or (-Install) it was installed
    1  error (network, GitHub, build or install failure)

  Writes out\update-status_<arch>.json with the result. Set GITHUB_TOKEN to raise GitHub's API rate limit
  (60 requests/hour without it; each run uses 2-4).
#>
[CmdletBinding()]
param(
    [ValidateSet('x64', 'arm64')]
    [string]$Arch = 'x64',
    [switch]$CheckOnly,
    [switch]$Force,
    [switch]$PinUBOLite,
    [switch]$Install
)

$ErrorActionPreference = 'Stop'
if ($Install -and $CheckOnly) { throw '-Install and -CheckOnly can''t be used together.' }
if ($Install -and -not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Error '-Install needs an elevated PowerShell (the MSI installs per-machine).' -ErrorAction Continue
    exit 1
}
$ProgressPreference = 'SilentlyContinue'
$Root   = $PSScriptRoot
$OutDir = Join-Path $Root 'out'
New-Item -ItemType Directory -Force $OutDir | Out-Null

$headers = @{ 'User-Agent' = 'ungoogled-chromium-msi-updater'; Accept = 'application/vnd.github+json' }
if ($env:GITHUB_TOKEN) { $headers.Authorization = "Bearer $env:GITHUB_TOKEN" }

# Compare release tags numerically part by part: 158.0.8127.88-1.1, 2026.1127.1828, ...
function Compare-Tag([string]$a, [string]$b) {
    $pa = @($a -split '[.-]' | ForEach-Object { [long]$_ })
    $pb = @($b -split '[.-]' | ForEach-Object { [long]$_ })
    for ($i = 0; $i -lt [Math]::Max($pa.Count, $pb.Count); $i++) {
        $x = if ($i -lt $pa.Count) { $pa[$i] } else { 0 }
        $y = if ($i -lt $pb.Count) { $pb[$i] } else { 0 }
        if ($x -ne $y) { return [Math]::Sign($x - $y) }
    }
    0
}

# Latest non-prerelease release that already has the expected asset (with a SHA-256 digest) uploaded.
function Get-LatestRelease([string]$Repo, [scriptblock]$AssetName) {
    $rel = Invoke-RestMethod "https://api.github.com/repos/$Repo/releases/latest" -Headers $headers
    $name = & $AssetName $rel.tag_name
    $asset = $rel.assets | Where-Object name -eq $name
    [pscustomobject]@{
        Tag   = $rel.tag_name
        Url   = $rel.html_url
        Date  = $rel.published_at
        Ready = [bool]($asset -and $asset.digest -match '^sha256:')
    }
}

# What was built last: out\build-info_<arch>.json (written by build.ps1), else build.ps1's default tags.
$infoPath = Join-Path $OutDir "build-info_$Arch.json"
if (Test-Path $infoPath) {
    $current = Get-Content $infoPath -Raw | ConvertFrom-Json
    $currentSource = 'last build'
} else {
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'build.ps1'), [ref]$null, [ref]$null)
    $defaults = @{}
    foreach ($p in $ast.ParamBlock.Parameters) { if ($p.DefaultValue) { $defaults[$p.Name.VariablePath.UserPath] = $p.DefaultValue.Value } }
    $current = [pscustomobject]@{ ReleaseTag = $defaults.ReleaseTag; UBOLiteTag = $defaults.UBOLiteTag; Msi = $null }
    $currentSource = 'build.ps1 defaults (no build-info file yet)'
}

$status = [ordered]@{
    CheckedUtc      = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    Arch            = $Arch
    CurrentChromium = $current.ReleaseTag
    CurrentUBOLite  = $current.UBOLiteTag
    LatestChromium  = $null
    LatestUBOLite   = $null
    UpdateAvailable = $false
    Built           = $false
    Msi             = $current.Msi
    Sha256          = $null
    Error           = $null
}

try {
    $ugc = Get-LatestRelease 'ungoogled-software/ungoogled-chromium-windows' { param($t) "ungoogled-chromium_${t}_windows_${Arch}.zip" }
    $ubo = Get-LatestRelease 'uBlockOrigin/uBOL-home' { param($t) "uBOLite_$t.chromium.zip" }
    $status.LatestChromium = $ugc.Tag
    $status.LatestUBOLite  = $ubo.Tag

    Write-Host "Current ($currentSource): ungoogled-chromium $($current.ReleaseTag), uBOL $($current.UBOLiteTag)"
    Write-Host "Latest on GitHub:  ungoogled-chromium $($ugc.Tag) ($($ugc.Date)), uBOL $($ubo.Tag) ($($ubo.Date))"

    $newUgc = (Compare-Tag $ugc.Tag $current.ReleaseTag) -gt 0
    $newUbo = -not $PinUBOLite -and (Compare-Tag $ubo.Tag $current.UBOLiteTag) -gt 0
    if ($newUgc -and -not $ugc.Ready) {
        Write-Warning "ungoogled-chromium $($ugc.Tag) is published but its $Arch zip isn't uploaded yet; try again later."
        $newUgc = $false
    }
    if ($newUbo -and -not $ubo.Ready) {
        Write-Warning "uBOL $($ubo.Tag) is published but its Chromium zip isn't uploaded yet; try again later."
        $newUbo = $false
    }
    $status.UpdateAvailable = $newUgc -or $newUbo

    if (-not $status.UpdateAvailable -and -not $Force) {
        Write-Host 'Up to date.'
        $exit = 0
    } elseif ($CheckOnly) {
        if ($newUgc) { Write-Host "NEW ungoogled-chromium: $($ugc.Tag)  $($ugc.Url)" }
        if ($newUbo) { Write-Host "NEW uBlock Origin Lite: $($ubo.Tag)" }
        $exit = 2
    } else {
        $buildUgc = if ($newUgc -or $Force) { $ugc.Tag } else { $current.ReleaseTag }
        $buildUbo = if ($PinUBOLite) { $current.UBOLiteTag } elseif ($newUbo -or $Force) { $ubo.Tag } else { $current.UBOLiteTag }
        Write-Host "Building MSI: ungoogled-chromium $buildUgc, uBOL $buildUbo ($Arch)"
        & (Join-Path $Root 'build.ps1') -ReleaseTag $buildUgc -UBOLiteTag $buildUbo -Arch $Arch
        $built = Get-Content $infoPath -Raw | ConvertFrom-Json
        $status.Built = $true
        $status.Msi = $built.Msi
        $status.Sha256 = $built.Sha256
        Write-Host ''
        Write-Host "New MSI ready to deploy: $($built.Msi)"
        Write-Host 'Deploy it the same way as before; it upgrades the installed copy and keeps every saved option.'
        $exit = 2
    }

    if ($Install) {
        if (-not (Test-Path $infoPath)) { throw "Nothing built yet ($infoPath is missing); run with -Force to build first." }
        $built = Get-Content $infoPath -Raw | ConvertFrom-Json
        $installed = @(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
                'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
            Where-Object DisplayName -eq 'ungoogled-chromium')
        $status.InstalledBefore = if ($installed) { "$($installed[0].DisplayVersion) $($installed[0].PSChildName)" }
        if ($installed.PSChildName -contains $built.ProductCode) {
            Write-Host "Installed: $($built.ReleaseTag) is already installed."
        } else {
            if (-not (Test-Path $built.Msi)) { throw "Built MSI not found: $($built.Msi)" }
            $hash = (Get-FileHash $built.Msi -Algorithm SHA256).Hash
            if ($built.Sha256 -and $hash -ne $built.Sha256) { throw "$($built.Msi) doesn't match the SHA-256 in $infoPath; rebuild with -Force." }
            $log = Join-Path $OutDir "install_$Arch.log"
            Write-Host "Installing $($built.ReleaseTag) (was: $(if ($installed) { $status.InstalledBefore } else { 'not installed' })). Log: $log"
            $p = Start-Process msiexec.exe -ArgumentList "/i `"$($built.Msi)`" /qn /norestart /l*v `"$log`"" -Wait -PassThru
            $status.InstallExitCode = $p.ExitCode
            # 3010 / 1641: installed, files still in use get replaced at the next restart.
            if ($p.ExitCode -notin 0, 3010, 1641) { throw "msiexec failed with exit code $($p.ExitCode); see $log" }
            $status.Installed = $true
            $status.RebootRequired = $p.ExitCode -ne 0
            Write-Host $(if ($status.RebootRequired) { 'Installed; restart the PC to finish (the browser was in use).' } else { 'Installed.' })
            $exit = 2
        }
    }
}
catch {
    $status.Error = $_.Exception.Message
    Write-Error $_ -ErrorAction Continue
    $exit = 1
}

$status | ConvertTo-Json | Set-Content (Join-Path $OutDir "update-status_$Arch.json") -Encoding utf8
exit $exit
