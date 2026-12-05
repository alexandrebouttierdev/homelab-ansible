# Docker Engine et Docker Compose

Rôle : `roles/docker`, playbook dédié `playbooks/docker.yml`.

## 1. Installation

- Dépôt officiel `download.docker.com/linux/debian`, suite `trixie`, source
  deb822 `/etc/apt/sources.list.d/docker.sources`, clé
  `/etc/apt/keyrings/docker.asc` (méthode de la documentation Docker).
- Paquets : `docker-ce`, `docker-ce-cli`, `containerd.io`,
  `docker-buildx-plugin`, `docker-compose-plugin` (commande `docker compose`,
  pas l’ancien `docker-compose` Python).
- `docker.service` activé au démarrage. Le rôle s’arrête avec un message clair
  si APT ne propose pas `docker-ce` pour Debian 13.

## 2. Configuration du démon (`/etc/docker/daemon.json`)

| Réglage | Valeur | Variable | Pourquoi |
| --- | --- | --- | --- |
| Pilote de journaux | `json-file`, `10m` × 3 | `docker_log_max_size`, `docker_log_max_file` | rotation (SSD) ; lisible par CrowdSec via l’API Docker |
| `live-restore` | `true` | `docker_live_restore` | les conteneurs survivent à un redémarrage du démon |
| `userland-proxy` | `false` | `docker_userland_proxy` | publication par iptables, pas de processus `docker-proxy` par port |
| Pool d’adresses | `172.20.0.0/14` en `/24` | `docker_address_pool_base`, `docker_address_pool_size` | aucun chevauchement avec le LAN ni les VLAN prévus ; le réseau `edge` de DeployOps (`172.31.250.0/24`) est fixé par DeployOps |
| Écoute TCP | interdite | — | une tâche vérifie l’absence de `tcp://` |

Le pilote réel se vérifie avec
`sudo docker info --format '{{.LoggingDriver}}'` (attendu : `json-file`).

## 3. Démarrage automatique et politiques de redémarrage

- `docker.service` est activé ; les services de DeployOps ont
  `restart: unless-stopped` (définis par DeployOps) et redémarrent après un
  reboot. Le service `migrate` (`restart: "no"`) s’exécute à chaque
  `docker compose up` avant l’API et le Worker.
- Un conteneur arrêté à la main (`docker compose stop <service>`) reste
  arrêté après un reboot : c’est le sens de `unless-stopped`.

## 4. Réseaux, volumes et permissions

| Objet | Origine | Contenu |
| --- | --- | --- |
| réseau `deployops_internal` | DeployOps | PostgreSQL, Redis ; `internal: true` (aucun accès Internet) |
| réseau `deployops_edge` (`172.31.250.0/24`) | DeployOps | Traefik `.10`, cloudflared `.20`, API et Worker |
| réseau `deployops_build` | DeployOps | BuildKit rootless |
| volume `deployops_postgres-data` | DeployOps | base de DeployOps |
| volume `deployops_redis-data` | DeployOps | file d’attente |
| volume `deployops_buildkit-cache` | DeployOps | cache de build (régénérable) |
| `/var/lib/deployops` (UID 10001) | `setup.sh` de DeployOps | configuration Traefik, certificats, rapports, projets Compose |

- `alex` n’est pas dans le groupe `docker` (`docker_add_admin_user: false`) :
  utiliser `sudo docker …`. Le groupe `docker` équivaut à root.
- Seuls `deployops-worker` (socket monté, choix de DeployOps) et
  `monoops-docker-proxy` (lecture seule) accèdent au socket.

## 5. Ports exposés

| Port publié | Conteneur | Liaison |
| --- | --- | --- |
| 80, 443 | `deployops-traefik` | `127.0.0.1` (`deployops_http_port`, `deployops_https_port`) |
| 8080 | `deployops-api` | `127.0.0.1` |

Aucun autre port n’est publié par Ansible. PostgreSQL (`5432`) et Redis
(`6379`) ne doivent jamais l’être. Les applications déployées sont servies par
Traefik, sans port propre.

Contrôle : `sudo docker ps --format '{{.Names}}\t{{.Ports}}'`.

## 6. Filtre `DOCKER-USER`

Les ports publiés par Docker passent par la chaîne `FORWARD`, que UFW ne
filtre pas. Le rôle installe :

- `/usr/local/sbin/docker-user-filter` : remplace **atomiquement** la chaîne
  dédiée `HOMELAB-DOCKER-USER` (`iptables-restore --noflush`) et insère un
  saut vers elle en tête de `DOCKER-USER`, sans jamais vider `DOCKER-USER` ;
- `docker-user-filter.service` (`oneshot`, `PartOf=docker.service`) : rejoue
  le script à chaque démarrage ou redémarrage de Docker. Docker recrée
  `DOCKER-USER` vide à son démarrage ; les anciennes règles posées par
  `ansible.builtin.iptables` étaient donc perdues au premier reboot.

Contenu de la chaîne : connexions établies, `127.0.0.1`, `admin_cidr` et
`172.16.0.0/12` (réseaux Docker, trafic sortant des conteneurs) acceptés ;
le reste rejeté.

```bash
sudo iptables -S DOCKER-USER          # « -A DOCKER-USER -j HOMELAB-DOCKER-USER »
sudo iptables -S HOMELAB-DOCKER-USER
sudo systemctl status docker-user-filter.service
```

Retour arrière (laisse Docker sans filtre complémentaire) :

```bash
sudo /usr/local/sbin/docker-user-filter remove
sudo systemctl disable --now docker-user-filter.service
```

## 7. Interactions avec UFW, nftables et CrowdSec

- Debian 13 utilise `iptables-nft` : UFW, Docker et le filtre ci-dessus
  écrivent tous dans les tables nftables `ip filter` / `ip nat` via
  l’interface iptables ; ils cohabitent sans se vider mutuellement.
- Ne pas installer de règles `nft` « brutes » dans la table `ip filter` :
  elles seraient incompatibles avec l’interface iptables.
- Le bouncer CrowdSec nftables (désactivé) crée **ses propres tables**
  (`crowdsec`, `crowdsec6`) ; le rôle le limite au hook `input`
  ([`crowdsec.md`](crowdsec.md#6-passer-en-blocage)).
- Ne jamais lancer `iptables -F` ou `nft flush ruleset` : cela supprime les
  règles NAT de Docker et coupe les conteneurs.

## 8. Mise à jour de Docker

`apt upgrade` met Docker à jour comme tout paquet. Avec `live-restore`, le
redémarrage du démon ne coupe pas les conteneurs ; vérifier ensuite
`docker-user-filter.service` (relancé automatiquement) et
`sudo docker compose --project-directory /opt/deployops ps`.
