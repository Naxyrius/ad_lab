#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Recette du socle lab.local avant le partiel (a lancer sur DC01, SRV01 et CLIENT01).
.DESCRIPTION
    [PASS] ok, [FAIL] a corriger, [WARN] optionnel (ex. consoles RSAT sur CLIENT01).
    Couvre les controles de la consigne : domaine, DNS, jointures, consoles ADUC/GPMC,
    comptes administrateur, journal Security, espace disque, synchronisation horaire, isolement.
#>

$ExpectedDomain = "lab.local"
$DcName = "DC01"
$DcIP   = "192.168.56.10"
$HostsToCheck = @(
    @{ Name = "DC01";     IP = "192.168.56.10" },
    @{ Name = "SRV01";    IP = "192.168.56.20" },
    @{ Name = "CLIENT01"; IP = "192.168.56.30" }
)

$Script:Fails = 0

function Write-Check {
    param([string]$Label, [bool]$Success, [string]$Detail = "", [switch]$Optional)
    if ($Success) {
        Write-Host "[PASS] $Label $Detail" -ForegroundColor Green
    } elseif ($Optional) {
        Write-Host "[WARN] $Label $Detail" -ForegroundColor Yellow
    } else {
        $Script:Fails++
        Write-Host "[FAIL] $Label $Detail" -ForegroundColor Red
    }
}

$Me = $env:COMPUTERNAME
$MyEntry = $HostsToCheck | Where-Object { $_.Name -eq $Me } | Select-Object -First 1
Write-Host "=== RECETTE DU SOCLE LAB.LOCAL ($Me) ===" -ForegroundColor Cyan

# 1. Identite et reseau local
Write-Check "Nom de machine attendu (DC01/SRV01/CLIENT01)" ($null -ne $MyEntry) "($Me)"

$LocalIPs = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -notlike "127.*" -and $_.IPAddress -notlike "169.254.*" } |
    ForEach-Object { $_.IPAddress })
if ($MyEntry) {
    Write-Check "IP statique unique attendue" (($LocalIPs.Count -eq 1) -and ($LocalIPs[0] -eq $MyEntry.IP)) "(Attendu: $($MyEntry.IP) | Obtenu: $($LocalIPs -join ', '))"
}

$DhcpOn = @(Get-NetIPInterface -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.ConnectionState -eq "Connected" -and $_.Dhcp -eq "Enabled" })
Write-Check "Aucun DHCP actif" ($DhcpOn.Count -eq 0)

$DefaultRoutes = @(Get-NetRoute -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue)
Write-Check "Isolation : aucune passerelle par defaut (carte NAT supprimee)" ($DefaultRoutes.Count -eq 0)

$ExpectedDns = if ($Me -eq $DcName) { "127.0.0.1" } else { $DcIP }
$ClientDns = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    ForEach-Object { $_.ServerAddresses })
Write-Check "Serveur DNS configure ($ExpectedDns)" ($ClientDns -contains $ExpectedDns) "(Obtenu: $($ClientDns -join ', '))"

# 2. Appartenance au domaine
$CurrentDomain = (Get-CimInstance Win32_ComputerSystem).Domain
Write-Check "Domaine" ($CurrentDomain -eq $ExpectedDomain) "($CurrentDomain)"

# 3. Resolution DNS et ping des 3 machines
foreach ($H in $HostsToCheck) {
    $DnsRes = Resolve-DnsName -Name "$($H.Name).$ExpectedDomain" -Type A -ErrorAction SilentlyContinue
    $ResolvedIP = ($DnsRes | Select-Object -First 1).IPAddress
    Write-Check "DNS $($H.Name).$ExpectedDomain" ($ResolvedIP -eq $H.IP) "(Attendu: $($H.IP) | Obtenu: $ResolvedIP)"

    $PingOk = Test-Connection -ComputerName $H.IP -Count 1 -Quiet
    Write-Check "Ping $($H.Name) ($($H.IP))" $PingOk
}

# 4. Enregistrements SRV Active Directory
$SrvRes = Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$ExpectedDomain" -Type SRV -ErrorAction SilentlyContinue
Write-Check "Enregistrement DNS SRV LDAP" ($null -ne $SrvRes)

