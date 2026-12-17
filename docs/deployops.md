# DeployOps : installation, exploitation, mise à jour et réinitialisation

[DeployOps](https://github.com/alexandrebouttierdev/deployops) déploie les
applications (dépôts Git, builds, domaines et routage) dans Docker Compose,
sous `/opt/deployops`. Le rôle Ansible automatise l'installation, la
configuration et les mises à jour, sans gérer les applications déployées.

## 1. Modes d'exposition

Le rôle prend en charge deux modes mutuellement exclusifs :

| Mode | URL de la console | Traefik | Cloudflare |
| --- | --- | --- | --- |
| `cloudflare-tunnel` | `https://deploy.<domaine>` | ports liés à `127.0.0.1` | tunnel sortant, profil Compose `tunnel` |
| `lan` | `http://<IPv4-du-serveur>` | HTTP sur l'IPv4 LAN, port 80 uniquement | aucun tunnel ni jeton requis |

Le mode `direct` de DeployOps n'est volontairement pas automatisé par ce
rôle. Ne pas exposer le mode LAN sur Internet : il utilise HTTP sans
certificat public et doit rester limité au réseau local de confiance.

## 2. Configuration

Les variables sont dans `inventory/group_vars/all/main.yml`. Le mode par
défaut reste `cloudflare-tunnel` afin de ne pas changer implicitement
l'exposition du serveur existant.

### Mode LAN

Renseigner l'adresse IPv4 réelle du Dell sur le LAN derrière OPNsense.
Ne pas utiliser l'adresse d'une autre VM ou d'un autre hôte.

```yaml
deployops_exposure: lan
deployops_lan_bind_addr: "10.0.10.20" # exemple : remplacer par l'IPv4 réelle
deployops_public_url: "http://10.0.10.20"
```

Le rôle génère les variables suivantes dans `/opt/deployops/.env` :

- `LAN_BIND_ADDR` : adresse d'écoute de Traefik ;
- `HTTP_PORT=80` ;
- `COMPOSE_FILE=/opt/deployops/compose.yaml:/opt/deployops/compose.lan.yaml`.

Le fichier amont `compose.lan.yaml` remplace la publication des ports
Traefik : seul le port HTTP 80 est lié à l'adresse LAN. Le port 443 n'est
pas publié et le service `cloudflared` n'est pas activé.

Le mode LAN exige Docker Compose **2.24.4 ou plus récent** (syntaxe
`!override`). La validation Ansible vérifie la version avant toute
installation ou mise à jour. Le pare-feu hôte autorise le port 80 uniquement
depuis `admin_cidr`. Le filtre `DOCKER-USER` laisse passer ce réseau
d'administration et bloque les autres accès aux adresses privées.

L'accès est en HTTP : les identifiants et les sessions ne sont pas chiffrés
sur le réseau. Utiliser uniquement sur un LAN de confiance et ne créer
aucune redirection de port sur la box ou OPNsense.

### Mode Cloudflare Tunnel

```yaml
deployops_exposure: cloudflare-tunnel
deployops_public_url: "https://deploy.<domaine>"
deployops_http_port: "127.0.0.1:80"
deployops_https_port: "127.0.0.1:443"
```

Dans Cloudflare Zero Trust → Networks → Tunnels, créer un tunnel et
renseigner son jeton dans le Vault :

```yaml
deployops_cloudflare_tunnel_token: "<jeton du tunnel DeployOps>"
```

Routes publiques : `deploy.<domaine>` et, si nécessaire, `*.<domaine>`,
service HTTP `http://deployops-traefik:80`. Le connecteur est fourni par
DeployOps ; ne pas installer un second connecteur avec le même jeton.

Le rôle n'exige le jeton Cloudflare que dans ce mode. Il doit rester distinct
du jeton du rôle `cloudflared` natif.

## 3. Variables et secrets

| Variable | Valeur / rôle |
| --- | --- |
| `deployops_enabled` | active l'installation |
| `deployops_exposure` | `lan` ou `cloudflare-tunnel` |
| `deployops_lan_bind_addr` | IPv4 réelle du serveur, obligatoire en LAN |
| `deployops_public_url` | URL canonique correspondant au mode |
| `deployops_http_port` / `deployops_https_port` | ports loopback en mode tunnel |
| `deployops_api_port` | API locale de diagnostic, défaut 8080 |
| `deployops_buildkit_memory` / `_cpus` / `_keep_storage_mb` | ressources BuildKit |
| `deployops_backup_timer_enabled` | sauvegarde quotidienne |
| `deployops_backup_dir` / `_keep` / `_on_calendar` | répertoire, rétention et horaire |

Secrets dans `inventory/group_vars/all/vault.yml` :

```yaml
deployops_postgres_password: "<openssl rand -hex 24>"
deployops_redis_password: "<openssl rand -hex 24>"
deployops_encryption_key: "<openssl rand -base64 32>"
deployops_encryption_previous_keys: ""
# Requis seulement en mode cloudflare-tunnel :
deployops_cloudflare_tunnel_token: "<jeton du tunnel>"
```

La clé de chiffrement protège les secrets stockés par DeployOps (jetons Git,
variables secrètes des applications). Elle n'est jamais dans les archives
de sauvegarde. La perdre rend ces secrets irrécupérables : conserver une
copie hors du serveur, en plus du Vault. Ne jamais afficher ni versionner
les valeurs du Vault.

## 4. Installation et mise à jour

```bash
ansible-playbook playbooks/deployops.yml --ask-become-pass --ask-vault-pass
```

Le rôle récupère la dernière release GitHub, résout le commit exact,
construit l'image localement, copie les deux fichiers Compose et les scripts,
génère `.env` (mode 0600), exécute `setup.sh`, puis démarre les services.
Avant une mise à jour de version, il exécute `backup.sh backup` si PostgreSQL
est actif ; une erreur de sauvegarde arrête la mise à jour.

Créer ensuite l'administrateur depuis le répertoire d'installation :

```bash
cd /opt/deployops
sudo docker compose run --rm --no-deps api deployops-api create-admin --email <vous@domaine>
```

Ouvrir l'URL définie dans `deployops_public_url`. En mode tunnel, vérifier
également le journal de `cloudflared` ; cette étape ne s'applique pas au LAN.

## 5. Exploitation et sauvegardes

```bash
cd /opt/deployops
sudo docker compose ps
sudo docker compose logs --tail 50 api worker traefik
curl -fsS http://127.0.0.1:8080/ready
systemctl list-timers deployops-backup.timer
```

La sauvegarde quotidienne utilise `backup.sh` et conserve les archives dans
`/var/backups/deployops`. Elle contient la base DeployOps, les rapports et
les projets Compose de DeployOps, mais pas la clé de chiffrement ni les
bases/volumes des applications déployées. Ces dernières nécessitent leurs
propres sauvegardes.

## 6. Réinitialisation complète de DeployOps

La réinitialisation est désactivée par défaut. Elle est destructive : elle
supprime la base PostgreSQL DeployOps, Redis, le cache BuildKit, les données
dans `/var/lib/deployops` et les fichiers d'installation. Le rôle impose
deux confirmations et vérifie avant suppression que le projet Compose est
bien `deployops`, qu'il ne déclare que ses trois volumes internes attendus
et qu'aucun volume n'est externe.

Avant la suppression, le rôle exécute `backup.sh backup` et vérifie que
l'archive créée est présente et non vide. Si PostgreSQL ne tourne pas ou si
la sauvegarde échoue, la réinitialisation s'arrête sans supprimer les
volumes. Les archives dans `/var/backups/deployops` sont conservées.

Pour demander explicitement une réinitialisation :

```yaml
deployops_reset: true
deployops_reset_confirm: "DELETE_DEPLOYOPS_DATA"
```

Puis lancer le playbook ciblé. Après son exécution, remettre immédiatement
les deux variables à leurs valeurs sûres :

```yaml
deployops_reset: false
deployops_reset_confirm: ""
```

La procédure ne lance aucun `docker volume prune`, `docker system prune`
ou suppression globale. Elle ne supprime que les volumes du projet Compose
DeployOps vérifiés, ainsi que ses propres chemins. Les conteneurs, bases et
volumes des projets applicatifs distincts ne sont pas ciblés. Les images
Docker ne sont pas purgées.

## 7. Retour arrière

Avant une mise à jour, l'archive créée par le rôle est conservée. Pour
restaurer une sauvegarde DeployOps, utiliser le script amont :

```bash
cd /opt/deployops
sudo ./backup.sh restore /var/backups/deployops/deployops-<date>.tar.gz
```

La restauration nécessite la clé de chiffrement d'origine (ou une clé
précédente déclarée dans `DEPLOYOPS_ENCRYPTION_PREVIOUS_KEYS`). Une
réinitialisation ne constitue pas une sauvegarde des données des
applications : leurs bases et volumes sont hors du périmètre de
`backup.sh`.
