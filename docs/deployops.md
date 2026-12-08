# DeployOps : installation, exploitation et mise à jour

[DeployOps](https://github.com/alexandrebouttierdev/deployops) remplace
Coolify pour déployer les applications (dépôts Git, builds, domaines,
HTTPS par Cloudflare). Il tourne en Docker Compose dans `/opt/deployops`,
selon le guide amont `docs/installation/homelab-cloudflare-tunnel.md`, que
le rôle `deployops` automatise sans en changer les fichiers.

## 1. Ce que fait le rôle

| Étape | Détail |
| --- | --- |
| Contrôles | Docker présent, URL publique en `https://` (refuse `example.com`), secrets du Vault présents et bien formés, jeton du tunnel distinct de celui du cloudflared natif |
| Espaces de noms utilisateur | BuildKit rootless les exige ; un réglage sysctl (`/etc/sysctl.d/60-deployops-userns.conf`) n’est posé que si le noyau les restreint |
| Code | archive de la dernière release GitHub, au commit exact de son étiquette, extraite dans `/usr/local/src/deployops` |
| Image | `docker build` → `deployops:<12 premiers caractères du commit de la release>` (aucune image n’est publiée) ; sautée si l’image existe |
| Sauvegarde avant mise à jour | `backup.sh backup` si la version change et que PostgreSQL tourne ; un échec arrête la mise à jour |
| Fichiers | `compose.yaml`, `env.example`, `setup.sh`, `backup.sh` copiés tels quels ; `traefik.yaml` copié avec un seul ajout : l’en-tête `Cf-Connecting-Ip` dans le journal d’accès (pour CrowdSec) |
| `.env` (`0600`) | généré depuis l’inventaire et le Vault, toutes les clés de `env.example` |
| `setup.sh` | crée `/var/lib/deployops` (UID 10001), complète `.env` sans rien remplacer |
| Démarrage | `docker compose up --detach --wait` (migrations comprises) |
| Sauvegarde quotidienne | `deployops-backup.timer` (03:17) → `/var/backups/deployops`, 14 archives |

Le rôle ne crée **pas** l’administrateur, ni les applications, ni leurs
domaines : cela se fait dans la console.

## 2. Préparer Cloudflare (manuel)

Suivre les étapes 2 et 3 du guide amont (`homelab-cloudflare-tunnel.md`) :

1. Zone DNS du domaine gérée par Cloudflare, **Always Use HTTPS** activé.
2. Zero Trust → Networks → Tunnels → **Create a tunnel** (type Cloudflared).
   Copier le jeton ; **ne pas** installer le connecteur proposé (DeployOps le
   fournit dans son Compose).
3. Routes publiques du tunnel : `deploy.<domaine>` et, pour les
   applications, `*.<domaine>` (avec l’enregistrement CNAME `*` proxifié),
   service **HTTP** `http://deployops-traefik:80`.

Ce tunnel est propre à DeployOps. Le rôle natif `cloudflared`
(`cloudflared_enabled`, désactivé) ne sert qu’à un autre tunnel, pour un
service hors DeployOps : deux connecteurs ne doivent jamais partager un même
jeton (le rôle le vérifie).

## 3. Variables

`inventory/group_vars/all/main.yml` :

| Variable | Valeur par défaut | Rôle |
| --- | --- | --- |
| `deployops_enabled` | `true` | installer DeployOps |
| `deployops_public_url` | `https://deploy.example.com` | **à remplacer** par le nom publié dans le tunnel |
| `deployops_http_port` / `deployops_https_port` | `127.0.0.1:80` / `127.0.0.1:443` | Traefik lié à la boucle locale |
| `deployops_api_port` | `8080` | API locale (diagnostic) |
| `deployops_buildkit_memory` / `_cpus` / `_keep_storage_mb` | `4g` / `2` / `10000` | limites du démon de build |
| `deployops_edge_traefik_ip` / `deployops_edge_cloudflared_ip` | `172.31.250.10` / `.20` | adresses fixes de DeployOps |
| `deployops_backup_timer_enabled` | `true` | sauvegarde quotidienne |
| `deployops_backup_dir` / `_keep` / `_on_calendar` | `/var/backups/deployops` / `14` / `03:17` | |

La version n’est pas une variable d’inventaire. Chaque exécution installe la
dernière release GitHub de DeployOps, au commit exact de son étiquette.

Vault (`ansible-vault edit inventory/group_vars/all/vault.yml`) :

```yaml
deployops_cloudflare_tunnel_token: "<jeton du tunnel>"
deployops_postgres_password: "<openssl rand -hex 24>"
deployops_redis_password: "<openssl rand -hex 24>"
deployops_encryption_key: "<openssl rand -base64 32>"   # ou la clé d'origine
deployops_encryption_previous_keys: ""
```

La **clé de chiffrement** protège les secrets stockés par DeployOps (jetons
Git, variables secrètes des applications). Elle n’est jamais dans les
archives de sauvegarde. La perdre rend ces secrets irrécupérables : en garder
une copie hors du serveur, en plus du Vault.

## 4. Installation

```bash
ansible-playbook playbooks/site.yml --ask-become-pass --ask-vault-pass
# ou seulement DeployOps :
ansible-playbook playbooks/deployops.yml --ask-become-pass --ask-vault-pass
```

Le premier build de l’image prend plusieurs minutes (téléchargement des
modules Node et Go). Puis créer l’administrateur (commande du guide amont,
mot de passe demandé deux fois, 12 caractères au moins) :

```bash
cd /opt/deployops
sudo docker compose run --rm --no-deps api deployops-api create-admin --email <vous@domaine>
sudo docker compose logs cloudflared   # « Registered tunnel connection »
```

Ouvrir `https://deploy.<domaine>` ; le certificat est celui de Cloudflare.

## 5. Exploitation

```bash
cd /opt/deployops
sudo docker compose ps                     # 7 services, dont migrate terminé
sudo docker compose logs --tail 50 api worker traefik cloudflared
curl -fsS http://127.0.0.1:8080/ready      # API prête
systemctl list-timers deployops-backup.timer
```

Diagnostic du tunnel : tableau « Diagnostic » du guide amont (jeton, route
`http://deployops-traefik:80`, `DEPLOYOPS_PUBLIC_URL`).

## 6. Mise à jour

Relancer `playbooks/deployops.yml`. Le rôle interroge la dernière release,
puis le commit de son étiquette.

1. Lire le changelog de DeployOps depuis la version en place.
2. Si ce commit diffère de l’image installée et que PostgreSQL tourne,
   `backup.sh` s’exécute avant toute copie. Un échec arrête la mise à jour.
3. L’archive de ce commit est téléchargée, l’image
   `deployops:<12 caractères>` est construite, les fichiers sont copiés,
   `setup.sh` complète les nouvelles variables, puis `up --wait` applique
   les migrations.
4. Si `traefik.yaml` a changé de structure, le rôle s’arrête avec un message
   explicite avant d’écrire la configuration Traefik : adapter la tâche
   « Installer la configuration Traefik ».

Retour arrière : restaurer l’archive prise avant la mise à jour. Les
migrations ne s’annulent pas. L’image précédente est encore sur l’hôte. La
prochaine exécution du rôle réinstalle la dernière release : la relancer
une fois une release corrigée publiée. Pour rester sur l’image précédente
en attendant, remettre son nom (`deployops:` suivi des 12 caractères du
commit) dans `DEPLOYOPS_IMAGE` de `/opt/deployops/.env` et exécuter
`docker compose up` sans relancer Ansible.

```bash
cd /opt/deployops && sudo ./backup.sh restore /var/backups/deployops/deployops-<date>.tar.gz
```

## 7. Sauvegarde et restauration

Voir [`backup-restore.md`](backup-restore.md). En résumé : `backup.sh`
sauvegarde la base, les rapports et les projets Compose de DeployOps, pas la
clé ni les **données des applications déployées** (leurs volumes et bases),
qui demandent leurs propres sauvegardes.

## 8. Applications : PostgreSQL et API

Les bases et API des applications sont déployées par DeployOps (Compose ou
image), jamais par Ansible ni en paquets Debian. Ne pas publier leurs ports :
elles sont servies par Traefik. Limites mémoire conseillées : PostgreSQL
1–2 Gio, API Node ~512 Mio (`NODE_OPTIONS=--max-old-space-size=384`).

## 9. Désinstallation

Non automatisée (données) : `sudo docker compose down` dans `/opt/deployops`
arrête les services sans supprimer les volumes. Supprimer les volumes
(`down --volumes`) ou `/var/lib/deployops` détruit la base : seulement après
une sauvegarde vérifiée et un accord explicite.
