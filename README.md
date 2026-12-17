# ad_lab - Laboratoire Active Directory (lab.local)

Laboratoire individuel et isolé pour le partiel *Windows - Active Directory*.
Socle minimal : 1 contrôleur de domaine, 1 serveur membre (File Server), 1 poste client.
**Aucune donnée réelle, aucun accès Internet nécessaire aux exercices.**

État : socle validé le 16/12/2026 (`04-Test-Socle.ps1` entièrement `[PASS]` sur les 3 machines).

---

## 1. Vue d'ensemble

| VM | Système | FQDN | IP / masque | DNS | Rôle |
|----|---------|------|-------------|-----|------|
| **DC01** | Windows Server 2022 Standard (Evaluation), interface graphique | `dc01.lab.local` | `192.168.56.10/24` | `127.0.0.1` | Contrôleur de domaine : AD DS + DNS, GPMC |
| **SRV01** | Windows Server 2022 Standard (Evaluation), interface graphique | `srv01.lab.local` | `192.168.56.20/24` | `192.168.56.10` | Serveur membre, rôle File Server (`FS-FileServer`) |
| **CLIENT01** | Windows 10 Entreprise LTSC (build 17763, 1809) | `client01.lab.local` | `192.168.56.30/24` | `192.168.56.10` | Poste membre du domaine |

- Domaine : **`lab.local`** - NetBIOS : **`LAB`** - forêt et domaine racine uniques.
- Passerelle par défaut : **aucune** (réseau isolé volontairement).
- DHCP : **aucun** (IP statiques partout).
- CLIENT01 : l'édition Entreprise LTSC satisfait la consigne « Windows 10/11 Pro ou Enterprise ».

## 2. Réseau VMware

| Élément | Valeur |
|---------|--------|
| Réseau virtuel | `Partiel_AD_net2` (type personnalisé, **hôte uniquement**) |
| Sous-réseau | `192.168.56.0` / `255.255.255.0` |
| DHCP VMware | désactivé |
| Adaptateur virtuel de l'hôte | non connecté (les VM ne joignent pas le PC hôte ni le réseau de l'école) |
| Cartes par VM | **une seule**, sur `Partiel_AD_net2` (la carte NAT, utilisée pour les mises à jour, a été supprimée) |

Les autres réseaux VMware (VMnet1 en 192.168.66.0, VMnet8 NAT en 192.168.88.0, TSSR en 192.168.37.0) ne sont pas utilisés par ce labo.

## 3. Comptes

Les mots de passe **ne sont pas dans ce dépôt**. Les noter dans un fichier personnel hors des VM.

| Compte | Où | Usage |
|--------|----|-------|
| `LAB\Administrateur` | domaine | Administrateur du domaine (RID 500). Mot de passe = celui de l'ancien Administrateur local de DC01 au moment de la promotion |
| Mot de passe DSRM | DC01 | Mode de restauration des services d'annuaire (saisi à la promotion) |
| `SRV01\Administrateur` | local SRV01 | Administrateur local du serveur membre |
| `CLIENT01\Client01` | local CLIENT01 | Administrateur local du poste |

Windows en français : le compte intégré s'appelle `Administrateur`. Sur un système en anglais, adapter `$DomainAdmin` dans les scripts 02 et 03 (`LAB\Administrator`).

## 4. Services et configuration

| Sujet | Configuration |
|-------|---------------|
| DNS | Zone `lab.local` intégrée à AD sur DC01 (plus `_msdcs.lab.local` et zones inverses par défaut). Pas de redirecteur, pas de zone parente |
| Heure | DC01 = source de temps autonome (`Local CMOS Clock`, `/reliable:yes`). SRV01 et CLIENT01 se synchronisent sur la hiérarchie du domaine (`domhier`) |
| Ping | Règle de pare-feu `FPS-ICMP4-ERQ-In` activée (profils tous) sur les 3 machines |
| Consoles | ADUC (`dsa.msc`) et GPMC (`gpmc.msc`) disponibles sur DC01. Sur CLIENT01 : uniquement si RSAT installé via `00-Install-RSAT-CLIENT01.ps1` |
| Journal Security | Lisible sur les 3 machines (service `EventLog` démarré) |

