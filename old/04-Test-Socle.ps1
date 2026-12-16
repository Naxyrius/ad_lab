#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Validation complete du socle avant le partiel (a lancer depuis DC01, SRV01 ou CLIENT01).
#>

$ExpectedDomain = "lab.local"
$HostsToCheck = @(
    @{ Name = "DC01";     IP = "192.168.56.10" },
    @{ Name = "SRV01";    IP = "192.168.56.20" },
    @{ Name = "CLIENT01"; IP = "192.168.56.30" }
)

function Write-Check ($Label, $Success, $Detail = "") {
    if ($Success) {
        Write-Host "[PASS] $Label $Detail" -ForegroundColor Green
    } else {
        Write-Host "[FAIL] $Label $Detail" -ForegroundColor Red
    }
}

Write-Host "=== RECETTE DU SOCLE LAB.LOCAL ($env:COMPUTERNAME) ===" -ForegroundColor Cyan

# 1. Appartenance au domaine
$CurrentDomain = (Get-CimInstance Win32_ComputerSystem).Domain
Write-Check "Domaine" ($CurrentDomain -eq $ExpectedDomain) "($CurrentDomain)"

# 2. Resolution DNS et connectivite des 3 machines
foreach ($H in $HostsToCheck) {
    $DnsRes = Resolve-DnsName -Name "$($H.Name).$ExpectedDomain" -Type A -ErrorAction SilentlyContinue
    $ResolvedIP = ($DnsRes | Select-Object -First 1).IPAddress
    Write-Check "DNS $($H.Name).$ExpectedDomain" ($ResolvedIP -eq $H.IP) "(Attendu: $($H.IP) | Obtenu: $ResolvedIP)"
    
    $PingOk = Test-Connection -ComputerName $H.IP -Count 1 -Quiet
    Write-Check "Ping $($H.Name) ($($H.IP))" $PingOk
}

# 3. Verification des enregistrements SRV Active Directory
$SrvRes = Resolve-DnsName -Name "_ldap._tcp.dc._msdcs.$ExpectedDomain" -Type SRV -ErrorAction SilentlyContinue
Write-Check "Enregistrement DNS SRV LDAP" ($null -ne $SrvRes)

# 4. Synchronisation horaire (NTP)
$TimeSource = (w32tm /query /source).Trim()
Write-Check "Source horaire NTP" ($TimeSource -match "DC01|Local CMOS|127\.0\.0\.1") "(Source: $TimeSource)"

# 5. Journal d'evenements Security actif
$SecSvc = (Get-Service -Name EventLog).Status -eq "Running"
Write-Check "Service Journal d'evenements (Security)" $SecSvc

# 6. Espace disque libre sur C: (> 10 Go)
$FreeGB = [math]::Round((Get-PSDrive C).Free / 1GB, 2)
Write-Check "Espace disque libre C:" ($FreeGB -gt 10) "($FreeGB Go libres)"

# 7. Controles specifiques selon la machine
if ($env:COMPUTERNAME -eq "DC01") {
    $AdSvc  = (Get-Service -Name NTDS -ErrorAction SilentlyContinue).Status -eq "Running"
    $DnsSvc = (Get-Service -Name DNS -ErrorAction SilentlyContinue).Status -eq "Running"
    Write-Check "Service Active Directory (NTDS)" $AdSvc
    Write-Check "Service DNS Server" $DnsSvc
}
elseif ($env:COMPUTERNAME -eq "SRV01") {
    $FsInstalled = (Get-WindowsFeature -Name FS-FileServer).Installed
    Write-Check "Role File Server (FS-FileServer)" $FsInstalled
}
