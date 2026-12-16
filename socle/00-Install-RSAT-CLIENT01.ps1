#Requires -RunAsAdministrator
<#
.SYNOPSIS
    OPTIONNEL - CLIENT01 : installe les consoles ADUC et GPMC (RSAT) sur Windows 11.
.DESCRIPTION
    A lancer AVANT de supprimer la carte NAT : sous Windows 10/11, RSAT est une
    "fonctionnalite a la demande" telechargee via Windows Update (acces Internet requis).
    Inutile si vous utilisez les consoles ADUC/GPMC directement depuis DC01.
#>

$ErrorActionPreference = "Stop"

$Capabilities = @(
    "Rsat.ActiveDirectory.DS-LDS.Tools~~~~0.0.1.0",   # Utilisateurs et ordinateurs AD (dsa.msc)
    "Rsat.GroupPolicy.Management.Tools~~~~0.0.1.0"    # Gestion des strategies de groupe (gpmc.msc)
)

foreach ($Cap in $Capabilities) {
    $State = (Get-WindowsCapability -Online -Name $Cap).State
    if ($State -eq "Installed") {
        Write-Host "[OK] Deja installe : $Cap" -ForegroundColor Green
        continue
    }
    Write-Host "[*] Installation de $Cap (necessite Internet / Windows Update)..." -ForegroundColor Cyan
    Add-WindowsCapability -Online -Name $Cap | Out-Null
    Write-Host "[OK] $Cap installe." -ForegroundColor Green
}

Write-Host "[OK] Consoles RSAT pretes. Vous pouvez maintenant supprimer la carte NAT de la VM." -ForegroundColor Green
