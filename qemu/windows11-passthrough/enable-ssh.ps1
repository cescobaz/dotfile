<#
  enable-ssh.ps1
  Enable the OpenSSH server in this Windows guest and authorize the Linux
  host's key, so the host can reach it with:
      ssh -p 2222 <winuser>@localhost
  (run.sh forwards host 127.0.0.1:2222 -> guest :22).

  Run in an ADMIN PowerShell. Easiest, with the host serving this folder
  (python -m http.server --cgi --bind 127.0.0.1 8000):
      irm http://10.0.2.2:8000/enable-ssh.ps1 | iex
  or after downloading it:
      powershell -ExecutionPolicy Bypass -File .\enable-ssh.ps1
#>

$ErrorActionPreference = 'Stop'

# Linux host public key (~/.ssh/id_ed25519.pub). Public, safe to embed.
$HostKey = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIP26gXJUDfwfXVqk88hRHiM0m3lwywjBSPxfA3CmM42l buro@arch-tower'

$isAdmin = ([Security.Principal.WindowsPrincipal] `
        [Security.Principal.WindowsIdentity]::GetCurrent()
).IsInRole([Security.Principal.WindowsBuiltinRole]::Administrator)
if (-not $isAdmin) { throw "Run this in an ADMIN PowerShell." }

# --- 1. Install + start sshd ---
$cap = Get-WindowsCapability -Online -Name 'OpenSSH.Server*'
if ($cap.State -ne 'Installed') {
    Write-Host "Installing OpenSSH Server..." -ForegroundColor Cyan
    Add-WindowsCapability -Online -Name $cap.Name | Out-Null
}
Set-Service sshd -StartupType Automatic
Start-Service sshd

# --- 2. Firewall: allow inbound 22 (QEMU NAT forwards into it) ---
# Windows usually files the QEMU NAT network as "Public", while the built-in
# OpenSSH rule may allow only Private/Domain. Force the rule on for every
# profile, whether we create it or it already exists.
if (-not (Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (sshd)' `
        -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 | Out-Null
}
Set-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -Enabled True -Profile Any -Action Allow

# --- 3. Authorize the host key ---
# Admin accounts read ONLY C:\ProgramData\ssh\administrators_authorized_keys,
# and sshd ignores it unless just Administrators + SYSTEM can access it.
$adminKeys = "$env:ProgramData\ssh\administrators_authorized_keys"
if (-not ((Test-Path $adminKeys) -and (Select-String -Path $adminKeys -SimpleMatch $HostKey -Quiet))) {
    Add-Content -Path $adminKeys -Value $HostKey -Encoding ascii
}
icacls $adminKeys /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null

# Also the per-user file, used if this account is ever made non-admin.
$userSsh = "$env:USERPROFILE\.ssh"
New-Item -ItemType Directory -Force -Path $userSsh | Out-Null
$userKeys = "$userSsh\authorized_keys"
if (-not ((Test-Path $userKeys) -and (Select-String -Path $userKeys -SimpleMatch $HostKey -Quiet))) {
    Add-Content -Path $userKeys -Value $HostKey -Encoding ascii
}

# --- 4. Report: what to check if the host still can't connect ---
Write-Host "`n--- Checks ---" -ForegroundColor Cyan
Get-Service sshd | Format-Table Name, Status, StartType -AutoSize
Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' |
    Format-Table Name, Enabled, Profile, Action -AutoSize
Get-NetConnectionProfile | Format-Table InterfaceAlias, NetworkCategory -AutoSize
$ips = Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -notlike '127.*' } | Select-Object -ExpandProperty IPAddress
Write-Host "Guest IPv4: $($ips -join ', ')  (QEMU forwards host:2222 to 10.0.2.15:22)"
$listening = Test-NetConnection -ComputerName localhost -Port 22 -InformationLevel Quiet `
    -WarningAction SilentlyContinue
Write-Host "sshd answers on localhost:22 inside Windows: $listening"

Write-Host "`nDone. From the Linux host:" -ForegroundColor Green
Write-Host "    ssh -p 2222 $env:USERNAME@localhost" -ForegroundColor Green
