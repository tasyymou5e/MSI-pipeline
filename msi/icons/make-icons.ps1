<#
.SYNOPSIS
  Copies the cyber icon set (..\cyber-icons\ico\NN-name.ico) into this folder as icon1.ico .. iconN.ico,
  the names build.ps1 bundles for the MSI's APP_ICON option. Numbering follows the NN- prefix order.
  Run it again after adding or changing icons in cyber-icons\ico, then rebuild the MSI.
#>
$ErrorActionPreference = 'Stop'
$src = Join-Path $PSScriptRoot '..\cyber-icons\ico'
$icons = Get-ChildItem $src -Filter '*.ico' | Sort-Object Name
if (-not $icons) { throw "No .ico files in $src" }

Get-ChildItem $PSScriptRoot -Filter 'icon*.ico' | Remove-Item   # drop old/stale numbers
$n = 0
foreach ($i in $icons) {
    $n++
    Copy-Item $i.FullName (Join-Path $PSScriptRoot "icon$n.ico")
    Write-Host ("APP_ICON={0}  {1}" -f $n, $i.BaseName)
}
