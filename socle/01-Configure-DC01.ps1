#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Socle DC01 : IP statique, renommage, AD DS + DNS (lab.local), NTP.
.DESCRIPTION
    A relancer 3 fois (le script detecte l'etape tout seul) :
      Passage 1 : IP + renommage            -> redemarrage automatique
      Passage 2 : roles + promotion du DC   -> redemarrage automatique
      Passage 3 : NTP + verification finale
    Prerequis : la carte NAT a ete supprimee (une seule carte, celle du reseau Partiel),
    et le compte Administrateur LOCAL a un mot de passe (il devient celui de l'admin du domaine).
.PARAMETER AdapterName
    Nom de la carte reseau a configurer. Inutile s'il n'y a qu'une seule carte active.
#>
[CmdletBinding()]
param(
    [string]$AdapterName
)

$ErrorActionPreference = "Stop"

$ComputerName = "DC01"
$IPAddress    = "192.168.56.10"
$PrefixLength = 24
$DNSServer    = "127.0.0.1"
$DomainName   = "lab.local"
$NetbiosName  = "LAB"

function Get-LabAdapter {
    param([string]$Name)
    if ($Name) {
        $A = Get-NetAdapter -Name $Name -ErrorAction SilentlyContinue
        if (-not $A) { throw "Carte reseau '$Name' introuvable." }
        return $A
    }
    $Up = @(Get-NetAdapter | Where-Object { $_.Status -eq "Up" })
    if ($Up.Count -eq 0) { throw "Aucune carte reseau active trouvee." }
    if ($Up.Count -gt 1) {
        $List = ($Up | ForEach-Object { "$($_.Name) [$($_.InterfaceDescription)]" }) -join " ; "
        throw "Plusieurs cartes actives : $List. Supprimez la carte NAT de la VM, ou relancez avec -AdapterName '<carte du reseau Partiel>'."
    }
    return $Up[0]
}

function Set-LabIP {
    param($Adapter, [string]$IP, [int]$Prefix, [string]$Dns)
    $Idx = $Adapter.InterfaceIndex
    $Current = @(Get-NetIPAddress -InterfaceIndex $Idx -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object { $_.IPAddress })
    if (-not (($Current.Count -eq 1) -and ($Current[0] -eq $IP))) {
        Write-Host "[*] Configuration de $IP/$Prefix sur '$($Adapter.Name)'..." -ForegroundColor Cyan
        Set-NetIPInterface -InterfaceIndex $Idx -Dhcp Disabled
        Get-NetIPAddress -InterfaceIndex $Idx -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
        New-NetIPAddress -InterfaceIndex $Idx -IPAddress $IP -PrefixLength $Prefix | Out-Null   # volontairement sans passerelle
    }
    Set-DnsClientServerAddress -InterfaceIndex $Idx -ServerAddresses $Dns
}

# 1. Reseau
$Adapter = Get-LabAdapter -Name $AdapterName
Set-LabIP -Adapter $Adapter -IP $IPAddress -Prefix $PrefixLength -Dns $DNSServer

# Autorise le ping (regle ICMPv4 echo, nom independant de la langue)
Enable-NetFirewallRule -Name "FPS-ICMP4-ERQ-In"

# 2. Renommage
if ($env:COMPUTERNAME -ne $ComputerName) {
    Write-Host "[*] Renommage en $ComputerName et redemarrage. Relancez ce script apres." -ForegroundColor Yellow
    Rename-Computer -NewName $ComputerName -Force -Restart
    exit
}

# 3. Roles + promotion
if ((Get-CimInstance Win32_ComputerSystem).Domain -ne $DomainName) {
    Write-Host "[*] Installation des roles AD-Domain-Services, DNS et GPMC..." -ForegroundColor Cyan
    $Feat = Install-WindowsFeature -Name AD-Domain-Services, DNS, GPMC -IncludeManagementTools
    if (-not $Feat.Success) { throw "Echec de l'installation des roles." }

    Write-Host "[*] Promotion en controleur de domaine pour $DomainName (redemarrage automatique)..." -ForegroundColor Cyan
    Write-Host "    Rappel : le mot de passe de l'Administrateur local deviendra celui de l'admin du domaine." -ForegroundColor Yellow
    $SafeModePwd = Read-Host -Prompt "Mot de passe DSRM (restauration AD)" -AsSecureString

    Install-ADDSForest `
        -DomainName $DomainName `
        -DomainNetbiosName $NetbiosName `
        -SafeModeAdministratorPassword $SafeModePwd `
        -InstallDns:$true `
        -Force
    exit
}

# 4. NTP : DC racine du lab isole = source de temps autonome (horloge locale), pas de pair externe
Write-Host "[*] Configuration de DC01 comme source de temps du domaine..." -ForegroundColor Cyan
w32tm /config /syncfromflags:no /reliable:yes /update | Out-Null
Restart-Service w32time

Write-Host "[OK] DC01 est operationnel. Lancez 04-Test-Socle.ps1 une fois SRV01 et CLIENT01 joints." -ForegroundColor Green
