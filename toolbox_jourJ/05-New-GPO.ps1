#Requires -Version 5.1
<#
.SYNOPSIS
    Cree une GPO (parametres utilisateur courants), la lie a une OU, de facon interactive.
.DESCRIPTION
    A lancer sur DC01, en administrateur du domaine.
    Parametres proposes (tous en CONFIGURATION UTILISATEUR : ils s'appliquent aux utilisateurs
    de l'OU liee, quel que soit l'emplacement de leur poste) :
      - lecteur reseau mappe vers un partage (preference de strategie de groupe)
      - interdire le Panneau de configuration / Parametres
      - interdire l'invite de commandes
      - interdire le Gestionnaire des taches
      - verrouillage automatique apres inactivite
      - masquer et bloquer le lecteur C:
    Les strategies de CONFIGURATION ORDINATEUR ne sont pas proposees : un ordinateur dans le conteneur
    par defaut "Computers" ne recoit pas les GPO liees a une OU (voir le memo du README).
    Equivalent manuel : New-GPO, Set-GPRegistryValue, New-GPLink.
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

# Fusionne des blocs "[{CSE}{outil}]" dans l'attribut gPCUserExtensionNames (tri ordinal, sans doublon)
function Merge-GpoExtensionNames {
    param([string]$Current, [string[]]$Add)
    $List = New-Object System.Collections.Generic.List[string]
    foreach ($M in [regex]::Matches($Current, '\[[^\]]+\]')) {
        if (-not $List.Contains($M.Value)) { $List.Add($M.Value) }
    }
    foreach ($A in $Add) {
        if (-not $List.Contains($A)) { $List.Add($A) }
    }
    $Arr = $List.ToArray()
    [Array]::Sort($Arr, [StringComparer]::Ordinal)
    return (-join $Arr)
}

# Genere (ou complete) le fichier Drives.xml d'une preference "Lecteurs mappes"
function New-GppDriveXml {
    param([string]$Letter, [string]$Unc, [string]$Label, [string]$ExistingXml = "")
    $Letter = $Letter.ToUpper()
    $Name = $Letter + ":"
    $Stamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $Uid = "{" + [guid]::NewGuid().ToString().ToUpper() + "}"

    $Doc = New-Object System.Xml.XmlDocument
    if ($ExistingXml) {
        $Doc.LoadXml($ExistingXml)
    } else {
        [void]$Doc.AppendChild($Doc.CreateXmlDeclaration("1.0", "utf-8", $null))
        $Root = $Doc.CreateElement("Drives")
        $Root.SetAttribute("clsid", "{8FDDCC1A-0C3C-43cd-A6B4-71A6DF20DA8C}")
        [void]$Doc.AppendChild($Root)
    }
    $Root = $Doc.DocumentElement

    # remplace une eventuelle entree existante pour la meme lettre
    foreach ($Old in @($Root.SelectNodes("Drive"))) {
        if ($Old.GetAttribute("name") -eq $Name) { [void]$Root.RemoveChild($Old) }
    }

    $Drive = $Doc.CreateElement("Drive")
    $Drive.SetAttribute("clsid", "{935D1B74-9CB8-4e3c-9914-7DD559B7A417}")
    $Drive.SetAttribute("name", $Name)
    $Drive.SetAttribute("status", $Name)
    $Drive.SetAttribute("image", "2")
    $Drive.SetAttribute("changed", $Stamp)
    $Drive.SetAttribute("uid", $Uid)

    $Props = $Doc.CreateElement("Properties")
    $Props.SetAttribute("action", "U")
    $Props.SetAttribute("thisDrive", "NOCHANGE")
    $Props.SetAttribute("allDrives", "NOCHANGE")
    $Props.SetAttribute("userName", "")
    $Props.SetAttribute("path", $Unc)
    $Props.SetAttribute("label", $Label)
    $Props.SetAttribute("persistent", "1")
    $Props.SetAttribute("useLetter", "1")
    $Props.SetAttribute("letter", $Letter)

    [void]$Drive.AppendChild($Props)
    [void]$Root.AppendChild($Drive)
    return $Doc.OuterXml
}

