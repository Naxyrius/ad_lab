#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Configuration du socle CLIENT01 : IP statique, DNS DC01, renommage et jointure lab.local.
#>

$ComputerName = "CLIENT01"
$IPAddress    = "192.168.56.30"
$PrefixLength = 24
$DNSServer    = "192.168.56.10"
$DomainName   = "lab.local"

# 1. Configuration IP et DNS
$Adapter = Get-NetAdapter | Where-Object { $_.Status -eq "Up" } | Select-Object -First 1
if (-not $Adapter) { throw "Aucune carte reseau active trouvee." }

$CurrentIP = (Get-NetIPAddress -InterfaceIndex $Adapter.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).IPAddress
if ($CurrentIP -ne $IPAddress) {
    Write-Host "[*] Configuration de l'IP $IPAddress/$PrefixLength et DNS $DNSServer..." -ForegroundColor Cyan
    Remove-NetIPAddress -InterfaceIndex $Adapter.InterfaceIndex -AddressFamily IPv4 -Confirm:$false -ErrorAction SilentlyContinue
    New-NetIPAddress -InterfaceIndex $Adapter.InterfaceIndex -IPAddress $IPAddress -PrefixLength $PrefixLength | Out-Null
}
Set-DnsClientServerAddress -InterfaceIndex $Adapter.InterfaceIndex -ServerAddresses $DNSServer

# 2. Verification rapide de la resolution DNS avant jointure
if (-not (Resolve-DnsName -Name $DomainName -ErrorAction SilentlyContinue)) {
    throw "Impossible de resoudre $DomainName via $DNSServer. Verifiez que DC01 est demarre."
}

# 3. Renommage et jointure au domaine
if ((Get-CimInstance Win32_ComputerSystem).Domain -ne $DomainName) {
    Write-Host "[*] Renommage en $ComputerName et jointure au domaine $DomainName..." -ForegroundColor Yellow
    $Cred = Get-Credential -UserName "LAB\Administrateur" -Message "Identifiants Administrateur du domaine"
    Add-Computer -DomainName $DomainName -NewName $ComputerName -Credential $Cred -Restart -Force
} else {
    w32tm /config /syncfromflags:domhier /update
    Restart-Service w32time
    w32tm /resync /force
    Write-Host "[OK] CLIENT01 est deja membre de $DomainName." -ForegroundColor Green
}
