#Requires -Version 5.1
<#
.SYNOPSIS
    Cree un ou plusieurs utilisateurs du domaine dans une OU, de facon interactive.
.DESCRIPTION
    A lancer sur DC01, en administrateur du domaine.
    Equivalent : New-ADUser -Name "Jean DUPONT" -SamAccountName jean.dupont -Path "OU=Compta,DC=lab,DC=local" `
                 -AccountPassword (Read-Host -AsSecureString) -Enabled $true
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

function New-LoginName {
    param([string]$First, [string]$Last)
    $S = (ConvertTo-Ascii "$First.$Last").ToLower()
    $S = $S -replace '[^a-z0-9.\-]', ''
    if ($S.Length -gt 20) { $S = $S.Substring(0, 20) }
    return $S.TrimEnd(".")
}

function Read-NewPassword {
    while ($true) {
        $P1 = Read-Host "Mot de passe" -AsSecureString
        $P2 = Read-Host "Confirmez le mot de passe" -AsSecureString
        $A = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($P1))
        $B = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($P2))
        if (($A.Length -gt 0) -and ($A -eq $B)) { return $P1 }
        Write-Host "Mot de passe vide ou differents, recommencez." -ForegroundColor Yellow
    }
}

try {
    Import-Module ActiveDirectory
    $Dns = (Get-ADDomain).DNSRoot
    Write-Host "=== Creation d'utilisateurs ===" -ForegroundColor Cyan

    $Ou = Select-Ou -Title "Dans quelle OU creer les utilisateurs ?" -IncludeRoot

    # Groupe optionnel (hors groupes integres)
    $Group = $null
    $Groups = @(Get-ADGroup -Filter * | Where-Object {
        $_.DistinguishedName -notmatch ',CN=(Builtin|Users),' -and $_.GroupCategory -eq "Security"
    } | Sort-Object Name)
    if (($Groups.Count -gt 0) -and (Read-YesNo "Ajouter les nouveaux utilisateurs a un groupe ?" $false)) {
        $Gi = Select-FromList -Title "Choisissez le groupe" -Labels @($Groups | ForEach-Object { $_.Name })
        $Group = $Groups[$Gi]
    }

    $MustChange = Read-YesNo "Imposer le changement du mot de passe a la premiere connexion ?" $false

    $Pwd = $null
    $KeepPwd = $false
    $Created = @()

    do {
        $First = Read-Host "Prenom"
        $Last  = Read-Host "Nom"
        if ([string]::IsNullOrWhiteSpace($First) -or [string]::IsNullOrWhiteSpace($Last)) {
            Write-Host "Prenom et nom obligatoires." -ForegroundColor Yellow
            continue
        }
        $First = $First.Trim()
        $Last  = $Last.Trim()

        $Sam = Read-Default "Identifiant de connexion" (New-LoginName $First $Last)
        if ($Sam -notmatch '^[A-Za-z0-9._\-]{1,20}$') {
            Write-Host "Identifiant invalide (1 a 20 caracteres : lettres, chiffres, . _ -)." -ForegroundColor Yellow
            continue
        }
        if (Get-ADUser -Filter "SamAccountName -eq '$Sam'") {
            Write-Host "[EXISTE] L'identifiant '$Sam' est deja utilise." -ForegroundColor Yellow
            continue
        }

        if (-not ($Pwd -and $KeepPwd)) {
            $Pwd = Read-NewPassword
            $KeepPwd = Read-YesNo "Reutiliser ce mot de passe pour les utilisateurs suivants ?" $true
        }

        $Display = "$First $($Last.ToUpper())"
        try {
            New-ADUser -Name $Display -GivenName $First -Surname $Last -DisplayName $Display `
                -SamAccountName $Sam -UserPrincipalName "$Sam@$Dns" -Path $Ou.DN `
                -AccountPassword $Pwd -Enabled $true -ChangePasswordAtLogon $MustChange
            if ($Group) { Add-ADGroupMember -Identity $Group -Members $Sam }
            Write-Host "[OK] $Display ($Sam@$Dns) cree dans $($Ou.Label)" -ForegroundColor Green
            $Created += [pscustomobject]@{ Identifiant = $Sam; Nom = $Display; OU = $Ou.Label; Groupe = $(if ($Group) { $Group.Name } else { "" }) }
        }
        catch {
            Write-Host "[ERREUR] $($_.Exception.Message)" -ForegroundColor Red
            Write-Host "Causes frequentes : mot de passe non conforme a la politique (longueur, complexite), ou nom deja pris dans cette OU." -ForegroundColor Yellow
            $Pwd = $null
        }
    } while (Read-YesNo "Creer un autre utilisateur ?" $true)

    Write-Host ""
    Write-Host "=== Bilan : $($Created.Count) utilisateur(s) cree(s) ===" -ForegroundColor Cyan
    if ($Created.Count -gt 0) { $Created | Format-Table -AutoSize }
}
catch {
    Write-Host "[ERREUR] $($_.Exception.Message)" -ForegroundColor Red
}
