# fastsh-guard.ps1 - block `fastsh update` from replacing the mise-managed binary
# Usage: pwsh -File tools/fastsh-guard.ps1 [-Lock] [-Unlock] [-Status]
#
# Why:
#   `fastsh update` swaps fastsh.exe in place (upstream has no opt-out), but the binary
#   is pinned by mise.lock. This script denies Delete + WriteData on the active fastsh.exe
#   and DeleteSubdirectoriesAndFiles on its version directory for the current user.
#   Rename/overwrite/unlink then fail with Access denied while read/execute still work.
#   (icacls' (D)/(W) shorthands also deny Synchronize, which blocks launching the exe,
#   so the rules are built with explicit FileSystemRights here.)
#   tools/apply.ps1 calls -Unlock before `mise install` and -Lock afterwards.
#   tools/verify-host.ps1 checks the lock in `fastsh-binary`.

[CmdletBinding()]
param(
    [switch]$Lock,
    [switch]$Unlock,
    [switch]$Status
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\common.ps1')

$installRoot = Join-Path $env:LOCALAPPDATA 'mise\installs\github-qwinkle-tee-fastsh'
$sidString = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$sid = [System.Security.Principal.SecurityIdentifier]::new($sidString)
$fileRights = [System.Security.AccessControl.FileSystemRights]::Delete -bor [System.Security.AccessControl.FileSystemRights]::WriteData
$dirRights = [System.Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles

function Get-FastshExes {
    if (-not (Test-Path $installRoot)) { return @() }
    return @(Get-ChildItem -Path $installRoot -Recurse -File -Filter 'fastsh.exe' -ErrorAction SilentlyContinue |
        Sort-Object FullName | Select-Object -ExpandProperty FullName)
}

function Get-ActiveFastshExe {
    $which = $null
    try { $which = (& mise which fastsh 2>$null | Select-Object -First 1) } catch {}
    if ($which -and (Test-Path -LiteralPath $which)) { return (Resolve-Path -LiteralPath $which).Path }
    return $null
}

function Test-DenyRule([string]$Path, [System.Security.AccessControl.FileSystemRights]$Rights) {
    $acl = Get-Acl -LiteralPath $Path
    $rules = $acl.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier])
    return @($rules | Where-Object {
            $_.IdentityReference.Value -eq $sidString -and
            $_.AccessControlType -eq [System.Security.AccessControl.AccessControlType]::Deny -and
            ($_.FileSystemRights -band $Rights) -eq $Rights
        }).Count -gt 0
}

function Test-Locked([string]$Exe) {
    $dir = Split-Path $Exe -Parent
    return (Test-DenyRule $Exe $fileRights) -and (Test-DenyRule $dir $dirRights)
}

function Set-DenyRule([string]$Path, [System.Security.AccessControl.FileSystemRights]$Rights) {
    $acl = Get-Acl -LiteralPath $Path
    foreach ($old in @($acl.Access | Where-Object {
                $_.AccessControlType -eq [System.Security.AccessControl.AccessControlType]::Deny -and
                $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value -eq $sidString
            })) {
        $acl.RemoveAccessRule($old) | Out-Null
    }
    $rule = [System.Security.AccessControl.FileSystemAccessRule]::new($sid, $Rights, [System.Security.AccessControl.AccessControlType]::Deny)
    $acl.AddAccessRule($rule)
    Set-Acl -LiteralPath $Path -AclObject $acl
}

function Remove-DenyRules([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $acl = Get-Acl -LiteralPath $Path
    $removed = $false
    foreach ($old in @($acl.Access | Where-Object {
                $_.AccessControlType -eq [System.Security.AccessControl.AccessControlType]::Deny -and
                $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value -eq $sidString
            })) {
        $acl.RemoveAccessRule($old) | Out-Null
        $removed = $true
    }
    if ($removed) { Set-Acl -LiteralPath $Path -AclObject $acl }
}

function Set-Lock([string]$Exe) {
    Set-DenyRule $Exe $fileRights
    Set-DenyRule (Split-Path $Exe -Parent) $dirRights
    if (-not (Test-Locked $Exe)) { throw "lock verification failed: $Exe" }
}

function Remove-Lock([string]$Exe) {
    Remove-DenyRules $Exe
    Remove-DenyRules (Split-Path $Exe -Parent)
}

if ($Unlock) {
    foreach ($exe in (Get-FastshExes)) {
        Remove-Lock $exe
        Write-Host "[ok] fastsh unlock: $exe"
    }
    exit 0
}

if ($Lock) {
    $active = Get-ActiveFastshExe
    if (-not $active) { Write-Host '[i] fastsh is not installed; skip lock'; exit 0 }
    Set-Lock $active
    Write-Host "[ok] fastsh update blocked (Deny Delete/Write): $active"
    exit 0
}

# default: status
$active = Get-ActiveFastshExe
if (-not $active) { Write-Host '[i] fastsh is not installed'; exit 0 }
if (Test-Locked $active) {
    Write-Host "[locked] $active"
    exit 0
}
Write-Host "[unlocked] $active"
exit 1
