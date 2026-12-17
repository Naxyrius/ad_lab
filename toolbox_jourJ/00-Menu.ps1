#Requires -Version 5.1
<#
.SYNOPSIS
    Menu de la boite a outils : lance les scripts de ce dossier (a utiliser depuis DC01).
.DESCRIPTION
    Chaque script reste utilisable seul : .\01-New-OU.ps1, .\02-New-User.ps1, etc.
#>
$Scripts = @(
    @{ File = "01-New-OU.ps1";       Label = "Creer des unites d'organisation (OU)" },
    @{ File = "02-New-User.ps1";     Label = "Creer des utilisateurs dans une OU" },
    @{ File = "03-New-Group.ps1";    Label = "Creer un groupe de securite et ses membres" },
    @{ File = "04-New-Share.ps1";    Label = "Creer des dossiers de partage par OU (sur SRV01)" },
    @{ File = "05-New-GPO.ps1";      Label = "Creer une GPO utilisateur et la lier a une OU" },
    @{ File = "06-Show-Domaine.ps1"; Label = "Afficher le bilan du domaine (lecture seule)" }
)

while ($true) {
    Write-Host ""
    Write-Host "=== BOITE A OUTILS LAB.LOCAL ===" -ForegroundColor Cyan
    for ($i = 0; $i -lt $Scripts.Count; $i++) {
        Write-Host ("  [{0}] {1}" -f ($i + 1), $Scripts[$i].Label)
    }
    Write-Host "  [Q] Quitter"
    $R = (Read-Host "Votre choix").Trim()
    if ($R -match '^[qQ]$') { break }
    $N = 0
    if ([int]::TryParse($R, [ref]$N) -and $N -ge 1 -and $N -le $Scripts.Count) {
        $Path = Join-Path $PSScriptRoot $Scripts[$N - 1].File
        if (Test-Path $Path) {
            try { & $Path } catch { Write-Host "[ERREUR] $($_.Exception.Message)" -ForegroundColor Red }
        } else {
            Write-Host "[ERREUR] Script introuvable : $Path" -ForegroundColor Red
        }
    } else {
        Write-Host "Choix invalide." -ForegroundColor Yellow
    }
}
