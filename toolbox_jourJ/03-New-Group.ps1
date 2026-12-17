#Requires -Version 5.1
<#
.SYNOPSIS
    Cree un groupe de securite dans une OU et y ajoute des membres, de facon interactive.
.DESCRIPTION
    A lancer sur DC01, en administrateur du domaine.
    Equivalent : New-ADGroup -Name GRP_Compta -GroupScope Global -GroupCategory Security -Path "OU=Compta,DC=lab,DC=local"
                 Add-ADGroupMember -Identity GRP_Compta -Members jean.dupont
    Rappel (AGDLP) : comptes -> groupes Globaux -> groupes Domaine Local -> permissions.
    Pour un petit labo, un groupe Global recoit directement les droits sur le partage.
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

function ConvertTo-Ascii {
    param([string]$Text)
    $Decomposed = $Text.Normalize([Text.NormalizationForm]::FormD)
    $Sb = New-Object System.Text.StringBuilder
    foreach ($Ch in $Decomposed.ToCharArray()) {
        if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($Ch) -ne [Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$Sb.Append($Ch)
        }
    }
    return $Sb.ToString().Normalize([Text.NormalizationForm]::FormC)
}

function New-GroupName {
    param([string]$OuLabel)
    $Leaf = ($OuLabel -split '\\')[-1]
    if ($Leaf -like "(*") { $Leaf = "Groupe" }
    $S = (ConvertTo-Ascii $Leaf) -replace '[^A-Za-z0-9._\-]', '_'
    return "GRP_$S"
}

try {
    Import-Module ActiveDirectory
    Write-Host "=== Creation d'un groupe de securite ===" -ForegroundColor Cyan

    $Ou = Select-Ou -Title "Dans quelle OU creer le groupe ?" -IncludeRoot
    $Name = Read-Default "Nom du groupe" (New-GroupName $Ou.Label)
    if ($Name -notmatch '^[A-Za-z0-9._\- ]{1,64}$') { throw "Nom de groupe invalide (lettres, chiffres, . _ - et espaces, 64 max)." }

    $Group = $null
    try { $Group = Get-ADGroup -Identity $Name -ErrorAction Stop } catch { $Group = $null }

    if ($Group) {
        Write-Host "[EXISTE] Le groupe '$Name' existe deja : on ajoute seulement des membres." -ForegroundColor Yellow
    } else {
        $ScopeLabels = @(
            "Global (recommande : regroupe des utilisateurs)",
            "Domaine local (donne des droits sur une ressource)",
            "Universel (plusieurs domaines)"
        )
        $ScopeValues = @("Global", "DomainLocal", "Universal")
        $Scope = $ScopeValues[(Select-FromList -Title "Etendue du groupe" -Labels $ScopeLabels)]
        $Desc = Read-Host "Description (facultatif)"

        $P = @{
            Name           = $Name
            SamAccountName = $Name
            GroupScope     = $Scope
            GroupCategory  = "Security"
            Path           = $Ou.DN
        }
        if (-not [string]::IsNullOrWhiteSpace($Desc)) { $P.Description = $Desc.Trim() }
        New-ADGroup @P
        $Group = Get-ADGroup -Identity $Name
        Write-Host "[OK] Groupe cree : $($Group.DistinguishedName)" -ForegroundColor Green
    }

    $ModeLabels = @(
        "Tous les utilisateurs de l'OU choisie (et de ses sous-OU)",
        "Saisir des identifiants (separes par des virgules)",
        "Aucun membre pour l'instant"
    )
    $Mode = Select-FromList -Title "Membres a ajouter" -Labels $ModeLabels

    $Users = @()
    if ($Mode -eq 0) {
        if ($Ou.Label -eq "(racine du domaine)") {
            Write-Host "Choix impossible a la racine du domaine (comptes integres). Aucun membre ajoute." -ForegroundColor Yellow
        } else {
            $Users = @(Get-ADUser -Filter * -SearchBase $Ou.DN -SearchScope Subtree)
        }
    }
    elseif ($Mode -eq 1) {
        $Raw = Read-Host "Identifiants (ex: jean.dupont, marie.martin)"
        foreach ($Id in @($Raw -split "," | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
            try { $Users += Get-ADUser -Identity $Id -ErrorAction Stop }
            catch { Write-Host "[INTROUVABLE] $Id" -ForegroundColor Yellow }
        }
    }

    if ($Users.Count -gt 0) {
        Add-ADGroupMember -Identity $Group -Members $Users
        Write-Host "[OK] $($Users.Count) membre(s) ajoute(s)." -ForegroundColor Green
    }

    Write-Host ""
    Write-Host "=== Membres de $Name ===" -ForegroundColor Cyan
    Get-ADGroupMember -Identity $Group | Select-Object SamAccountName, Name, objectClass | Format-Table -AutoSize
    Write-Host "Rappel : un utilisateur deja connecte doit se deconnecter/reconnecter pour recevoir son nouveau groupe." -ForegroundColor DarkGray
}
catch {
    Write-Host "[ERREUR] $($_.Exception.Message)" -ForegroundColor Red
}