### Partages

**Aucun partage SMB n'est créé.** SRV01 n'a que le rôle File Server installé. Les partages, dossiers, utilisateurs et GPO propres à l'épreuve sont à créer le jour J, conformément à la consigne (ne pas préparer les configurations propres à l'épreuve).

## 5. Contenu du dépôt

```
ad_lab/
  README.md
  .gitattributes            fins de ligne CRLF pour les .ps1
  socle/
    00-Install-RSAT-CLIENT01.ps1   optionnel, CLIENT01, nécessite Internet (avant suppression de la NAT)
    01-Configure-DC01.ps1          DC01 : IP, renommage, AD DS + DNS + GPMC, promotion, NTP
    02-Configure-SRV01.ps1         SRV01 : IP, renommage + jointure, File Server, heure
    03-Configure-CLIENT01.ps1      CLIENT01 : IP, vérif. édition, renommage + jointure, heure
    04-Test-Socle.ps1              recette complète, à lancer sur les 3 machines
  toolbox_jourJ/            boîte à outils d'administration du domaine (voir ci-dessous)
    README.md                      lancement des scripts, scénario type, mémo PowerShell
    00-Menu.ps1                    menu qui lance les scripts suivants
    01-New-OU.ps1                  crée des OU
    02-New-User.ps1                crée des utilisateurs dans une OU
    03-New-Group.ps1               crée un groupe de sécurité et ses membres
    04-New-Share.ps1               crée un dossier de partage par OU sur SRV01
    05-New-GPO.ps1                 crée une GPO utilisateur liée à une OU
    06-Show-Domaine.ps1            bilan du domaine (lecture seule)
```

Les `.ps1` sont volontairement en ASCII (sans accent) pour éviter les problèmes d'encodage de Windows PowerShell 5.1.

### Boîte à outils `toolbox_jourJ`

Scripts interactifs et indépendants (OU, utilisateurs, groupes, partages par OU, GPO), lancés **depuis DC01** : les dossiers et partages de SRV01 sont créés à distance. Détails, scénario « OU + 3 utilisateurs + partage accessible depuis CLIENT01 » et mémo PowerShell : [`toolbox_jourJ/README.md`](toolbox_jourJ/README.md).

```powershell
cd <dossier>\toolbox_jourJ
powershell -ExecutionPolicy Bypass -File .\00-Menu.ps1
```

Ils ne font pas partie du socle : ne les lancer qu'après validation du socle, et vérifier au préalable qu'ils sont autorisés le jour de l'épreuve.

## 6. Reconstruire le socle de zéro

### Phase 1 - avec une carte NAT (Internet)
1. Installer Windows sur les 3 VM, appliquer Windows Update, installer VMware Tools.
2. Donner un mot de passe à l'Administrateur **local** de DC01.
3. Récupérer le dépôt sur chaque VM, sans Git :
   ```powershell
   cd $env:USERPROFILE\Desktop
   curl.exe -L -o ad_lab.zip https://github.com/Naxyrius/ad_lab/archive/HEAD.zip
   tar -xf ad_lab.zip
   ```
   Le dossier extrait s'appelle `ad_lab-<identifiant du commit>` : s'y rendre avec `cd $env:USERPROFILE\Desktop\ad_lab-*\socle`.
4. Facultatif, sur CLIENT01 : `00-Install-RSAT-CLIENT01.ps1`.

### Phase 2 - isolation
5. Éteindre chaque VM, **supprimer** la carte NAT dans ses paramètres VMware (ne garder que `Partiel_AD_net2`), rallumer.

### Phase 3 - socle
PowerShell **en administrateur**, depuis le dossier `socle`. Windows bloque les scripts par défaut, d'où :
```powershell
powershell -ExecutionPolicy Bypass -File .\<script>.ps1
```

