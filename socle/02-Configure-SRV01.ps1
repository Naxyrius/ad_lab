#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Socle SRV01 : IP statique, DNS DC01, renommage + jointure lab.local, role File Server.
.DESCRIPTION
    A lancer 2 fois :
      Passage 1 : IP + renommage + jointure au domaine -> redemarrage automatique
      Passage 2 : role File Server + synchronisation horaire
    Prerequis : DC01 operationnel, carte NAT supprimee.
.PARAMETER AdapterName
    Nom de la carte reseau a configurer. Inutile s'il n'y a qu'une seule carte active.
#>
[CmdletBinding()]
param(
    [string]$AdapterName
)

$ErrorActionPreference = "Stop"

$ComputerName = "SRV01"
$IPAddress    = "192.168.56.20"
$PrefixLength = 24
$DNSServer    = "192.168.56.10"
$DomainName   = "lab.local"
$DomainAdmin  = "LAB\Administrateur"    # Compte admin du domaine (FR). En anglais : LAB\Administrator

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
Enable-NetFirewallRule -Name "FPS-ICMP4-ERQ-In"

# 2. Renommage + jointure en une passe
if ((Get-CimInstance Win32_ComputerSystem).Domain -ne $DomainName) {
    if (-not (Resolve-DnsName -Name $DomainName -ErrorAction SilentlyContinue)) {
        throw "Impossible de resoudre $DomainName via $DNSServer. Verifiez que DC01 est demarre et que 01-Configure-DC01.ps1 est termine."
    }
    Write-Host "[*] Renommage en $ComputerName et jointure a $DomainName (redemarrage automatique)..." -ForegroundColor Yellow
    $Cred = Get-Credential -UserName $DomainAdmin -Message "Identifiants Administrateur du domaine"
    Add-Computer -DomainName $DomainName -NewName $ComputerName -Credential $Cred -Restart -Force
    exit
}

# 3. Role File Server
Write-Host "[*] Installation du role File Server (FS-FileServer)..." -ForegroundColor Cyan
$Feat = Install-WindowsFeature -Name FS-FileServer -IncludeManagementTools
if (-not $Feat.Success) { throw "Echec de l'installation de FS-FileServer." }

# 4. Temps : hierarchie du domaine (DC01)
w32tm /config /syncfromflags:domhier /update | Out-Null
Restart-Service w32time
w32tm /resync /force | Out-Null

Write-Host "[OK] SRV01 est membre de $DomainName avec le role File Server." -ForegroundColor Green
