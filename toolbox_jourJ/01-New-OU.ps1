#Requires -Version 5.1
<#
.SYNOPSIS
    Cree une ou plusieurs unites d'organisation (OU), de facon interactive.
.DESCRIPTION
    A lancer sur DC01, en administrateur du domaine.
    Equivalent : New-ADOrganizationalUnit -Name "Compta" -Path "DC=lab,DC=local"
#>
$ErrorActionPreference = "Stop"

function Read-Default {
    param([string]$Prompt, [string]$Default = "")
    if ($Default) { $R = Read-Host "$Prompt [$Default]" } else { $R = Read-Host $Prompt }
    if ([string]::IsNullOrWhiteSpace($R)) { return $Default }
    return $R.Trim()
}

function Read-YesNo {
    param([string]$Prompt, [bool]$Default = $true)
    if ($Default) { $Hint = "O/n" } else { $Hint = "o/N" }
    while ($true) {
        $R = (Read-Host "$Prompt ($Hint)").Trim().ToLower()
        if ($R -eq "") { return $Default }
        if ($R -in @("o", "oui", "y", "yes")) { return $true }
        if ($R -in @("n", "non", "no")) { return $false }
    }
}

function Select-FromList {
    param([string]$Title, [string[]]$Labels)
    Write-Host $Title -ForegroundColor Cyan
    for ($i = 0; $i -lt $Labels.Count; $i++) { Write-Host ("  [{0}] {1}" -f ($i + 1), $Labels[$i]) }
    while ($true) {
        $R = Read-Host "Votre choix (numero)"
        $N = 0
        if ([int]::TryParse($R, [ref]$N) -and $N -ge 1 -and $N -le $Labels.Count) { return ($N - 1) }
        Write-Host "Choix invalide." -ForegroundColor Yellow
    }
}

function Get-OuLabel {
    param([string]$DN, [string]$DomainDN)
    if ($DN -eq $DomainDN) { return "(racine du domaine)" }
    $Rel = $DN.Substring(0, $DN.Length - $DomainDN.Length).TrimEnd(",")
    $Parts = @(@($Rel -split ",") | ForEach-Object { $_ -replace '^(OU|CN)=', '' })
    [array]::Reverse($Parts)
    return ($Parts -join "\")
}

function Select-Ou {
    param([string]$Title = "Choisissez une OU", [switch]$IncludeRoot)
    $DomainDN = (Get-ADDomain).DistinguishedName
    $Items = @(Get-ADOrganizationalUnit -Filter * | ForEach-Object {
        [pscustomobject]@{ Label = (Get-OuLabel $_.DistinguishedName $DomainDN); DN = $_.DistinguishedName }
    } | Sort-Object Label)
    if ($IncludeRoot) { $Items = @([pscustomobject]@{ Label = "(racine du domaine)"; DN = $DomainDN }) + $Items }
    if ($Items.Count -eq 0) { throw "Aucune OU n'existe. Creez-en une avec 01-New-OU.ps1." }
    $Index = Select-FromList -Title $Title -Labels @($Items | ForEach-Object { $_.Label })
    return $Items[$Index]
}

function Test-AdName {
    param([string]$Name)
    return ($Name -match '^[^,=+<>#;"\\/]+$')
}

function Test-OuExists {
    param([string]$DN)
    try { $null = Get-ADOrganizationalUnit -Identity $DN -ErrorAction Stop; return $true } catch { return $false }
}

try {
    Import-Module ActiveDirectory
    Write-Host "=== Creation d'unites d'organisation ===" -ForegroundColor Cyan
    $Created = @()

    do {
        $Parent = Select-Ou -Title "Ou creer la nouvelle OU ? (choisissez le parent)" -IncludeRoot
        $Raw = Read-Host "Nom(s) de la ou des OU a creer (separes par des virgules)"
        $Names = @($Raw -split "," | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if ($Names.Count -eq 0) {
            Write-Host "Aucun nom saisi." -ForegroundColor Yellow
        } else {
            $Protect = Read-YesNo "Proteger contre la suppression accidentelle ?" $true
            foreach ($Name in $Names) {
                if (-not (Test-AdName $Name)) {
                    Write-Host "[IGNORE] '$Name' : caracteres interdits (, = + < > # ; \ / `")." -ForegroundColor Yellow
                    continue
                }
                $DN = "OU=$Name,$($Parent.DN)"
                if (Test-OuExists $DN) {
                    Write-Host "[EXISTE] $DN" -ForegroundColor Yellow
                    continue
                }
                New-ADOrganizationalUnit -Name $Name -Path $Parent.DN -ProtectedFromAccidentalDeletion $Protect
                Write-Host "[OK] OU creee : $DN" -ForegroundColor Green
                $Created += $DN
            }
        }
    } while (Read-YesNo "Creer d'autres OU ?" $false)

    Write-Host ""
    Write-Host "=== Bilan : $($Created.Count) OU creee(s) ===" -ForegroundColor Cyan
    $Created | ForEach-Object { Write-Host "  $_" }
    Write-Host "Memo : retirer la protection avant suppression -> Set-ADOrganizationalUnit -Identity '<DN>' -ProtectedFromAccidentalDeletion `$false" -ForegroundColor DarkGray
}
catch {
    Write-Host "[ERREUR] $($_.Exception.Message)" -ForegroundColor Red
}
