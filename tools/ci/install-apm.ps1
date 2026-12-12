# install-apm.ps1 - Install the APM CLI from the global mise declaration (mise/mise.toml: github:microsoft/apm) and export its path to GITHUB_ENV
# Usage: pwsh -File tools/ci/install-apm.ps1   (after .github/actions/mise-setup with install: false)
# Output: APM_DIR=<directory containing apm.exe>
#
# mise/mise.toml is the host's global config, not this repository's mise.toml, so it is loaded the
# same way tools/ci/mise-verify.ps1 does: copied into a scratch MISE_CONFIG_DIR with mise.lock, then
# installed with --locked (the release zip is verified against the locked sha256). Installing any
# other APM in CI would make the lock the host generated (apm.lock.yaml) fail the content hash check.

[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\lib\common.ps1')

if (-not (Get-Command mise -ErrorAction SilentlyContinue)) { throw "mise が見つかりません（.github/actions/mise-setup で導入してください）" }

$repo    = Get-RepoRoot
$scratch = Join-Path ([IO.Path]::GetTempPath()) ('apm-ci-' + [guid]::NewGuid().ToString('N'))
$config  = Join-Path $scratch 'config'
$work    = Join-Path $scratch 'work'
New-Item -ItemType Directory -Force -Path $config, $work | Out-Null
Copy-Item (Join-Path $repo 'mise/mise.toml') (Join-Path $config 'config.toml') -Force
Copy-Item (Join-Path $repo 'mise/mise.lock') (Join-Path $config 'mise.lock') -Force

$env:MISE_CONFIG_DIR = $config
$env:MISE_GLOBAL_CONFIG_FILE = Join-Path $config 'config.toml'
Push-Location $work
try {
    Invoke-Native mise @('install', '--locked', 'github:microsoft/apm') -What 'mise install --locked github:microsoft/apm'
    $dir = (& mise where 'github:microsoft/apm' | Select-Object -First 1)
} finally {
    Pop-Location
}
$apm = Get-ChildItem -Path $dir -Recurse -Filter 'apm.exe' -ErrorAction SilentlyContinue |
       Select-Object -First 1 -ExpandProperty FullName
if (-not $apm) { throw "apm.exe が見つかりません: $dir" }

Write-Host "[ok] apm: $apm"
Invoke-Native $apm @('--version') -What 'apm --version'

if ($env:GITHUB_ENV) {
    "APM_DIR=" + (Split-Path $apm -Parent) | Out-File -FilePath $env:GITHUB_ENV -Append -Encoding utf8
}
