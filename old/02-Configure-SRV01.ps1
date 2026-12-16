#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Configuration du socle SRV01 : IP statique, renommage, jointure lab.local et role File Server.
    A executer en 2 passes (avant et apres la jointure au domaine).
#>

$ComputerName = "SRV01"
$IPAddress    = "192.168.56.20"
$PrefixLength = 24
$DNSServer    = "192.168.56.10"
$DomainName   = "lab.local"

# 1. Configuration IP et DNS pointant vers DC01
$Adapter = Get-NetAdapter | Where-Object { $_.Status -eq "Up" } | Select-Object -First 1
if (-not $Adapter) { throw "Aucune carte reseau active trouvee." }

$CurrentIP = (Get-NetIPAddress -InterfaceIndex $Adapter.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).IPAddress
if ($CurrentIP -ne $IPAddress) {
    Write-Host "[*] Configuration de l'IP $IPAddress/$PrefixLength et DNS $DNSServer..." -ForegroundColor Cyan
    Remove-NetIPAddress -InterfaceIndex $Adapter.InterfaceIndex -AddressFamily IPv4 -Confirm:$false -ErrorAction SilentlyContinue
    New-NetIPAddress -InterfaceIndex $Adapter.InterfaceIndex -IPAddress $IPAddress -PrefixLength $PrefixLength | Out-Null
}
Set-DnsClientServerAddress -InterfaceIndex $Adapter.InterfaceIndex -ServerAddresses $DNSServer

# 2. Renommage et jointure au domaine en une seule passe
if ((Get-CimInstance Win32_ComputerSystem).Domain -ne $DomainName) {
    Write-Host "[*] Renommage en $ComputerName et jointure au domaine $DomainName..." -ForegroundColor Yellow
    $Cred = Get-Credential -UserName "LAB\Administrateur" -Message "Identifiants Administrateur du domaine"
    Add-Computer -DomainName $DomainName -NewName $ComputerName -Credential $Cred -Restart -Force
    exit
}

# 3. Installation du role File Server (une fois membre du domaine)
Write-Host "[*] Installation du role File Server (FS-FileServer)..." -ForegroundColor Cyan
Install-WindowsFeature -Name FS-FileServer -IncludeManagementTools

# 4. Synchronisation horaire sur la hierarchie du domaine (DC01)
w32tm /config /syncfromflags:domhier /update
Restart-Service w32time
w32tm /resync /force

Write-Host "[OK] SRV01 est configure et membre de $DomainName." -ForegroundColor Green