# 5. Synchronisation horaire
$TimeSource = (w32tm /query /source | Out-String).Trim()
if ($Me -eq $DcName) {
    Write-Check "Source horaire (DC racine : horloge locale)" ($TimeSource -match "Local CMOS|Free-running") "(Source: $TimeSource)"
} else {
    Write-Check "Source horaire = DC01" ($TimeSource -match $DcName) "(Source: $TimeSource)"
}

# 6. Journal Security
$EvtSvc = (Get-Service -Name EventLog).Status -eq "Running"
Write-Check "Service Journal d'evenements" $EvtSvc
try {
    $null = Get-WinEvent -LogName Security -MaxEvents 1 -ErrorAction Stop
    Write-Check "Lecture du journal Security" $true
} catch {
    Write-Check "Lecture du journal Security" $false "($($_.Exception.Message))"
}

# 7. Espace disque
$FreeGB = [math]::Round((Get-PSDrive C).Free / 1GB, 2)
Write-Check "Espace disque libre C: (> 10 Go)" ($FreeGB -gt 10) "($FreeGB Go libres)"

# 8. Consoles ADUC / GPMC
$HasAduc = Test-Path "$env:windir\System32\dsa.msc"
$HasGpmc = Test-Path "$env:windir\System32\gpmc.msc"
$ConsoleOptional = ($Me -ne $DcName)
if ($Me -ne "SRV01") {
    Write-Check "Console ADUC (dsa.msc)" $HasAduc -Optional:$ConsoleOptional
    Write-Check "Console GPMC (gpmc.msc)" $HasGpmc -Optional:$ConsoleOptional
}

# 9. Controles specifiques
if ($Me -eq $DcName) {
    $AdSvc  = (Get-Service -Name NTDS -ErrorAction SilentlyContinue).Status -eq "Running"
    $DnsSvc = (Get-Service -Name DNS -ErrorAction SilentlyContinue).Status -eq "Running"
    Write-Check "Service Active Directory (NTDS)" $AdSvc
    Write-Check "Service DNS Server" $DnsSvc

    # Administrateur du domaine : RID 500, independant de la langue (Administrateur / Administrator)
    try {
        $DomSid = (Get-ADDomain -ErrorAction Stop).DomainSID.Value
        $DomAdmin = Get-ADUser -Identity "$DomSid-500" -ErrorAction Stop
        Write-Check "Compte administrateur du domaine actif" ([bool]$DomAdmin.Enabled) "($($DomAdmin.SamAccountName))"
    } catch {
        Write-Check "Compte administrateur du domaine actif" $false "($($_.Exception.Message))"
    }
}
elseif ($Me -eq "SRV01") {
    $FsInstalled = (Get-WindowsFeature -Name FS-FileServer).Installed
    Write-Check "Role File Server (FS-FileServer)" ([bool]$FsInstalled)
}

# Administrateur local (pas de comptes locaux sur un DC)
if ($Me -ne $DcName) {
    try {
        $AdminsSid = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-544")
        $LocalAdmins = @(Get-LocalGroupMember -SID $AdminsSid -ErrorAction Stop |
            Where-Object { $_.ObjectClass -eq "User" -and $_.PrincipalSource -eq "Local" } |
            Where-Object { (Get-LocalUser -SID $_.SID -ErrorAction SilentlyContinue).Enabled })
        Write-Check "Compte administrateur local actif" ($LocalAdmins.Count -ge 1) "($(($LocalAdmins | ForEach-Object { $_.Name }) -join ', '))"
    } catch {
        $LocalEnabled = @(Get-LocalUser -ErrorAction SilentlyContinue | Where-Object { $_.Enabled })
        Write-Check "Compte administrateur local (appartenance non verifiable)" ($LocalEnabled.Count -ge 1) "(comptes locaux actifs: $(($LocalEnabled | ForEach-Object { $_.Name }) -join ', '))" -Optional
    }
}

# Bilan
Write-Host ""
if ($Script:Fails -eq 0) {
    Write-Host "=== SOCLE VALIDE sur $Me ===" -ForegroundColor Green
    Write-Host "Etape suivante : une fois les 3 machines validees, eteignez-les et prenez un snapshot de chacune au meme moment." -ForegroundColor Cyan
} else {
    Write-Host "=== $($Script:Fails) controle(s) en echec sur $Me ===" -ForegroundColor Red
}
