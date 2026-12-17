#Requires -Version 5.1
<#
.SYNOPSIS
    Affiche un bilan du domaine : OU, utilisateurs, groupes, GPO liees et partages du serveur de fichiers.
.DESCRIPTION
    Lecture seule. A lancer sur DC01.
#>
$ErrorActionPreference = "Stop"

function Read-Default {
    param([string]$Prompt, [string]$Default = "")
    if ($Default) { $R = Read-Host "$Prompt [$Default]" } else { $R = Read-Host $Prompt }
    if ([string]::IsNullOrWhiteSpace($R)) { return $Default }
    return $R.Trim()
}

function Get-OuLabel {
    param([string]$DN, [string]$DomainDN)
    if ($DN -eq $DomainDN) { return "(racine du domaine)" }
    $Rel = $DN.Substring(0, $DN.Length - $DomainDN.Length).TrimEnd(",")
    $Parts = @(@($Rel -split ",") | ForEach-Object { $_ -replace '^(OU|CN)=', '' })
    [array]::Reverse($Parts)
    return ($Parts -join "\")
}

function Invoke-OnServer {
    param([string]$Server, [scriptblock]$Script, [object[]]$Arguments = @())
    $IsLocal = ($Server -eq $env:COMPUTERNAME) -or ($Server -like "$($env:COMPUTERNAME).*")
    if ($IsLocal) { return (& $Script @Arguments) }
    return (Invoke-Command -ComputerName $Server -ScriptBlock $Script -ArgumentList $Arguments)
}

try {
    Import-Module ActiveDirectory
    $Domain = Get-ADDomain
    $DomainDN = $Domain.DistinguishedName
    Write-Host "=== Domaine $($Domain.DNSRoot) ($($Domain.NetBIOSName)) ===" -ForegroundColor Cyan

    $Ous = @(Get-ADOrganizationalUnit -Filter * | ForEach-Object {
        [pscustomobject]@{ Label = (Get-OuLabel $_.DistinguishedName $DomainDN); DN = $_.DistinguishedName }
    } | Sort-Object Label)

    $HasGpo = [bool](Get-Module -ListAvailable -Name GroupPolicy)

    foreach ($Ou in $Ous) {
        Write-Host ""
        Write-Host "[OU] $($Ou.Label)" -ForegroundColor Green
        $Users = @(Get-ADUser -Filter * -SearchBase $Ou.DN -SearchScope OneLevel -Properties Enabled)
        foreach ($U in $Users) {
            if ($U.Enabled) { $State = "actif" } else { $State = "DESACTIVE" }
            Write-Host ("    utilisateur : {0,-22} {1} ({2})" -f $U.SamAccountName, $U.Name, $State)
        }
        $Groups = @(Get-ADGroup -Filter * -SearchBase $Ou.DN -SearchScope OneLevel)
        foreach ($G in $Groups) {
            $Members = @(Get-ADGroupMember -Identity $G | ForEach-Object { $_.SamAccountName })
            Write-Host ("    groupe      : {0}  [{1}]" -f $G.Name, ($Members -join ", ")) -ForegroundColor Yellow
        }
        if ($HasGpo) {
            Import-Module GroupPolicy
            foreach ($L in @((Get-GPInheritance -Target $Ou.DN).GpoLinks)) {
                Write-Host ("    GPO liee    : {0} (active : {1})" -f $L.DisplayName, $L.Enabled) -ForegroundColor Magenta
            }
        }
    }

    Write-Host ""
    $Server = Read-Default "Serveur de fichiers a interroger (vide = ignorer)" "SRV01"
    if ($Server) {
        try {
            $Shares = Invoke-OnServer -Server $Server -Script {
                Get-SmbShare | Where-Object { -not $_.Special } | Select-Object Name, Path, FolderEnumerationMode
            }
            Write-Host "=== Partages de $Server ===" -ForegroundColor Cyan
            if ($Shares) { $Shares | Select-Object Name, Path, FolderEnumerationMode | Format-Table -AutoSize } else { Write-Host "Aucun partage utilisateur." }
        } catch {
            Write-Host "[INFO] Serveur $Server injoignable en PowerShell a distance : $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
}
catch {
    Write-Host "[ERREUR] $($_.Exception.Message)" -ForegroundColor Red
}
