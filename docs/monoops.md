# MonoOps : supervision et administration de l’hôte

[MonoOps](https://github.com/alexandrebouttierdev/monoops) est **conservé
intégralement** : service, installation, configuration, données, démarrage
automatique et intégrations. Il n’est pas remplacé par Cockpit, Beszel ou
une autre solution.

## 1. Nature et intégrations

- Binaires Go **natifs** gérés par `systemd` (pas un conteneur Docker) :
  `monoops` (Manager), `monoops-docker-proxy`, `monoops-backup-runner`.
- Release GitHub épinglée (`monoops_version`, `monoops_sha256`), fichiers
  sous `/opt/monoops/releases/` ; Grype en `.deb` épinglé.
- Écoute sur `9090` (`monoops_port`) ; `8080` est l’API DeployOps et `8095`
  l’API locale CrowdSec (le rôle refuse ces ports). UFW n’ouvre `9090` qu’à
  `admin_cidr`.
- Docker : uniquement via `monoops-docker-proxy` (socket activé, routes GET en
  liste blanche) : MonoOps voit les conteneurs de DeployOps sans pouvoir les
  piloter.
- Modules activés : sauvegardes restic, vulnérabilités (Grype), nettoyage du
  journal, redémarrage/extinction, chacun par une unité et une règle polkit
  dédiées.

| Données | Chemin | Remarque |
| --- | --- | --- |
| Base SQLite | `/var/lib/monoops/monoops.db` | utilisateurs, alertes, configuration |
| Configuration | `/etc/monoops/manager.yaml` | générée par Ansible |
| Clé du coffre | `/etc/credstore.encrypted/monoops-secrets-key` | chiffrée par `systemd-creds`, liée à la machine |
| Cache Grype | `/var/cache/monoops-vulnscan` | ~3,4 Go, régénérable |

## 2. Première connexion

1. Ouvrir `http://IP_DU_DELL:9090` depuis `admin_cidr` **juste après le
   déploiement** : compte initial `admin` / `admin`, nouveau mot de passe
   imposé.
2. « Configuration » : activer la double authentification (TOTP), conserver
   les codes de secours.
3. « Sauvegardes » › « Configuration » : dépôt restic, sources, horaire, puis
   « Initialiser le dépôt ». Conserver hors ligne le mot de passe affiché une
   seule fois. Sources conseillées : `/etc`, `/opt/deployops/.env`,
   `/var/backups/deployops` (archives de DeployOps), `/var/lib/monoops`.
4. Le premier scan Grype démarre 2 minutes après le premier lancement.

Réappliquer le rôle (et sa règle UFW) :

```bash
ansible-playbook playbooks/monitoring.yml --ask-become-pass
```

## 3. Vérifications (y compris après redémarrage)

```bash
sudo systemctl status monoops.service monoops-docker-proxy.socket
curl -fsS http://127.0.0.1:9090/health
journalctl -u monoops -n 20            # version démarrée, clé du coffre chargée
journalctl -u monoops-vulnscan -n 20   # dernier scan Grype
```

Le rôle `verify` contrôle ces points ; ils ont été validés après un
redémarrage complet du banc de test ([`security-testing.md`](security-testing.md)).

## 4. Mise à jour de version

1. Sauvegarder la base :
   `sudo -u monoops sqlite3 /var/lib/monoops/monoops.db ".backup '/var/lib/monoops/backup-$(date +%F).db'"`
   (paquet `sqlite3`).
2. Lire les notes de la release (unités ou règles polkit modifiées).
3. Mettre à jour `monoops_version` et `monoops_sha256` (fichier `SHA256SUMS`
   de la release) dans `inventory/group_vars/all/main.yml`, puis relancer
   `playbooks/monitoring.yml`. Les migrations SQLite s’appliquent au démarrage.
4. Retour arrière : remettre l’ancienne version et son empreinte, relancer,
   restaurer la base si une migration l’a modifiée.

## 5. Réinstallation de Debian

La clé du coffre est chiffrée par `systemd-creds` avec la clé de l’hôte
(`/var/lib/systemd/credential.secret`) et, si présent, le TPM. Après une
réinstallation, **la clé d’origine n’est plus déchiffrable** : le rôle en
génère une nouvelle, et les secrets du coffre de l’ancienne base (secrets
TOTP, jetons des canaux d’alerte, mots de passe des dépôts restic) sont
illisibles.

Choix recommandé (simple et sûr) :

- sauvegarder `/var/lib/monoops/monoops.db` pour l’historique, mais repartir
  d’une base neuve, puis reconfigurer : mot de passe, TOTP, canaux, dépôt
  restic (le mot de passe du dépôt est conservé hors ligne, le dépôt existant
  reste lisible).

Restaurer l’ancienne base n’est utile que si la clé de l’hôte
(`/var/lib/systemd/credential.secret`) a été sauvegardée et restaurée sur le
**même matériel** (même TPM) avant le premier démarrage de MonoOps ; ce cas
n’est pas automatisé. Détails : [`backup-restore.md`](backup-restore.md).