# Ecrit la preference dans SYSVOL et declare l'extension cote client dans l'annuaire
function Add-GppDriveMap {
    param($Gpo, [string]$Letter, [string]$Unc, [string]$Label, [string]$DomainDN, [string]$Dns)
    $Guid = "{" + $Gpo.Id.ToString().ToUpper() + "}"
    $GpoRoot = "\\$Dns\SYSVOL\$Dns\Policies\$Guid"
    $Dir = "$GpoRoot\User\Preferences\Drives"
    if (-not (Test-Path $Dir)) { New-Item -ItemType Directory -Path $Dir -Force | Out-Null }
    $File = "$Dir\Drives.xml"

    $Existing = ""
    if (Test-Path $File) { $Existing = [IO.File]::ReadAllText($File) }
    $Xml = New-GppDriveXml -Letter $Letter -Unc $Unc -Label $Label -ExistingXml $Existing
    [IO.File]::WriteAllText($File, $Xml, (New-Object System.Text.UTF8Encoding($false)))

    # Annuaire : extensions clientes (Drive Maps) + numero de version utilisateur (+1)
    $GpoDN = "CN=$Guid,CN=Policies,CN=System,$DomainDN"
    $Obj = Get-ADObject -Identity $GpoDN -Properties versionNumber, gPCUserExtensionNames
    $NewVer = [int]$Obj.versionNumber + 65536
    $NewExt = Merge-GpoExtensionNames -Current ([string]$Obj.gPCUserExtensionNames) -Add @(
        "[{00000000-0000-0000-0000-000000000000}{2EA1A81B-48E5-45E9-8BB7-A6E3AC170006}]",
        "[{5794DAFD-BE60-433f-88A2-1A31939AC01F}{2EA1A81B-48E5-45E9-8BB7-A6E3AC170006}]"
    )
    Set-ADObject -Identity $GpoDN -Replace @{ versionNumber = $NewVer; gPCUserExtensionNames = $NewExt }

    # GPT.INI : meme numero de version
    $Ini = "$GpoRoot\GPT.INI"
    $Txt = [IO.File]::ReadAllText($Ini)
    if ($Txt -match '(?m)^Version=\d+') { $Txt = $Txt -replace '(?m)^Version=\d+', "Version=$NewVer" }
    else { $Txt = $Txt.TrimEnd() + "`r`nVersion=$NewVer`r`n" }
    [IO.File]::WriteAllText($Ini, $Txt, [System.Text.Encoding]::ASCII)
}

