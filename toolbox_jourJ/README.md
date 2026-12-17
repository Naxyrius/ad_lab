# toolbox_jourJ - Boîte à outils d'administration du domaine lab.local

Scripts **interactifs et indépendants** pour les actions courantes : OU, utilisateurs, groupes, dossiers de partage par OU, GPO, bilan.
Chaque script pose des questions (avec une valeur par défaut entre crochets : `Entrée` pour l'accepter) pour adapter les noms.

> ⚠️ **Avant de les utiliser le jour de l'épreuve** : la consigne n'autorise que « les supports de cours en local » et demande de ne pas préparer les configurations propres à l'épreuve. Ces scripts ne sont pas une configuration, mais demandez à l'intervenant s'ils sont acceptés comme outils personnels. Le mémo PowerShell (section 5) peut, lui, servir de support de révision.

---

## 1. Principe

- Tout se lance **depuis DC01**, connecté en `LAB\Administrateur`, dans PowerShell **en administrateur**.
- Les dossiers et partages sont créés **sur SRV01 à distance** (PowerShell Remoting / WinRM, actif par défaut sur Windows Server). Il suffit donc que SRV01 soit démarré. Rien à installer sur SRV01 ni sur CLIENT01.
- Aucun accès Internet n'est nécessaire une fois les scripts sur DC01.

| Script | Ce qu'il fait | Questions posées |
|--------|---------------|------------------|
| `00-Menu.ps1` | Menu qui lance les scripts ci-dessous | numéro du script |
| `01-New-OU.ps1` | Crée une ou plusieurs OU | OU parent, noms (séparés par des virgules), protection contre la suppression |
| `02-New-User.ps1` | Crée des utilisateurs dans une OU | OU, groupe (facultatif), prénom, nom, identifiant (proposé : `prenom.nom`), mot de passe, changement à la 1ʳᵉ connexion |
| `03-New-Group.ps1` | Crée un groupe de sécurité et ajoute des membres | OU, étendue, nom (simple suggestion, toujours modifiable), membres (un groupe DL reçoit des **groupes globaux**, pas des comptes) |
| `04-New-Share.ps1` | Crée un dossier + un partage **par OU** sur SRV01 | serveur, dossier racine (`D:\Shares` si un disque D: NTFS existe, sinon `C:\Shares`), modèle simple (un groupe par OU, défaut) ou AGDLP, OU (une ou plusieurs), nom du dossier, noms des groupes (suggestions modifiables), groupe de lecture transverse (facultatif), énumération basée sur l'accès, partage masqué |
| `05-New-GPO.ps1` | Crée une GPO utilisateur et la lie à une OU | OU, nom de GPO, paramètres à inclure (lecteur réseau, blocages, verrouillage...) |
| `06-Show-Domaine.ps1` | Bilan en lecture seule : OU, utilisateurs, groupes, GPO liées, partages | serveur de fichiers |

**Aucune nomenclature n'est imposée** : tous les noms (OU, logins, groupes, dossiers, racine) sont demandés, avec une suggestion qu'on valide par Entrée ou qu'on remplace. Droits posés par `04-New-Share.ps1` : NTFS = Administrateurs + SYSTEM contrôle total, le(s) groupe(s) en Modification / Lecture, héritage coupé ; partage SMB = Admins du domaine + Administrateurs contrôle total, le(s) groupe(s) en Modifier / Lecture, énumération basée sur l'accès. Mode simple : un groupe par OU (créé avec les utilisateurs de l'OU s'il n'existe pas). Mode AGDLP : groupe global → groupe domaine local « modification » et groupe domaine local « lecture » (+ éventuel groupe de lecture transverse). Les SID connus sont utilisés, donc rien ne dépend de la langue de Windows.

## 2. Récupérer les scripts sur DC01

Le labo doit rester isolé : **ne remettez pas de carte NAT sur DC01**. Un contrôleur de domaine à deux cartes enregistre ses deux IP dans le DNS, reçoit une passerelle par défaut et un serveur DNS externe (192.168.88.2), ce qui fausse la résolution de `lab.local` et fait échouer le test 04 (isolation). Préférez :

1. **Depuis le PC hôte** (le plus simple) : télécharger le dépôt (`https://github.com/Naxyrius/ad_lab/archive/HEAD.zip`), puis le copier dans DC01 par glisser-déposer ou copier-coller VMware (VMware Tools installés ; options de la VM > *Invités isolés*). Le dossier à utiliser est `toolbox_jourJ`.
2. **Ou** via un ISO monté dans le lecteur DVD de la VM (créer l'ISO du dossier sur le PC hôte).

Si vous remettez quand même une carte NAT sur une VM membre (SRV01 ou CLIENT01) pour télécharger, désactivez l'enregistrement DNS de cette carte et supprimez-la ensuite, puis vérifiez le DNS avec le test 04 :
```powershell
Set-DnsClient -InterfaceAlias "<carte NAT>" -RegisterThisConnectionsAddress $false
```

## 3. Lancer les scripts

Depuis DC01, PowerShell en administrateur, dans le dossier `toolbox_jourJ` :

```powershell
cd C:\Users\Administrateur\Desktop\toolbox_jourJ     # adapter le chemin
powershell -ExecutionPolicy Bypass -File .\00-Menu.ps1            # menu
# ou directement :
powershell -ExecutionPolicy Bypass -File .\01-New-OU.ps1
powershell -ExecutionPolicy Bypass -File .\02-New-User.ps1
powershell -ExecutionPolicy Bypass -File .\03-New-Group.ps1
powershell -ExecutionPolicy Bypass -File .\04-New-Share.ps1
powershell -ExecutionPolicy Bypass -File .\05-New-GPO.ps1
powershell -ExecutionPolicy Bypass -File .\06-Show-Domaine.ps1
```

Si le dossier contient `ad_lab-<commit>` : `cd C:\Users\Administrateur\Desktop\ad_lab-*\toolbox_jourJ`.

## 4. Scénario type : « une OU, 3 utilisateurs, un partage accessible depuis CLIENT01 »

Sur **DC01** :

1. `01-New-OU.ps1` : parent = racine, nom = `Compta` (ou `Compta, RH` pour deux d'un coup).
2. `02-New-User.ps1` : OU = `Compta`, trois utilisateurs (répondre `o` à « Créer un autre utilisateur ? »). Mot de passe conforme à la politique (7 caractères minimum avec 3 types parmi majuscule, minuscule, chiffre, symbole).
3. `04-New-Share.ps1` : serveur `SRV01`, OU = `Compta`, modèle simple, groupe `GG_Compta` (suggestion, ou le nom demandé par le sujet) : il est **créé avec les 3 utilisateurs**, droits = Modification. Le partage est `\\SRV01\Compta`.
4. *(Facultatif)* `05-New-GPO.ps1` : OU = `Compta`, paramètre 1 (lecteur réseau) avec `S:` → `\\SRV01\Compta`, plus d'autres paramètres si besoin.
5. `06-Show-Domaine.ps1` pour vérifier le résultat.

Sur **CLIENT01** :

6. Ouvrir une session avec un des utilisateurs : « Autre utilisateur » puis `LAB\prenom.nom` (les comptes du domaine peuvent ouvrir une session sur le poste par défaut).
7. Accéder au partage : `explorer \\SRV01\Compta`, ou `net use S: \\SRV01\Compta`.
8. Avec une GPO : `gpupdate /force`, puis fermer et rouvrir la session. Vérifier : `gpresult /r /scope:user`.

À savoir :
- Un utilisateur **déjà connecté** doit se déconnecter puis se reconnecter pour recevoir son nouveau groupe.
- Droits effectifs = **le plus restrictif** entre les droits de partage et les droits NTFS.
- Un test d'accès refusé est un bon test : se connecter avec un utilisateur d'une autre OU et vérifier qu'il n'accède pas au partage.

## 5. Mémo PowerShell

### Utilisateurs
```powershell
Get-ADUser -Filter * | Select-Object Name, SamAccountName, Enabled
Get-ADUser jean.dupont -Properties *                                   # tous les attributs
Get-ADUser -Filter 'Name -like "*dup*"'
Get-ADUser -Filter * -SearchBase "OU=Compta,DC=lab,DC=local"           # utilisateurs d'une OU
New-ADUser -Name "Jean DUPONT" -SamAccountName jean.dupont -UserPrincipalName jean.dupont@lab.local `
  -Path "OU=Compta,DC=lab,DC=local" -AccountPassword (Read-Host -AsSecureString "MDP") -Enabled $true
Set-ADAccountPassword jean.dupont -Reset -NewPassword (Read-Host -AsSecureString "Nouveau MDP")
Set-ADUser jean.dupont -ChangePasswordAtLogon $true -Department "Compta" -Title "Comptable"
Unlock-ADAccount jean.dupont ; Disable-ADAccount jean.dupont ; Enable-ADAccount jean.dupont
Move-ADObject -Identity (Get-ADUser jean.dupont).DistinguishedName -TargetPath "OU=RH,DC=lab,DC=local"
Remove-ADUser jean.dupont -Confirm:$false
Search-ADAccount -LockedOut ; Search-ADAccount -AccountDisabled ; Search-ADAccount -PasswordExpired
```
Création en série depuis un CSV (colonnes `Prenom;Nom;Login`) :
```powershell
$pwd = Read-Host -AsSecureString "Mot de passe commun"
Import-Csv .\users.csv -Delimiter ";" | ForEach-Object {
  New-ADUser -Name "$($_.Prenom) $($_.Nom.ToUpper())" -GivenName $_.Prenom -Surname $_.Nom `
    -SamAccountName $_.Login -UserPrincipalName "$($_.Login)@lab.local" `
    -Path "OU=Compta,DC=lab,DC=local" -AccountPassword $pwd -Enabled $true }
```

### Groupes
```powershell
New-ADGroup -Name GG_Compta -GroupScope Global -GroupCategory Security -Path "OU=Compta,DC=lab,DC=local"
Add-ADGroupMember -Identity GG_Compta -Members jean.dupont, marie.martin
Remove-ADGroupMember -Identity GG_Compta -Members jean.dupont -Confirm:$false
Get-ADGroupMember GG_Compta -Recursive | Select-Object Name, SamAccountName
Get-ADPrincipalGroupMembership jean.dupont | Select-Object Name                  # groupes d'un utilisateur
```
Rappel **AGDLP** : **A**ccounts → **G**lobal groups → **D**omain **L**ocal groups → **P**ermissions.

### OU et ordinateurs
```powershell
Get-ADOrganizationalUnit -Filter * | Format-Table Name, DistinguishedName
New-ADOrganizationalUnit -Name "Postes" -Path "DC=lab,DC=local"
Set-ADOrganizationalUnit -Identity "OU=Compta,DC=lab,DC=local" -ProtectedFromAccidentalDeletion $false
Remove-ADOrganizationalUnit -Identity "OU=Compta,DC=lab,DC=local" -Recursive -Confirm:$false
Get-ADComputer -Filter * | Select-Object Name, DNSHostName, DistinguishedName
Move-ADObject -Identity (Get-ADComputer CLIENT01).DistinguishedName -TargetPath "OU=Postes,DC=lab,DC=local"
redircmp "OU=Postes,DC=lab,DC=local"     # nouveaux ordinateurs : OU par défaut ;  redirusr pour les utilisateurs
```
Dans une **session ouverte sur le poste** :
```powershell
Test-ComputerSecureChannel -Verbose ; Test-ComputerSecureChannel -Repair -Credential LAB\Administrateur
Add-Computer -DomainName lab.local -Credential LAB\Administrateur -Restart
whoami /all ; klist ; nltest /dsgetdc:lab.local
```

### Partages et NTFS (à lancer sur SRV01, ou via `Invoke-Command -ComputerName SRV01 { ... }`)
```powershell
Get-SmbShare ; Get-SmbShareAccess -Name Compta
New-SmbShare -Name Compta -Path C:\Shares\Compta -ChangeAccess "LAB\GG_Compta" -FullAccess "BUILTIN\Administrateurs" -FolderEnumerationMode AccessBased
Grant-SmbShareAccess -Name Compta -AccountName "LAB\GG_RH" -AccessRight Read -Force
Revoke-SmbShareAccess -Name Compta -AccountName "LAB\GG_RH" -Force
Remove-SmbShare -Name Compta -Force
Get-SmbSession ; Get-SmbOpenFile                      # qui est connecté, quels fichiers ouverts
Close-SmbOpenFile -FileId <id> -Force
icacls C:\Shares\Compta                              # voir les droits NTFS
icacls C:\Shares\Compta /grant "LAB\GG_Compta:(OI)(CI)M"       # M = modification, RX = lecture, F = contrôle total
icacls C:\Shares\Compta /remove "LAB\GG_RH"
icacls C:\Shares\Compta /inheritance:d               # réactiver l'héritage
(Get-Acl C:\Shares\Compta).Access | Format-Table IdentityReference, FileSystemRights, AccessControlType
```
Accès à distance : `Enter-PSSession -ComputerName SRV01` (puis `exit`), ou `Invoke-Command -ComputerName SRV01 -ScriptBlock { Get-SmbShare }`.

### GPO
```powershell
Get-GPO -All | Select-Object DisplayName, GpoStatus
New-GPO -Name "GPO_Compta" ; New-GPLink -Name "GPO_Compta" -Target "OU=Compta,DC=lab,DC=local"
Remove-GPLink -Name "GPO_Compta" -Target "OU=Compta,DC=lab,DC=local"
Set-GPLink -Name "GPO_Compta" -Target "OU=Compta,DC=lab,DC=local" -Enforced Yes     # appliquer de force
Set-GPInheritance -Target "OU=Compta,DC=lab,DC=local" -IsBlocked Yes                # bloquer l'héritage
Get-GPInheritance -Target "OU=Compta,DC=lab,DC=local"
Set-GPRegistryValue -Name "GPO_Compta" -Key "HKCU\Software\Policies\Microsoft\Windows\System" -ValueName DisableCMD -Type DWord -Value 1
Set-GPPermission -Name "GPO_Compta" -TargetName GG_Compta -TargetType Group -PermissionLevel GpoApply    # filtrage de sécurité
Get-GPOReport -Name "GPO_Compta" -ReportType Html -Path C:\gpo.html
Backup-GPO -All -Path C:\BackupGPO ; Restore-GPO -Name "GPO_Compta" -Path C:\BackupGPO
Remove-GPO -Name "GPO_Compta"
```
Sur le poste client : `gpupdate /force` · `gpresult /r` · `gpresult /r /scope:user` · `gpresult /h C:\gpo.html`.

À retenir : une GPO de **configuration ordinateur** ne s'applique qu'aux ordinateurs situés dans l'OU liée (ou en dessous). Un ordinateur fraîchement joint est dans le conteneur `Computers`, qui n'est **pas** une OU : déplacez-le (`Move-ADObject`, voir plus haut) ou liez la GPO à la racine du domaine. Les GPO de **configuration utilisateur** suivent l'utilisateur, où que soit son poste.

### Politique de mots de passe
```powershell
Get-ADDefaultDomainPasswordPolicy
Set-ADDefaultDomainPasswordPolicy -Identity lab.local -MinPasswordLength 10 -ComplexityEnabled $true -LockoutThreshold 5 -LockoutDuration 00:30:00 -LockoutObservationWindow 00:30:00
New-ADFineGrainedPasswordPolicy -Name PSO_Admins -Precedence 10 -MinPasswordLength 14 -ComplexityEnabled $true -LockoutThreshold 3 -LockoutDuration 00:30:00 -LockoutObservationWindow 00:30:00 -MaxPasswordAge 30.00:00:00
Add-ADFineGrainedPasswordPolicySubject -Identity PSO_Admins -Subjects "Admins du domaine"
Get-ADUserResultantPasswordPolicy jean.dupont
```

### DNS (sur DC01)
```powershell
Get-DnsServerZone ; Get-DnsServerResourceRecord -ZoneName lab.local
Add-DnsServerResourceRecordA -ZoneName lab.local -Name nas -IPv4Address 192.168.56.50
Add-DnsServerResourceRecordCName -ZoneName lab.local -Name intranet -HostNameAlias srv01.lab.local
Remove-DnsServerResourceRecord -ZoneName lab.local -Name nas -RRType A -Force
Add-DnsServerPrimaryZone -NetworkId "192.168.56.0/24" -ReplicationScope Domain       # zone inverse
Clear-DnsServerCache -Force ; Clear-DnsClientCache
Resolve-DnsName srv01.lab.local -DnsOnly ; nslookup srv01.lab.local 192.168.56.10
```
Avec un nom en `.local`, toujours utiliser `-DnsOnly` : sans lui, Windows tente aussi mDNS/LLMNR et peut échouer.

### Santé de l'annuaire
```powershell
dcdiag /q ; dcdiag /test:dns ; dcdiag /test:replications
repadmin /replsummary ; repadmin /showrepl
Get-ADDomainController -Filter * | Select-Object Name, IPv4Address, IsGlobalCatalog
Get-ADDomain | Format-List PDCEmulator, RIDMaster, InfrastructureMaster ; Get-ADForest | Format-List SchemaMaster, DomainNamingMaster
netdom query fsmo                                  # les 5 rôles FSMO
Get-ADDomain | Format-List DNSRoot, NetBIOSName, DomainMode ; Get-ADForest | Format-List ForestMode
w32tm /query /status ; w32tm /query /source ; w32tm /resync /force
nltest /sc_verify:lab.local
```

### Journal Security : événements utiles
| ID | Événement | ID | Événement |
|----|-----------|----|-----------|
| 4624 | Ouverture de session réussie | 4625 | Échec d'ouverture de session |
| 4634 | Fermeture de session | 4648 | Connexion avec identifiants explicites |
| 4720 | Compte utilisateur créé | 4722 | Compte activé |
| 4723 | Changement de mot de passe (par l'utilisateur) | 4724 | Réinitialisation du mot de passe (par un admin) |
| 4725 | Compte désactivé | 4726 | Compte supprimé |
| 4738 | Compte utilisateur modifié | 4740 | Compte verrouillé |
| 4767 | Compte déverrouillé | 4728 / 4729 | Ajout / retrait dans un groupe global de sécurité |
| 4732 / 4733 | Ajout / retrait dans un groupe local | 4756 / 4757 | Ajout / retrait dans un groupe universel |
| 4768 | Ticket Kerberos (TGT) demandé | 4769 | Ticket de service demandé |
| 4771 | Échec de pré-authentification Kerberos | 4776 | Validation d'identifiants NTLM |
| 5140 | Accès à un partage réseau | 5145 | Vérification d'accès à un objet partagé |
| 4719 | Stratégie d'audit modifiée | 1102 | Journal d'audit effacé |

```powershell
Get-WinEvent -FilterHashtable @{ LogName = "Security"; Id = 4625 } -MaxEvents 20 | Format-Table TimeCreated, Id, Message -AutoSize
Get-WinEvent -FilterHashtable @{ LogName = "Security"; Id = 4740; StartTime = (Get-Date).AddDays(-1) }
# Lire les champs d'un événement (ex. compte concerné) :
Get-WinEvent -FilterHashtable @{ LogName = "Security"; Id = 4720 } -MaxEvents 5 | ForEach-Object { ([xml]$_.ToXml()).Event.EventData.Data | Select-Object Name, '#text' }
auditpol /get /category:*                              # état de l'audit avancé
auditpol /list /subcategory:* /v                       # noms (localisés) et GUID des sous-catégories
# Activer une sous-catégorie par GUID (indépendant de la langue) :
auditpol /set /subcategory:"{<GUID>}" /success:enable /failure:enable
```
Les événements de **comptes et groupes** (4720, 4728...) sont enregistrés par défaut sur un contrôleur de domaine. L'audit des **accès aux partages** (5140, 5145) demande d'activer la sous-catégorie « Partage de fichiers » (File Share).

### Système, réseau, rôles
```powershell
Get-NetIPConfiguration ; Get-NetAdapter ; Test-NetConnection SRV01 -Port 445        # 445 = SMB
Get-Service | Where-Object Status -eq Stopped ; Restart-Service w32time
Get-Volume ; Get-ComputerInfo | Select-Object CsName, OsName, OsVersion
Get-WindowsFeature | Where-Object Installed ; Install-WindowsFeature FS-Resource-Manager -IncludeManagementTools
Restart-Computer -Force ; Stop-Computer
Get-Help New-ADUser -Examples ; Get-Command *-AD* | Sort-Object Noun ; Get-Command -Module GroupPolicy
```

### Indépendant de la langue : SID bien connus
Les noms de groupes changent selon la langue (Administrateurs / Administrators, Admins du domaine / Domain Admins). Les SID, non :

| SID | Objet | SID | Objet |
|-----|-------|-----|-------|
| `S-1-5-32-544` | Administrateurs (local) | `S-1-5-32-545` | Utilisateurs (local) |
| `S-1-5-18` | SYSTEM | `S-1-5-11` | Utilisateurs authentifiés |
| `S-1-1-0` | Tout le monde | `<SID domaine>-500` | Administrateur du domaine |
| `<SID domaine>-512` | Admins du domaine | `<SID domaine>-513` | Utilisateurs du domaine |

```powershell
(New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-544")).Translate([System.Security.Principal.NTAccount]).Value
$sid = (Get-ADDomain).DomainSID.Value ; Get-ADGroup "$sid-512"                      # Admins du domaine, quelle que soit la langue
```

### Autres commandes utiles (import CSV, corbeille, PSO, délégation, gMSA, FSMO, Kerberos, GPO avancées)

Commandes génériques, à adapter aux noms du sujet.

```powershell
# Utilisateurs en masse depuis un CSV (colonnes Firstname;Lastname;Department, à adapter)
Import-Csv .\employees.csv -Delimiter ';' | ForEach-Object {
    $sam = ("{0}.{1}" -f $_.Firstname, $_.Lastname).ToLower()
    New-ADUser -Name "$($_.Firstname) $($_.Lastname)" -GivenName $_.Firstname -Surname $_.Lastname -SamAccountName $sam `
      -UserPrincipalName "$sam@lab.local" -Department $_.Department -Path "OU=$($_.Department),DC=lab,DC=local" `
      -AccountPassword (Read-Host "MDP $sam" -AsSecureString) -ChangePasswordAtLogon $true -Enabled $true }

# Corbeille AD (irréversible une fois activée)
Enable-ADOptionalFeature 'Recycle Bin Feature' -Scope ForestOrConfigurationSet -Target lab.local
Get-ADObject -Filter 'isDeleted -eq $true -and Name -like "*dupont*"' -IncludeDeletedObjects | Restore-ADObject

# Mot de passe fin (PSO)
New-ADFineGrainedPasswordPolicy -Name PSO_Admins -Precedence 10 -MinPasswordLength 12 -ComplexityEnabled $true -LockoutThreshold 5 `
  -LockoutDuration 00:30:00 -LockoutObservationWindow 00:30:00 -MinPasswordAge 1.00:00:00 -MaxPasswordAge 60.00:00:00 -PasswordHistoryCount 10
Add-ADFineGrainedPasswordPolicySubject PSO_Admins -Subjects "Admins du domaine"
Get-ADUserResultantPasswordPolicy jean.dupont

# Délégation (ex. helpdesk : réinitialiser les mots de passe d'une OU) : en interface, clic droit OU > Déléguer le contrôle,
# ou dsacls "OU=Compta,DC=lab,DC=local" /G "LAB\GG_Helpdesk:CA;Reset Password;user"

# gMSA
Add-KdsRootKey -EffectiveTime (Get-Date).AddHours(-10)       # lab uniquement
New-ADServiceAccount -Name gmsa_app -DNSHostName gmsa_app.lab.local -PrincipalsAllowedToRetrieveManagedPassword SRV01$
Install-ADServiceAccount gmsa_app ; Test-ADServiceAccount gmsa_app    # le 2e sur SRV01

# Rôles FSMO, réplication, sites (utile seulement avec un 2e DC)
netdom query fsmo
Move-ADDirectoryServerOperationMasterRole -Identity DC02 -OperationMasterRole PDCEmulator,RIDMaster,InfrastructureMaster,SchemaMaster,DomainNamingMaster
repadmin /syncall /AePdq ; repadmin /replsummary
New-ADReplicationSubnet -Name 192.168.56.0/24 -Site Default-First-Site-Name

# Kerberos / SPN / canal sécurisé / horloge
setspn -L SRV01 ; setspn -X ; klist ; klist purge ; nltest /sc_verify:lab.local
Test-ComputerSecureChannel -Verbose ; Test-ComputerSecureChannel -Repair -Credential LAB\Administrateur   # sur le poste concerné
w32tm /query /status ; w32tm /resync /force ; net time \\DC01 /set /y     # décalage > 5 min = échec Kerberos

# GPO : filtrage de sécurité, bouclage (loopback), sauvegarde et rapport
Set-GPPermission -Name GPO_Finance -TargetName GG_Finance -TargetType Group -PermissionLevel GpoApply
Set-GPPermission -Name GPO_Finance -TargetName "Utilisateurs authentifiés" -TargetType Group -PermissionLevel GpoRead   # lecture seule (sinon GPO appliquée à tous)
Set-GPRegistryValue -Name GPO_Kiosk -Key "HKLM\Software\Policies\Microsoft\Windows\System" -ValueName UserPolicyMode -Type DWord -Value 2   # 2 = Replace, 1 = Merge
Backup-GPO -All -Path C:\Sauvegarde ; Get-GPOReport -All -ReportType Html -Path C:\gpo.html
gpresult /r /scope:user ; gpresult /h C:\gp.html /f
```

## 6. Dépannage rapide

| Symptôme | À vérifier |
|----------|------------|
| `04-New-Share` : « Impossible de se connecter à SRV01 » | SRV01 démarré ? `Test-WSMan SRV01` ; `Resolve-DnsName srv01.lab.local -DnsOnly` ; sur SRV01 : `Enable-PSRemoting -Force` |
| L'utilisateur reçoit « Accès refusé » sur le partage | Il s'est reconnecté depuis l'ajout au groupe ? Est-il dans le groupe du partage, directement ou via un groupe imbriqué (`Get-ADGroupMember -Recursive`) ? Droits de partage **et** NTFS (`Get-SmbShareAccess`, `icacls`) |
| Le lecteur réseau de la GPO n'apparaît pas | `gpupdate /force` puis reconnexion ; `gpresult /r /scope:user` (la GPO est-elle listée ?) ; l'utilisateur est-il bien **dans l'OU** liée ? |
| `New-ADUser` : mot de passe refusé | Politique de complexité (7 caractères minimum, 3 types de caractères sur 4) : `Get-ADDefaultDomainPasswordPolicy` |
| `New-ADUser` : l'objet existe déjà | Deux « Prénom NOM » identiques dans la même OU : changer le nom affiché ou l'OU |
| Un script s'arrête sur « Aucune OU n'existe » | Lancer d'abord `01-New-OU.ps1` |
| Résolution de `lab.local` qui échoue | Ajouter `-DnsOnly` à `Resolve-DnsName` |

## 7. État de validation

Ces scripts ont été **relus et testés en partie** : syntaxe contrôlée, fonctions utilitaires (noms, identifiants, DN, XML) testées, et scénarios `01` et `02` rejoués avec un Active Directory simulé. Ils n'ont **pas** été exécutés sur votre domaine réel au moment de leur écriture. Les points les plus délicats à vérifier la première fois :

- `04-New-Share.ps1` : exécution à distance sur SRV01, droits NTFS et partage. Contrôler avec `06-Show-Domaine.ps1`, `icacls` et `Get-SmbShareAccess`.
- `05-New-GPO.ps1`, option **lecteur réseau** : la préférence est écrite directement dans SYSVOL (`Drives.xml`) et déclarée dans l'annuaire, ce qui est la partie la plus fragile. Contrôler dans la console GPMC (*Configuration utilisateur > Préférences > Paramètres Windows > Mappages de lecteurs*). Si elle n'apparaît pas ou ne s'applique pas, créez ce mappage à la main dans GPMC ou utilisez `net use S: \\SRV01\Compta`. Les autres paramètres de GPO passent par les cmdlets officielles.
