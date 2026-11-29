# Downloads the newest Duo release to the Downloads folder and checks its SHA-256.
# Run in PowerShell:   powershell -ExecutionPolicy Bypass -File .\scripts\get-latest-ipa.ps1
# No GitHub account or login is needed: releases of this repository are public.
$ErrorActionPreference = 'Stop'
$repo = 'frizi5995-eng/duo'
$release = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/releases/latest" -Headers @{ 'User-Agent' = 'duo-updater' }
$ipaAsset = $release.assets | Where-Object { $_.name -eq 'Duo.ipa' }
$shaAsset = $release.assets | Where-Object { $_.name -eq 'Duo.ipa.sha256' }
if (-not $ipaAsset) { throw "Release $($release.tag_name) has no Duo.ipa" }

$folder = Join-Path ([Environment]::GetFolderPath('UserProfile')) 'Downloads'
$target = Join-Path $folder ("Duo-" + $release.tag_name.TrimStart('v') + ".ipa")
Write-Host "Downloading Duo $($release.tag_name) ..."
Invoke-WebRequest -Uri $ipaAsset.browser_download_url -OutFile $target -Headers @{ 'User-Agent' = 'duo-updater' }

if ($shaAsset) {
    $expected = ((Invoke-WebRequest -Uri $shaAsset.browser_download_url -Headers @{ 'User-Agent' = 'duo-updater' }).Content -split '\s+')[0].ToLower()
    $actual = (Get-FileHash $target -Algorithm SHA256).Hash.ToLower()
    if ($expected -ne $actual) { Remove-Item $target; throw "SHA-256 mismatch: the download is damaged. Try again." }
    Write-Host "SHA-256 OK: $actual"
}
Write-Host "Saved: $target"
Write-Host "Next: put the file into iCloud Drive or send it to the iPhone, then SideStore -> My Apps -> + -> choose it."
