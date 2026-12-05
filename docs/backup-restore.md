# Sauvegarde et restauration

Principe : **ne jamais supposer qu’une donnée est déjà sauvegardée.** Chaque
sauvegarde est copiée hors du serveur, vérifiée (sommes, liste du contenu),
et au moins une restauration est testée avant la réinstallation.

Aucune base ni aucun volume n’est supprimé par ce dépôt. Toute suppression
(volume Coolify, ancienne base) se fait à la main, après vérification et
accord explicite.

---

## 1. Avant la réinstallation de Debian 13

### 1.1 Relevé en lecture seule

```bash
ansible-playbook playbooks/pre-reinstall-inventory.yml --ask-become-pass
less reports/pre-reinstall-serveur.txt   # reports/ est ignoré par Git
```

Le playbook ne modifie rien : il mesure les emplacements connus, liste les
conteneurs, volumes et projets Compose, repère les conteneurs PostgreSQL,
relève disques, adresses, routes, unités et minuteurs. Il ne lit ni contenu
de fichier ni variable d’environnement.

### 1.2 Ce qu’il faut sauvegarder

| Donnée | Où (ancien système Coolify) | Comment | Indispensable |
| --- | --- | --- | --- |
| Bases PostgreSQL des applications | conteneurs PostgreSQL gérés par Coolify | `pg_dump` (1.3) | oui |
| Volumes Docker des applications | `/var/lib/docker/volumes/<nom>` | archive tar (1.4) | oui s’ils contiennent des données |
| Variables d’environnement des applications | interface Coolify (par application) | export manuel vers le gestionnaire de mots de passe | oui |
| Données Coolify | `/data/coolify` (`source/.env`, clés SSH, sauvegardes Coolify) | archive tar, **chiffrée** (contient des secrets) | pour mémoire ; Coolify n’est pas réinstallé |
| Jeton(s) Cloudflare Tunnel | `/etc/cloudflared/tunnel.token`, Vault | Vault ; sinon régénérer dans Cloudflare | non (régénérable) |
| Base MonoOps | `/var/lib/monoops/monoops.db` | copie à chaud (1.5) | historique seulement ([`monoops.md`](monoops.md#5-réinstallation-de-debian)) |
| Clé d’hôte `systemd-creds` | `/var/lib/systemd/credential.secret` | copie chiffrée | seulement pour restaurer MonoOps sur le même matériel |
| Dépôts restic de MonoOps | destination choisie | mot de passe du dépôt hors ligne | oui si utilisés |
| Configuration système | `/etc/ssh/sshd_config.d/`, `/etc/docker/daemon.json`, `/etc/ufw/`, `/etc/fail2ban/` | archive | non (régénérée par Ansible) ; utile pour comparer |
| Vault Ansible | poste d’administration | copie chiffrée hors machine + mot de passe | oui |
| Certificats | Cloudflare (Universal SSL) | — | non : HTTPS est assuré par Cloudflare |

### 1.3 Bases PostgreSQL

Pour chaque conteneur PostgreSQL du rapport :

```bash
C=<nom_du_conteneur>
# Utilisateur de la base, sans afficher le mot de passe :
sudo docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$C" | grep '^POSTGRES_USER='
sudo install -d -m 0700 /var/backups/pre-reinstall
sudo docker exec "$C" pg_dumpall -U <utilisateur> --clean --if-exists \
  | gzip | sudo tee /var/backups/pre-reinstall/"$C".sql.gz >/dev/null
# Contrôle : le fichier n'est pas vide et se décompresse
sudo sh -c "gzip -t /var/backups/pre-reinstall/$C.sql.gz && zcat /var/backups/pre-reinstall/$C.sql.gz | head -5"
```

`pg_dumpall` inclut les rôles et toutes les bases du conteneur : la
restauration dans un PostgreSQL neuf ne dépend pas des réglages de Coolify.

### 1.4 Volumes Docker

Arrêter l’application concernée dans Coolify avant d’archiver ses volumes
(cohérence), puis :

```bash
V=<nom_du_volume>
sudo docker run --rm -v "$V":/data:ro -v /var/backups/pre-reinstall:/backup \
  debian:trixie tar -C /data -czf /backup/volume-"$V".tar.gz .
sudo tar -tzf /var/backups/pre-reinstall/volume-"$V".tar.gz | head
```

### 1.5 MonoOps et fichiers système

```bash
sudo apt install -y sqlite3
sudo -u monoops sqlite3 /var/lib/monoops/monoops.db ".backup '/var/lib/monoops/backup-pre-reinstall.db'"
sudo tar -czf /var/backups/pre-reinstall/systeme.tar.gz \
  /etc/ssh/sshd_config.d /etc/docker/daemon.json /etc/ufw /etc/fail2ban \
  /etc/monoops /var/lib/monoops/backup-pre-reinstall.db
sudo tar -czf /var/backups/pre-reinstall/coolify-data.tar.gz /data/coolify
```

### 1.6 Copie hors du serveur et vérification

```bash
# Depuis le poste d'administration
ssh alex@IP_DU_DELL 'cd /var/backups/pre-reinstall && sudo sha256sum *' > SHA256SUMS.serveur
rsync -a --rsync-path="sudo rsync" alex@IP_DU_DELL:/var/backups/pre-reinstall/ ~/Backups/homelab/pre-reinstall/
cd ~/Backups/homelab/pre-reinstall && sha256sum -c ../SHA256SUMS.serveur   # adapter le chemin
```

Chiffrer la copie hors site (archives contenant des dumps et des secrets),
par exemple avec `age` ou un conteneur chiffré. Tester la restauration d’au
moins un dump dans un PostgreSQL jetable :

```bash
docker run -d --name pgtest -e POSTGRES_PASSWORD=test postgres:18-alpine
zcat <conteneur>.sql.gz | docker exec -i pgtest psql -U postgres
docker exec pgtest psql -U postgres -c '\l'
docker rm -f pgtest
```

**Ne réinstaller qu’une fois ces copies vérifiées.**

---

## 2. Après la réinstallation

1. Provisionner ([`installation-debian13.md`](installation-debian13.md)).
2. Créer l’administrateur DeployOps et recréer les applications dans la
   console (dépôts, variables d’environnement exportées, domaines).
3. Restaurer les bases des applications **avant** leur premier démarrage
   applicatif : déployer la base seule, puis
   `zcat <dump>.sql.gz | sudo docker exec -i <conteneur> psql -U <utilisateur>`.
4. Restaurer les volumes : arrêter l’application, puis
   `sudo docker run --rm -v <volume>:/data -v <dossier>:/backup debian:trixie tar -C /data -xzf /backup/volume-<nom>.tar.gz`.
5. MonoOps : reconfigurer ([`monoops.md`](monoops.md#5-réinstallation-de-debian)).
6. Supprimer `/var/backups/pre-reinstall` du serveur seulement quand les
   applications sont validées (décision manuelle).

Coolify n’est pas réinstallé. Sur un système **non** réinstallé, ses
conteneurs et volumes ne sont supprimés qu’après l’étape 1 complète, la
validation des applications sous DeployOps et un accord explicite.

---

## 3. Sauvegardes courantes

### 3.1 DeployOps (automatisé)

`deployops-backup.timer` lance chaque nuit (03:17, ±10 min)
`/opt/deployops/backup.sh backup /var/backups/deployops` : `pg_dump` de la
base de DeployOps, rapports, projets Compose, manifeste avec l’identifiant
public de la clé ; 14 archives gardées. Le rôle lance aussi une sauvegarde
avant chaque changement de version.

```bash
systemctl list-timers deployops-backup.timer
journalctl -u deployops-backup.service -n 20
ls -l /var/backups/deployops
```

Restauration (même `DEPLOYOPS_DATA_DIR`, **clé d’origine** dans le Vault) :

```bash
cd /opt/deployops && sudo ./backup.sh restore /var/backups/deployops/deployops-<date>.tar.gz
```

Puis redéployer les applications depuis la console (leurs images et
conteneurs ne sont pas dans l’archive).

### 3.2 Données des applications (non automatisé)

`backup.sh` ne sauvegarde **pas** les bases ni les volumes des applications
déployées par DeployOps (Coolify faisait des `pg_dump` planifiés ; ce n’est
plus le cas). À mettre en place par application, par exemple :

- un `pg_dump` planifié écrivant dans `/var/backups/apps/` ;
- puis la sauvegarde restic de MonoOps de `/var/backups/apps` et
  `/var/backups/deployops` vers une destination hors serveur.

### 3.3 Hôte (MonoOps)

Module Sauvegardes de MonoOps (restic) : dépôt sous `/mnt`, `/media`, `/srv`
ou `/var/backups` (HDD monté manuellement) ou distant. Le mot de passe du
dépôt n’est affiché qu’une fois : le garder hors ligne.

---

## 4. Secrets

| Secret | Emplacement | Sauvegarde |
| --- | --- | --- |
| Vault Ansible + son mot de passe | poste d’administration | copie chiffrée hors machine |
| Clé de chiffrement DeployOps | Vault, `/opt/deployops/.env` | **aussi** dans un gestionnaire de mots de passe : sans elle, les secrets des archives DeployOps sont perdus |
| Jetons Cloudflare | Vault | régénérables dans Cloudflare |
| Mots de passe restic | hors ligne | indispensables |

## 5. Liste de contrôle périodique

- [ ] `deployops-backup.timer` actif, dernière archive < 24 h
- [ ] archives DeployOps et dumps applicatifs copiés hors du serveur
- [ ] restauration testée au moins une fois par trimestre (date notée)
- [ ] Vault et clé DeployOps récupérables sans le serveur
- [ ] aucun port PostgreSQL/Redis publié (`sudo docker ps`)