try {
    Import-Module ActiveDirectory
    Import-Module GroupPolicy
    $Domain = Get-ADDomain
    $DomainDN = $Domain.DistinguishedName
    $Dns = $Domain.DNSRoot
    Write-Host "=== Creation d'une GPO (configuration utilisateur) ===" -ForegroundColor Cyan

    $Ou = Select-Ou -Title "Sur quelle OU lier la GPO ?" -IncludeRoot
    $Leaf = ($Ou.Label -split '\\')[-1]
    if ($Leaf -like "(*") { $Leaf = "Domaine" }
    $GpoName = Read-Default "Nom de la GPO" ("GPO_" + ($Leaf -replace '\s', '_'))

    $Labels = @(
        "Lecteur reseau mappe vers un partage (preference)",
        "Interdire le Panneau de configuration et les Parametres",
        "Interdire l'invite de commandes",
        "Interdire le Gestionnaire des taches",
        "Verrouillage automatique apres inactivite (ecran de veille protege)",
        "Masquer et bloquer le lecteur C: dans l'Explorateur"
    )
    $Sel = Select-MultiFromList -Title "Parametres a inclure dans la GPO" -Labels $Labels

    # Questions propres a certains parametres
    if ($Sel -contains 0) {
        $Letter = (Read-Default "Lettre du lecteur reseau" "S").Substring(0, 1).ToUpper()
        if ($Letter -notmatch '^[D-Z]$') { throw "Lettre invalide (D a Z)." }
        $Unc = Read-Default "Chemin UNC du partage" ("\\SRV01\" + ($Leaf -replace '\s', '_'))
        if ($Unc -notmatch '^\\\\[^\\]+\\[^\\]+') { throw "Chemin UNC invalide (attendu : \\serveur\partage)." }
        $DriveLabel = Read-Default "Nom affiche du lecteur" $Leaf
    }
    if ($Sel -contains 4) {
        $Min = 0
        if (-not [int]::TryParse((Read-Default "Delai d'inactivite en minutes" "10"), [ref]$Min) -or $Min -lt 1) { throw "Delai invalide." }
    }

    # Creation ou reutilisation de la GPO
    $Gpo = Get-GPO -Name $GpoName -ErrorAction SilentlyContinue
    if ($Gpo) {
        if (-not (Read-YesNo "La GPO '$GpoName' existe deja. Y ajouter ces parametres ?" $true)) { return }
    } else {
        $Gpo = New-GPO -Name $GpoName -Comment "Creee par toolbox_jourJ/05-New-GPO.ps1"
        Write-Host "[OK] GPO creee : $GpoName" -ForegroundColor Green
    }

    # Parametres du registre (strategies)
    $Pol = "HKCU\Software\Microsoft\Windows\CurrentVersion\Policies"
    if ($Sel -contains 1) { Set-GPRegistryValue -Name $GpoName -Key "$Pol\Explorer" -ValueName "NoControlPanel" -Type DWord -Value 1 | Out-Null }
    if ($Sel -contains 2) { Set-GPRegistryValue -Name $GpoName -Key "HKCU\Software\Policies\Microsoft\Windows\System" -ValueName "DisableCMD" -Type DWord -Value 1 | Out-Null }
    if ($Sel -contains 3) { Set-GPRegistryValue -Name $GpoName -Key "$Pol\System" -ValueName "DisableTaskMgr" -Type DWord -Value 1 | Out-Null }
    if ($Sel -contains 4) {
        $Desk = "HKCU\Software\Policies\Microsoft\Windows\Control Panel\Desktop"
        Set-GPRegistryValue -Name $GpoName -Key $Desk -ValueName "ScreenSaveActive"    -Type String -Value "1" | Out-Null
        Set-GPRegistryValue -Name $GpoName -Key $Desk -ValueName "ScreenSaveTimeOut"   -Type String -Value ([string]($Min * 60)) | Out-Null
        Set-GPRegistryValue -Name $GpoName -Key $Desk -ValueName "ScreenSaverIsSecure" -Type String -Value "1" | Out-Null
        Set-GPRegistryValue -Name $GpoName -Key $Desk -ValueName "SCRNSAVE.EXE"        -Type String -Value "scrnsave.scr" | Out-Null
    }
    if ($Sel -contains 5) {
        Set-GPRegistryValue -Name $GpoName -Key "$Pol\Explorer" -ValueName "NoDrives"      -Type DWord -Value 4 | Out-Null
        Set-GPRegistryValue -Name $GpoName -Key "$Pol\Explorer" -ValueName "NoViewOnDrive" -Type DWord -Value 4 | Out-Null
    }

    # Lecteur mappe (apres les parametres du registre, pour ne pas ecraser le numero de version)
    if ($Sel -contains 0) {
        Add-GppDriveMap -Gpo $Gpo -Letter $Letter -Unc $Unc -Label $DriveLabel -DomainDN $DomainDN -Dns $Dns
        Write-Host "[OK] Lecteur ${Letter}: -> $Unc" -ForegroundColor Green
    }

    # Lien vers l'OU
    $Linked = @((Get-GPInheritance -Target $Ou.DN).GpoLinks | Where-Object { $_.GpoId -eq $Gpo.Id }).Count -gt 0
    if ($Linked) {
        Write-Host "[INFO] La GPO est deja liee a $($Ou.Label)." -ForegroundColor Yellow
    } else {
        New-GPLink -Name $GpoName -Target $Ou.DN -LinkEnabled Yes | Out-Null
        Write-Host "[OK] GPO liee a : $($Ou.Label)" -ForegroundColor Green
    }

    Write-Host ""
    Write-Host "=== GPO '$GpoName' prete ===" -ForegroundColor Cyan
    Write-Host "Sur CLIENT01 : gpupdate /force, puis fermer et rouvrir la session de l'utilisateur." -ForegroundColor DarkGray
    Write-Host "Verifier : gpresult /r /scope:user    ou    gpresult /h C:\gpo.html" -ForegroundColor DarkGray
    Write-Host "Rappel : la GPO ne s'applique qu'aux utilisateurs dont le compte est dans l'OU '$($Ou.Label)' (ou ses sous-OU)." -ForegroundColor DarkGray
}
catch {
    Write-Host "[ERREUR] $($_.Exception.Message)" -ForegroundColor Red
}
