#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Configuration du socle DC01 : IP statique, renommage, AD DS, DNS (lab.local) et NTP.
    A executer en 2 passes (avant et apres le redemarrage de renommage).
#>

$ComputerName = "DC01"
$IPAddress    = "192.168.56.10"
$PrefixLength = 24
$DNSServer    = "127.0.0.1"
$DomainName   = "lab.local"
$NetbiosName  = "LAB"

# 1. Configuration IP statique (sans passerelle par defaut)
$Adapter = Get-NetAdapter | Where-Object { $_.Status -eq "Up" } | Select-Object -First 1
if (-not $Adapter) { throw "Aucune carte reseau active trouvee." }

$CurrentIP = (Get-NetIPAddress -InterfaceIndex $Adapter.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).IPAddress
if ($CurrentIP -ne $IPAddress) {
    Write-Host "[*] Configuration de l'adresse IP $IPAddress/$PrefixLength sur $($Adapter.Name)..." -ForegroundColor Cyan
    Remove-NetIPAddress -InterfaceIndex $Adapter.InterfaceIndex -AddressFamily IPv4 -Confirm:$false -ErrorAction SilentlyContinue
    New-NetIPAddress -InterfaceIndex $Adapter.InterfaceIndex -IPAddress $IPAddress -PrefixLength $PrefixLength | Out-Null
}
Set-DnsClientServerAddress -InterfaceIndex $Adapter.InterfaceIndex -ServerAddresses $DNSServer

# 2. Renommage de la machine si necessaire
if ($env:COMPUTERNAME -ne $ComputerName) {
    Write-Host "[*] Renommage de la machine en $ComputerName et redemarrage..." -ForegroundColor Yellow
    Rename-Computer -NewName $ComputerName -Force -Restart
    exit
}

# 3. Installation des roles AD DS et DNS
Write-Host "[*] Installation des roles AD-Domain-Services et DNS..." -ForegroundColor Cyan
Install-WindowsFeature -Name AD-Domain-Services, DNS -IncludeManagementTools

# 4. Promotion en Controleur de Domaine (foret lab.local)
if ((Get-CimInstance Win32_ComputerSystem).Domain -ne $DomainName) {
    Write-Host "[*] Promotion en controleur de domaine pour $DomainName..." -ForegroundColor Cyan
    $SafeModePwd = Read-Host -Prompt "Saisissez le mot de passe DSRM (restauration AD)" -AsSecureString
    
    Install-ADDSForest `
        -DomainName $DomainName `
        -DomainNetbiosName $NetbiosName `
        -SafeModeAdministratorPassword $SafeModePwd `
        -InstallDns:$true `
        -Force
} else {
    # 5. Configuration NTP autoritaire (PDC Emulator en environnement isole)
    Write-Host "[*] Configuration de DC01 comme source de temps fiable (NTP interne)..." -ForegroundColor Cyan
    w32tm /config /manualpeerlist:"127.0.0.1" /syncfromflags:manual /reliable:yes /update
    Restart-Service w32time
    Write-Host "[OK] DC01 est operationnel." -ForegroundColor Green
}
