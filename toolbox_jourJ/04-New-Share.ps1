#Requires -Version 5.1
<#
.SYNOPSIS
    Cree un dossier partage par OU sur le serveur de fichiers (SRV01), avec droits NTFS et de partage.
.DESCRIPTION
    A lancer sur DC01, en administrateur du domaine : le dossier et le partage sont crees sur SRV01
    par PowerShell a distance (WinRM, active par defaut sur Windows Server).

    Les noms de dossier, de groupes et la racine sont TOUJOURS demandes (suggestions modifiables).

    Modele simple (defaut) : un seul groupe par OU, en Modification ou en Lecture.

    Modele AGDLP (option) : pour chaque OU
      Utilisateurs -> groupe global (dans l'OU) -> groupe domaine local MODIFICATION
                                                -> groupe domaine local LECTURE <- groupe de lecture transverse (optionnel)

    NTFS : Administrateurs + SYSTEM = Controle total, groupe(s) en Modification / Lecture, heritage coupe.
    Partage SMB : Admins du domaine + Administrateurs = Controle total, groupe(s) en Modifier / Lecture,
    enumeration basee sur l'acces.

    Equivalent manuel : New-ADGroup, Add-ADGroupMember, New-Item, icacls, New-SmbShare (voir le memo du README).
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

function Get-AdGroupOrNull {
    param([string]$Name)
    try { return (Get-ADGroup -Identity $Name -ErrorAction Stop) } catch { return $null }
}

# Cree le groupe s'il manque ; renvoie le groupe et un indicateur de creation
function Confirm-Group {
    param([string]$Name, [string]$Scope, [string]$PathDN, [string]$Description)
    $G = Get-AdGroupOrNull $Name
    if ($G) { return [pscustomobject]@{ Group = $G; Created = $false } }
    New-ADGroup -Name $Name -SamAccountName $Name -GroupScope $Scope -GroupCategory Security -Path $PathDN -Description $Description
    return [pscustomobject]@{ Group = (Get-ADGroup -Identity $Name); Created = $true }
}

# Ajoute un membre (objet AD) a un groupe s'il n'y est pas deja
function Add-MemberSafe {
    param($Group, $Member)
    $Cur = Get-ADGroup -Identity $Group.SamAccountName -Properties Member
    if (@($Cur.Member) -contains $Member.DistinguishedName) { return $false }
    Add-ADGroupMember -Identity $Group -Members $Member
    return $true
}

try {
    Import-Module ActiveDirectory
    $Domain = Get-ADDomain
    $Netbios = $Domain.NetBIOSName
    Write-Host "=== Creation de dossiers de partage par OU ===" -ForegroundColor Cyan

    # --- serveur
    $Server = Read-Default "Serveur de fichiers" "SRV01"
    try {
        $Remote = Invoke-OnServer -Server $Server -Script { $env:COMPUTERNAME }
        Write-Host "[OK] Connexion a $Remote" -ForegroundColor Green
    } catch {
        throw "Impossible de se connecter a $Server en PowerShell a distance : $($_.Exception.Message)"
    }

    # --- racine : D:\Shares si un disque de donnees NTFS existe, sinon C:\Shares
    $HasD = Invoke-OnServer -Server $Server -Script {
        [bool](Get-Volume -DriveLetter D -ErrorAction SilentlyContinue | Where-Object { $_.DriveType -eq "Fixed" -and $_.FileSystemType -eq "NTFS" })
    }
    if ($HasD) { $DefaultRoot = "D:\Shares" } else { $DefaultRoot = "C:\Shares" }
    $Root = Read-Default "Dossier racine des partages sur $Server" $DefaultRoot

    # --- modele de droits
    $ModelIdx = Select-FromList -Title "Modele de droits" -Labels @(
        "Simple : un seul groupe par OU, en modification ou en lecture",
        "AGDLP : groupe global -> groupes domaine local (modification et lecture)"
    )
    $Agdlp = ($ModelIdx -eq 1)

    $Ous = Get-OuList
    if ($Ous.Count -eq 0) { throw "Aucune OU n'existe. Creez-en avec 01-New-OU.ps1." }
    $Sel = Select-MultiFromList -Title "Pour quelles OU creer un dossier de partage ?" -Labels @($Ous | ForEach-Object { $_.Label })

    $DlPathDN = $null          # $null = meme OU que le service
    $ReadAllGroup = $null
    $Rights = "Modify"
    if ($Agdlp) {
        $Pick = Select-FromList -Title "Ou ranger les groupes DL_ (domaine local) ?" -Labels (@("Dans l'OU du service (defaut)") + @($Ous | ForEach-Object { $_.Label }))
        if ($Pick -gt 0) { $DlPathDN = $Ous[$Pick - 1].DN }
        $RaName = Read-Default "Groupe global a lecture transverse sur tous les partages (nom exact, vide = aucun)" ""
        if ($RaName) {
            $ReadAllGroup = Get-AdGroupOrNull $RaName
            if (-not $ReadAllGroup) { Write-Host "[INFO] Groupe '$RaName' introuvable : pas de lecture transverse." -ForegroundColor Yellow }
        }
    } else {
        $RightsIdx = Select-FromList -Title "Droits du groupe sur le dossier" -Labels @("Modification (lecture et ecriture)", "Lecture seule")
        if ($RightsIdx -eq 1) { $Rights = "Read" }
    }
    $Abe = Read-YesNo "Activer l'enumeration basee sur l'acces (chacun ne voit que les partages auxquels il a droit) ?" $true
    $Hidden = Read-YesNo "Partages masques (nom se terminant par `$) ?" $false

    # Admins du domaine (nom localise resolu depuis le SID -512)
    $DomAdminsGroup = Get-ADGroup -Identity ($Domain.DomainSID.Value + "-512")
    $DomAdmins = "$Netbios\$($DomAdminsGroup.SamAccountName)"

    $Done = @()
    foreach ($I in $Sel) {
        $Ou = $Ous[$I]
        Write-Host ""
        Write-Host "--- OU : $($Ou.Label) ---" -ForegroundColor Cyan

        $Leaf = ($Ou.Label -split '\\')[-1]
        $Safe = ConvertTo-SafeName $Leaf
        $Folder = Read-Default "Nom du dossier / partage" $Safe
        if ($Folder -notmatch '^[A-Za-z0-9._\-]{1,60}$') { Write-Host "[IGNORE] Nom de dossier invalide." -ForegroundColor Yellow; continue }
        $ShareName = $Folder
        if ($Hidden) { $ShareName = $Folder + '$' }
        $Path = $Root.TrimEnd('\') + '\' + $Folder   # pas de Join-Path : le lecteur peut ne pas exister sur DC01

        $RwAccount = ""
        $RAccount = ""
        $Summary = ""

        if ($Agdlp) {
            $Metier = $Safe
            $GgName = Read-Default "Nom du groupe global (utilisateurs)" ("GG_" + $Safe)
            $RwName = Read-Default "Nom du groupe domaine local MODIFICATION" ("DL_" + $Safe + "_RW")
            $RName  = Read-Default "Nom du groupe domaine local LECTURE" ("DL_" + $Safe + "_R")
            $BadName = $false
            foreach ($Nm in @($GgName, $RwName, $RName)) { if ($Nm -notmatch '^[A-Za-z0-9._\-]{1,64}$') { $BadName = $true } }
            if ($BadName) { Write-Host "[IGNORE] Nom de groupe invalide." -ForegroundColor Yellow; continue }
            if ($DlPathDN) { $DlPath = $DlPathDN } else { $DlPath = $Ou.DN }

            # Groupe global du metier, alimente avec les utilisateurs de l'OU a la creation
            $Gg = Confirm-Group -Name $GgName -Scope "Global" -PathDN $Ou.DN -Description "Metier $Metier"
            if ($Gg.Created) {
                $Members = @(Get-ADUser -Filter * -SearchBase $Ou.DN -SearchScope Subtree)
                if ($Members.Count -gt 0) { Add-ADGroupMember -Identity $Gg.Group -Members $Members }
                Write-Host "[OK] $GgName cree ($($Members.Count) utilisateur(s) de l'OU)" -ForegroundColor Green
            } else {
                Write-Host "[EXISTE] $GgName (inchange)" -ForegroundColor Yellow
            }

            # Groupes de domaine local : droits sur la ressource
            $Rw = Confirm-Group -Name $RwName -Scope "DomainLocal" -PathDN $DlPath -Description "Acces en modification au partage $Metier"
            $Rd = Confirm-Group -Name $RName  -Scope "DomainLocal" -PathDN $DlPath -Description "Acces en lecture au partage $Metier"
            if ($Rw.Created) { Write-Host "[OK] $RwName cree" -ForegroundColor Green }
            if ($Rd.Created) { Write-Host "[OK] $RName cree" -ForegroundColor Green }

            # Imbrication AGDLP
            if (Add-MemberSafe -Group $Rw.Group -Member $Gg.Group) { Write-Host "[OK] $GgName -> $RwName" -ForegroundColor Green }
            if ($ReadAllGroup -and ($ReadAllGroup.SamAccountName -ne $GgName)) {
                if (Add-MemberSafe -Group $Rd.Group -Member $ReadAllGroup) { Write-Host "[OK] $($ReadAllGroup.SamAccountName) -> $RName" -ForegroundColor Green }
            }

            $RwAccount = "$Netbios\$RwName"
            $RAccount = "$Netbios\$RName"
            $Summary = "$GgName > $RwName (M) / $RName (R)"
        }
        else {
            $GroupName = Read-Default "Groupe qui aura acces" ("GG_" + $Safe)
            $Group = Get-AdGroupOrNull $GroupName
            if (-not $Group) {
                if (-not (Read-YesNo "Le groupe '$GroupName' n'existe pas. Le creer dans cette OU avec ses utilisateurs ?" $true)) {
                    Write-Host "[IGNORE] Pas de groupe, OU ignoree." -ForegroundColor Yellow
                    continue
                }
                $Gx = Confirm-Group -Name $GroupName -Scope "Global" -PathDN $Ou.DN -Description "Acces au partage $Folder"
                $Group = $Gx.Group
                $Members = @(Get-ADUser -Filter * -SearchBase $Ou.DN -SearchScope Subtree)
                if ($Members.Count -gt 0) { Add-ADGroupMember -Identity $Group -Members $Members }
                Write-Host "[OK] Groupe $GroupName cree ($($Members.Count) membre(s))." -ForegroundColor Green
            }
            if ($Rights -eq "Read") { $RAccount = "$Netbios\$($Group.SamAccountName)" } else { $RwAccount = "$Netbios\$($Group.SamAccountName)" }
            $Summary = "$($Group.SamAccountName) ($Rights)"
        }

        $Exists = Invoke-OnServer -Server $Server -Script { param($N) [bool](Get-SmbShare -Name $N -ErrorAction SilentlyContinue) } -Arguments @($ShareName)
        if ($Exists) {
            if (-not (Read-YesNo "Le partage '$ShareName' existe deja sur $Server. Le recreer ?" $false)) { continue }
        }

        $Result = Invoke-OnServer -Server $Server -Arguments @($Path, $ShareName, $RwAccount, $RAccount, $DomAdmins, $Abe) -Script {
            param($Path, $ShareName, $RwAccount, $RAccount, $DomAdmins, $Abe)
            $ErrorActionPreference = "Stop"
            if (-not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Path $Path -Force | Out-Null }

            # NTFS : SID connus (independants de la langue) + groupes du domaine, heritage coupe
            $Grants = @("*S-1-5-32-544:(OI)(CI)F", "*S-1-5-18:(OI)(CI)F")
            if ($RwAccount) { $Grants += ("{0}:(OI)(CI)M" -f $RwAccount) }
            if ($RAccount)  { $Grants += ("{0}:(OI)(CI)RX" -f $RAccount) }
            & icacls.exe $Path /inheritance:r /grant:r @Grants | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "icacls a echoue (code $LASTEXITCODE) sur $Path" }

            # Partage SMB
            $Admins = (New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-544")).Translate([System.Security.Principal.NTAccount]).Value
            $Full = @($Admins)
            if ($DomAdmins) { $Full += $DomAdmins }
            if (Get-SmbShare -Name $ShareName -ErrorAction SilentlyContinue) { Remove-SmbShare -Name $ShareName -Force }
            $P = @{ Name = $ShareName; Path = $Path; FullAccess = $Full }
            if ($Abe) { $P.FolderEnumerationMode = "AccessBased" }
            if ($RwAccount) { $P.ChangeAccess = $RwAccount }
            if ($RAccount)  { $P.ReadAccess = $RAccount }
            New-SmbShare @P | Out-Null
            return "OK"
        }

        if ($Result -eq "OK") {
            Write-Host "[OK] \\$Server\$ShareName  ->  $Path" -ForegroundColor Green
            $Done += [pscustomobject]@{ OU = $Ou.Label; Partage = "\\$Server\$ShareName"; Dossier = $Path; Droits = $Summary }
        }
    }

    Write-Host ""
    Write-Host "=== Bilan : $($Done.Count) partage(s) cree(s) ===" -ForegroundColor Cyan
    if ($Done.Count -gt 0) {
        $Done | Format-Table -AutoSize
        Write-Host "Test depuis le poste client (session d'un membre du groupe, apres reconnexion) :" -ForegroundColor DarkGray
        Write-Host "  net use S: \\$Server\<partage>        ou        explorer \\$Server\<partage>" -ForegroundColor DarkGray
        Write-Host "Controle cote serveur : Get-SmbShareAccess -Name <partage> ; icacls <dossier>" -ForegroundColor DarkGray
    }
}
catch {
    Write-Host "[ERREUR] $($_.Exception.Message)" -ForegroundColor Red
}
