#Requires -Version 5.1
<#
.SYNOPSIS
    Cree un dossier partage par OU sur le serveur de fichiers (SRV01), avec droits NTFS et de partage.
.DESCRIPTION
    A lancer sur DC01, en administrateur du domaine : le dossier et le partage sont crees sur SRV01
    par PowerShell a distance (WinRM, active par defaut sur Windows Server).
    Pour chaque OU choisie :
      - un groupe de securite (GRP_<OU> par defaut) est utilise ou cree ;
      - un dossier <racine>\<nom> est cree sur le serveur ;
      - NTFS : Administrateurs + SYSTEM = Controle total, le groupe = Modification (ou Lecture) ;
      - Partage SMB : Administrateurs = Controle total, le groupe = Modifier (ou Lecture).
    Equivalent manuel : New-Item, icacls, New-SmbShare (voir le memo du README).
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

function Select-MultiFromList {
    param([string]$Title, [string[]]$Labels)
    Write-Host $Title -ForegroundColor Cyan
    for ($i = 0; $i -lt $Labels.Count; $i++) { Write-Host ("  [{0}] {1}" -f ($i + 1), $Labels[$i]) }
    while ($true) {
        $R = (Read-Host "Numeros separes par des virgules (ou 'tous')").Trim()
        if ($R -match '^(tous|all|\*)$') { return @(0..($Labels.Count - 1)) }
        $Idx = @()
        $Ok = $true
        foreach ($P in @($R -split '[,; ]+' | Where-Object { $_ })) {
            $N = 0
            if ([int]::TryParse($P, [ref]$N) -and $N -ge 1 -and $N -le $Labels.Count) { $Idx += ($N - 1) } else { $Ok = $false }
        }
        if ($Ok -and $Idx.Count -gt 0) { return @($Idx | Select-Object -Unique) }
        Write-Host "Saisie invalide." -ForegroundColor Yellow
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

function Get-OuList {
    $DomainDN = (Get-ADDomain).DistinguishedName
    return @(Get-ADOrganizationalUnit -Filter * | ForEach-Object {
        [pscustomobject]@{ Label = (Get-OuLabel $_.DistinguishedName $DomainDN); DN = $_.DistinguishedName }
    } | Sort-Object Label)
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

function ConvertTo-SafeName {
    param([string]$Text)
    return ((ConvertTo-Ascii $Text) -replace '[^A-Za-z0-9._\-]', '_')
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
    $Netbios = $Domain.NetBIOSName
    Write-Host "=== Creation de dossiers de partage par OU ===" -ForegroundColor Cyan

    $Server = Read-Default "Serveur de fichiers" "SRV01"
    try {
        $Remote = Invoke-OnServer -Server $Server -Script { $env:COMPUTERNAME }
        Write-Host "[OK] Connexion a $Remote" -ForegroundColor Green
    } catch {
        throw "Impossible de se connecter a $Server en PowerShell a distance : $($_.Exception.Message)"
    }

    $Root = Read-Default "Dossier racine des partages sur $Server" "C:\Partages"

    $Ous = Get-OuList
    if ($Ous.Count -eq 0) { throw "Aucune OU n'existe. Creez-en avec 01-New-OU.ps1." }
    $Sel = Select-MultiFromList -Title "Pour quelles OU creer un dossier de partage ?" -Labels @($Ous | ForEach-Object { $_.Label })

    $RightsIdx = Select-FromList -Title "Droits du groupe sur le dossier" -Labels @("Modification (lecture et ecriture)", "Lecture seule")
    if ($RightsIdx -eq 0) { $Rights = "Modify" } else { $Rights = "Read" }
    $Abe = Read-YesNo "Activer l'enumeration basee sur l'acces (chacun ne voit que les partages auxquels il a droit) ?" $true
    $Hidden = Read-YesNo "Partages masques (nom se terminant par `$) ?" $false

    $Done = @()
    foreach ($I in $Sel) {
        $Ou = $Ous[$I]
        Write-Host ""
        Write-Host "--- OU : $($Ou.Label) ---" -ForegroundColor Cyan

        $Leaf = ($Ou.Label -split '\\')[-1]
        $Folder = Read-Default "Nom du dossier" (ConvertTo-SafeName $Leaf)
        if ($Folder -notmatch '^[A-Za-z0-9._\-]{1,60}$') { Write-Host "[IGNORE] Nom de dossier invalide." -ForegroundColor Yellow; continue }
        $ShareName = $Folder
        if ($Hidden) { $ShareName = $Folder + '$' }
        $Path = $Root.TrimEnd('\') + '\' + $Folder   # pas de Join-Path : le lecteur peut ne pas exister sur DC01

        $GroupName = Read-Default "Groupe qui aura acces" ("GRP_" + (ConvertTo-SafeName $Leaf))
        $Group = $null
        try { $Group = Get-ADGroup -Identity $GroupName -ErrorAction Stop } catch { $Group = $null }
        if (-not $Group) {
            if (-not (Read-YesNo "Le groupe '$GroupName' n'existe pas. Le creer dans cette OU avec ses utilisateurs ?" $true)) {
                Write-Host "[IGNORE] Pas de groupe, OU ignoree." -ForegroundColor Yellow
                continue
            }
            New-ADGroup -Name $GroupName -SamAccountName $GroupName -GroupScope Global -GroupCategory Security -Path $Ou.DN
            $Group = Get-ADGroup -Identity $GroupName
            $Members = @(Get-ADUser -Filter * -SearchBase $Ou.DN -SearchScope Subtree)
            if ($Members.Count -gt 0) { Add-ADGroupMember -Identity $Group -Members $Members }
            Write-Host "[OK] Groupe $GroupName cree ($($Members.Count) membre(s))." -ForegroundColor Green
        }

        $Exists = Invoke-OnServer -Server $Server -Script { param($N) [bool](Get-SmbShare -Name $N -ErrorAction SilentlyContinue) } -Arguments @($ShareName)
        if ($Exists) {
            if (-not (Read-YesNo "Le partage '$ShareName' existe deja sur $Server. Le recreer ?" $false)) { continue }
        }

        $GroupAccount = "$Netbios\$($Group.SamAccountName)"
        $Result = Invoke-OnServer -Server $Server -Arguments @($Path, $ShareName, $GroupAccount, $Rights, $Abe) -Script {
            param($Path, $ShareName, $GroupAccount, $Rights, $Abe)
            $ErrorActionPreference = "Stop"
            if (-not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Path $Path -Force | Out-Null }

            # NTFS : SID connus (independants de la langue) + groupe du domaine
            if ($Rights -eq "Read") { $Perm = "RX" } else { $Perm = "M" }
            $GroupGrant = "{0}:(OI)(CI){1}" -f $GroupAccount, $Perm
            & icacls.exe $Path /inheritance:r /grant:r "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-18:(OI)(CI)F" $GroupGrant | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "icacls a echoue (code $LASTEXITCODE) sur $Path" }

            # Partage SMB
            $Admins = (New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-544")).Translate([System.Security.Principal.NTAccount]).Value
            if (Get-SmbShare -Name $ShareName -ErrorAction SilentlyContinue) { Remove-SmbShare -Name $ShareName -Force }
            $P = @{ Name = $ShareName; Path = $Path; FullAccess = $Admins }
            if ($Abe) { $P.FolderEnumerationMode = "AccessBased" }
            if ($Rights -eq "Read") { $P.ReadAccess = $GroupAccount } else { $P.ChangeAccess = $GroupAccount }
            New-SmbShare @P | Out-Null
            return "OK"
        }

        if ($Result -eq "OK") {
            Write-Host "[OK] \\$Server\$ShareName  ->  $Path  ($GroupAccount : $Rights)" -ForegroundColor Green
            $Done += [pscustomobject]@{ OU = $Ou.Label; Partage = "\\$Server\$ShareName"; Dossier = $Path; Groupe = $GroupAccount; Droits = $Rights }
        }
    }

    Write-Host ""
    Write-Host "=== Bilan : $($Done.Count) partage(s) cree(s) ===" -ForegroundColor Cyan
    if ($Done.Count -gt 0) {
        $Done | Format-Table -AutoSize
        Write-Host "Test depuis le poste client (session d'un membre du groupe, apres reconnexion) :" -ForegroundColor DarkGray
        Write-Host "  net use S: \\$Server\<partage>        ou        explorer \\$Server\<partage>" -ForegroundColor DarkGray
    }
}
catch {
    Write-Host "[ERREUR] $($_.Exception.Message)" -ForegroundColor Red
}
