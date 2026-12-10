# install-apm.ps1 - Check the APM CLI that mise installed from mise/mise.toml (github:microsoft/apm) and export its path to GITHUB_ENV
# Usage: pwsh -File tools/ci/install-apm.ps1   (after .github/actions/mise-setup with install_args: github:microsoft/apm)
# Output: APM_DIR=<directory containing apm.exe>
#
# The version comes from mise/mise.toml + mise.lock (release zip verified against its sha256),
# the same declaration the host uses. Installing a different APM in CI would make the lock
# that the host generated (apm.lock.yaml) fail the content hash check.

[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\lib\common.ps1')

$apm = Resolve-Apm
Write-Host "[ok] apm: $apm"
Invoke-Native $apm @('--version') -What 'apm --version'

if ($env:GITHUB_ENV) {
    "APM_DIR=" + (Split-Path $apm -Parent) | Out-File -FilePath $env:GITHUB_ENV -Append -Encoding utf8
}