| Ordre | Machine | Script | Lancements |
|-------|---------|--------|------------|
| 1 | DC01 | `01-Configure-DC01.ps1` | 3 : renommage, promotion (demande le mot de passe DSRM), NTP. Redémarrages automatiques |
| 2 | SRV01 | `02-Configure-SRV01.ps1` | 2 : jointure, File Server. Demande `LAB\Administrateur` |
| 3 | CLIENT01 | `03-Configure-CLIENT01.ps1` | 2 : jointure, heure. Demande `LAB\Administrateur` |
| 4 | les 3 | `04-Test-Socle.ps1` | recette |

Les scripts détectent l'étape en cours : relancer la même commande après chaque redémarrage. S'il reste plusieurs cartes actives, ils s'arrêtent et demandent `-AdapterName "<carte du réseau Partiel>"` (ou la suppression de la carte NAT).

### Phase 4 - état de référence
6. Les 3 VM entièrement en `[PASS]` : les éteindre, puis prendre **un snapshot de chacune au même moment** (`socle-valide`).
7. **Ne jamais restaurer DC01 seul** dans un domaine actif (USN rollback). Restaurer les trois ensemble.

## 7. Vérifications rapides

```powershell
# Sur n'importe quelle machine
powershell -ExecutionPolicy Bypass -File .\04-Test-Socle.ps1

# Résolution et AD (depuis SRV01 ou CLIENT01)
Resolve-DnsName dc01.lab.local -DnsOnly
Resolve-DnsName _ldap._tcp.dc._msdcs.lab.local -Type SRV -DnsOnly
Test-Connection 192.168.56.10 -Count 1
w32tm /query /source            # attendu : DC01.lab.local (sur les membres)

# Sur DC01
Get-Service NTDS,DNS | Format-Table Name,Status
Get-ADDomain | Format-List DNSRoot,NetBIOSName,DomainSID
Get-ADComputer -Filter * | Format-Table Name,DNSHostName
```

Résultat attendu du test 04 : `[PASS]` partout. Seuls les deux `[WARN]` des consoles ADUC/GPMC sur CLIENT01 sont normaux sans RSAT.

## 8. Points de vigilance

- **Résolution des noms en `.local`** : `Resolve-DnsName` sans `-DnsOnly` peut échouer sur un nom `.local` (Windows tente aussi mDNS/LLMNR). Toujours ajouter `-DnsOnly` (déjà fait dans les scripts).
- **Serveur DNS fantôme** : les machines affichent aussi `192.168.88.2` dans leurs serveurs DNS. C'est le reste de la carte NAT supprimée, sans effet.
- **Espace disque** : DC01 avait 14,5 Go libres à la validation (le test exige plus de 10 Go). Ne pas l'entamer.
- **Édition Evaluation** : les serveurs sont en Evaluation (180 jours). Largement suffisant pour le partiel.
- **Compte administrateur local de DC01** : après promotion, c'est le compte du domaine. Il n'y a pas de compte local sur DC01.
- **Carte NAT** : ne pas la remettre sur DC01 (un DC à deux cartes enregistre deux IP dans le DNS et reçoit une passerelle). Pour récupérer des fichiers, les copier depuis le PC hôte (glisser-déposer VMware ou ISO) ; voir `toolbox_jourJ/README.md`.
- **Un DC isolé** : ne pas le joindre à un autre réseau, ne pas ajouter de DC02 (non requis : l'exercice de réplication utilise une annexe commune).

## 9. Checklist avant le jour J

- [ ] Les 3 VM démarrent (DC01 d'abord, attendre la fin de son démarrage), accès aux consoles.
- [ ] Connexion avec `LAB\Administrateur` et avec le compte administrateur local de chaque poste.
- [ ] ADUC et GPMC s'ouvrent sur DC01 ; journal Security lisible.
- [ ] `04-Test-Socle.ps1` entièrement `[PASS]` sur les 3 machines.
- [ ] Snapshots `socle-valide` pris sur les 3 VM (VM éteintes, au même moment).
- [ ] Mots de passe notés hors des VM ; supports de cours disponibles en local.
- [ ] Poste ou copie des VM de secours si possible.
- [ ] Rien de propre à l'épreuve préparé à l'avance.
