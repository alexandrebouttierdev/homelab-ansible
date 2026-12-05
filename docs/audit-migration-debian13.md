# Audit et plan : réinstallation Debian 13, DeployOps et CrowdSec

Date : 5 décembre 2026. Branche : `claude/homelab-ansible-debian13-migration-fpvdni`.

Ce document trace l’audit du dépôt avant modification, les décisions prises et
le plan appliqué. Il complète [architecture.md](architecture.md), qui décrit
l’état cible.

> **Limite de l’audit.** Le serveur réel (`192.168.1.17`) n’était pas
> joignable depuis l’environnement de travail : l’état décrit ici est celui du
> dépôt, pas celui de la machine. Avant la réinstallation, lancer
> `playbooks/pre-reinstall-inventory.yml` (lecture seule) pour relever l’état
> réel : conteneurs, volumes, bases, pilote de journalisation, fichiers à
> sauvegarder.

---

## 1. Audit de l’existant

### 1.1 Architecture actuelle

| Couche | Composant | Géré par |
| --- | --- | --- |
| Système | Debian 13, paquets, Chrony, journald, unattended-upgrades, needrestart | rôle `base` |
| Accès | compte `alex`, clé SSH, sudo avec mot de passe | `bootstrap.yml`, rôle `admin_user` |
| Sécurité hôte | SSH durci, AppArmor, UFW, Fail2ban (SSH), sysctl | rôles `ssh`, `apparmor`, `firewall`, `fail2ban`, `sysctl` |
| Mémoire | swap fichier 2 Gio | rôle `swap` |
| Conteneurs | Docker Engine officiel, Compose, Buildx, `daemon.json`, filtrage `DOCKER-USER` | rôle `docker` |
| Déploiement | **Coolify** (script officiel, `/data/coolify`) | rôle `coolify` |
| Supervision | MonoOps 3.0.0 (binaires natifs systemd, SQLite, restic, Grype, polkit) | rôle `monoops` |
| Publication | cloudflared natif (`cloudflared-homelab.service`), **désactivé** (`cloudflared_enabled: false`) | rôle `cloudflared` |
| Contrôles | vérifications post-déploiement | rôle `verify` |

Playbooks : `bootstrap`, `preflight`, `site`, `security`, `docker`,
`monitoring`, `cloudflare-tunnel`, `verify`. CI GitHub Actions : contrôles
statiques uniquement, sans accès au serveur.

### 1.2 Services déployés (selon le dépôt)

- Natifs systemd : `ssh`, `chrony`, `fail2ban`, `apparmor`, `ufw`, `docker`,
  `monoops.service`, `monoops-docker-proxy.socket`, unités à la demande de
  MonoOps (`monoops-backup@`, `monoops-vulnscan`, `monoops-journal-vacuum@`),
  `cloudflared-homelab.service` si activé.
- Conteneurs : Coolify et son proxy Traefik, PostgreSQL et les API NestJS
  déployés par Coolify (hors dépôt).

**MonoOps n’est pas conteneurisé** : c’est un binaire Go natif sous systemd.
Il lit Docker via son proxy restreint `monoops-docker-proxy` (routes GET en
liste blanche). Il n’a ni volume Docker ni conteneur à préserver ; ses données
sont `/var/lib/monoops` (SQLite), `/etc/monoops/manager.yaml` et la clé
chiffrée `/etc/credstore.encrypted/monoops-secrets-key`.

### 1.3 Éléments exclusivement liés à Coolify

| Élément | Emplacement |
| --- | --- |
| Rôle complet | `roles/coolify/` |
| Variables | `coolify_enabled`, `coolify_installer_url`, `coolify_data_dir`, `coolify_dashboard_port`, `coolify_ports`, `coolify_docker_address_pool_base/size` |
| Règles UFW 8000, 6001, 6002, 80, 443 | `roles/firewall/tasks/main.yml` |
| Contrôle d’installation et URL :8000 | `roles/verify/tasks/main.yml` |
| Refus du port Coolify pour MonoOps | `roles/monoops/tasks/install.yml` |
| Pool d’adresses Docker nommé « coolify » | `roles/docker/templates/daemon.json.j2` |
| Documentation | README, AGENTS, CLAUDE, `.cursor`, `docs/*`, bannières SVG |

Le pool d’adresses `172.20.0.0/14` en `/24` n’est **pas** propre à Coolify :
il évite les chevauchements avec les futurs VLAN `10.0.x.x`. Il est conservé
sous un nom neutre.

### 1.4 DeployOps (dépôt réel consulté)

Source : `alexandrebouttierdev/deployops`, branche `dev`, commit
`67422758b71c5da1104d0537362a8e06d6485417` (aucune release publiée).

- Installation recommandée : **Docker Compose**, projet `deployops`
  (`deploy/compose/compose.yaml`, à ne pas modifier, configuration par `.env`).
- Services : `postgres` (18.7), `redis` (8.12), `buildkitd` (rootless),
  `traefik` (v3.7.18, IP fixe `172.31.250.10`), `cloudflared` (profil
  `tunnel`, IP fixe `172.31.250.20`), `migrate`, `api`, `worker`.
- Réseaux : `internal` (sans Internet), `edge` (`172.31.250.0/24`, adresses
  dynamiques limitées à `.128/25`), `build`.
- Volumes : `postgres-data`, `redis-data`, `buildkit-cache` ; répertoire de
  données `/var/lib/deployops` (UID 10001).
- Ports : Traefik `80/443` (publiables sur `127.0.0.1` en mode tunnel), API
  `127.0.0.1:8080`, API Traefik `8082` interne.
- Secrets : `POSTGRES_PASSWORD`, `DEPLOYOPS_REDIS_PASSWORD`,
  `DEPLOYOPS_ENCRYPTION_KEY` (32 octets base64, **irrécupérable si perdue**),
  `CLOUDFLARE_TUNNEL_TOKEN`.
- Mode homelab : `DEPLOYOPS_EXPOSURE=cloudflare-tunnel` ; HTTPS terminé par
  Cloudflare, Traefik en HTTP derrière le tunnel ; seule l’adresse de
  `cloudflared` voit ses en-têtes `X-Forwarded-*` conservés.
- Sauvegarde : `backup.sh` (pg_dump + rapports + projets Compose, **sans la
  clé**, rotation 14 archives). Les volumes des applications ne sont pas
  sauvegardés par DeployOps.
- Mise à jour : sauvegarde, nouvelle image, copie des fichiers, `setup.sh`,
  `docker compose up -d --wait` (migrations comprises).
- Le Worker a accès au socket Docker (≈ root) : risque accepté par l’ADR-008.
- Validation déclarée par le projet : CI complète, **pas encore validé sur un
  vrai serveur avec un vrai tunnel**.

### 1.5 Adaptations Debian 13 constatées

| Point | Constat | Action |
| --- | --- | --- |
| Debian minimale sans python3 | déjà géré par `bootstrap.yml` (raw) | conservé |
| `deb822_repository` | exige `python3-debian`, absent d’une Debian minimale : le rôle `cloudflared` échouerait | ajout du prérequis |
| OpenSSH 10 (`sshd-session`) | les parseurs CrowdSec acceptent `sshd-session` et `sshd` | vérifié dans le hub |
| CrowdSec Debian | Debian 13 ne fournit que 1.4.6 ; le dépôt officiel `any/any` fournit 1.8.x | dépôt officiel |
| Docker 28+/29 | `DOCKER-USER` créée vide (pas de `RETURN` initial), iptables via nftables | conservé |
| `DOCKER-USER` | règles posées par le module `iptables`, **non persistantes** : perdues à chaque redémarrage | unité systemd dédiée |
| journald seul | pas de `/var/log/auth.log` : CrowdSec doit lire le journal explicitement | acquisition `journalctl` |
| Espaces de noms utilisateur | autorisés par défaut sur Debian 13 (BuildKit rootless) | contrôle dans le rôle `deployops` |

### 1.6 CrowdSec : points qui empêchent une détection effective

1. **Liste blanche par défaut** : le parseur `crowdsecurity/whitelists` ignore
   `10.0.0.0/8`, `172.16.0.0/12` et `192.168.0.0/16`. SSH n’étant ouvert qu’au
   LAN, **aucune attaque SSH ne serait jamais détectée**. Il est remplacé par
   une liste blanche ciblée (boucle locale, réseaux Docker, poste
   d’administration) appliquée après détection.
2. **IP client derrière le tunnel** : le champ `ClientHost` du journal Traefik
   est l’adresse de `cloudflared` (`172.31.250.20`), pas celle du visiteur.
   Traefik conserve l’en-tête `Cf-Connecting-Ip` dans son journal, et un
   parseur local remplace l’adresse uniquement quand la requête vient de
   `cloudflared`.
3. **Journaux Docker** : pilote `json-file` (rotation `10m` × 3). CrowdSec lit
   les conteneurs nommés via l’API Docker ; seul `deployops-traefik` est
   acquis (voir [crowdsec.md](crowdsec.md) pour les sources écartées).
4. **Acquisitions en double** (constaté au test) : le postinst du paquet lance
   `cscli setup unattended`, qui crée `setup.sshd.yaml` (même filtre journald
   que l’acquisition du rôle : chaque échec SSH compté deux fois) et
   `setup.linux.yaml` (fichiers `/var/log/*` absents sur Debian 13).
   Le rôle installe le paquet avec `CROWDSEC_SETUP_UNATTENDED_DISABLE=1`
   (variable prévue par CrowdSec pour les outils d’automatisation) et retire
   ces fichiers s’ils existent ; lors des mises à jour, `cscli setup`
   s’arrête de lui-même devant les fichiers du rôle.
5. **Port de l’API locale** : `127.0.0.1:8080` par défaut, déjà pris par
   l’API DeployOps ; le paquet ne démarre alors pas CrowdSec. L’API locale
   est déplacée sur `127.0.0.1:8095`.

---

## 2. Plan de modification

### 2.1 À conserver

- Tous les rôles système et sécurité : `base`, `admin_user`, `apparmor`,
  `ssh`, `firewall`, `fail2ban`, `sysctl`, `swap`, `docker`.
- `bootstrap.yml`, `preflight.yml`, `scripts/first-run.sh`, la CI.
- **MonoOps intégralement** : rôle, version épinglée, empreintes, modules,
  polkit, port `9090`, clé du coffre, UFW limité à `admin_cidr`.
- Rôle `cloudflared` natif : conservé, désactivé, réservé à un tunnel distinct
  (voir 2.4).
- Politique Docker : `daemon.json`, rotation des journaux, `live-restore`,
  pas d’écoute TCP, pool `172.20.0.0/14`, filtrage `DOCKER-USER` identique.
- Fail2ban SSH (remédiation active pendant que CrowdSec reste en détection).

### 2.2 À supprimer

| Élément | Impact |
| --- | --- |
| `roles/coolify/` et variables `coolify_*` | plus d’installation Coolify ; aucune donnée touchée par Ansible |
| Règles UFW Coolify (8000, 6001, 6002, 80, 443) | les ports Traefik de DeployOps sont liés à `127.0.0.1` ; aucun accès LAN requis |
| Contrôles Coolify de `verify` | remplacés par ceux de DeployOps |
| Références documentaires à Coolify | remplacées par DeployOps |

Aucune suppression sur le serveur n’est automatisée : la réinstallation
efface Coolify. **Les données gérées par Coolify (bases des API NestJS,
variables d’environnement) doivent être sauvegardées avant** :
voir [backup-restore.md](backup-restore.md).

### 2.3 À ajouter ou modifier

| Changement | Impact | Retour arrière |
| --- | --- | --- |
| Rôle `deployops` (Compose, version épinglée, mode tunnel, secrets Vault) | DeployOps installé et mis à jour par Ansible, sauvegarde avant chaque changement de version | `deployops_enabled: false` puis `docker compose down` (données conservées) |
| Sauvegarde DeployOps planifiée (timer systemd) | archive quotidienne dans `/var/backups/deployops` | `deployops_backup_timer_enabled: false` |
| Rôle `crowdsec` en **détection seule** (simulation globale, aucun bouncer) | alertes visibles, aucune décision appliquée | `crowdsec_enabled: false` ; `systemctl disable --now crowdsec` |
| Bouncer nftables optionnel (désactivé) | blocage hôte seulement après validation | `crowdsec_firewall_bouncer_enabled: false`, retrait du paquet |
| Unité `docker-user-filter.service` | filtrage `DOCKER-USER` rétabli après chaque démarrage de Docker | arrêt de l’unité (retire le saut vers la chaîne dédiée) |
| Garde anti-coupure UFW | refus d’activer UFW si le poste Ansible n’est pas dans `admin_cidr` | — |
| `python3-debian` pour `cloudflared` | rôle utilisable sur Debian 13 minimale | — |
| `pre-reinstall-inventory.yml` (lecture seule) | relevé des données à sauvegarder | — |
| `git` installé par le rôle `deployops` | récupération du code sur une Debian minimale | — |
| `first-run.sh` demande le mot de passe du Vault s’il est chiffré | le Vault est désormais obligatoire (DeployOps) | — |
| Préflight : ports locaux distincts | DeployOps `8080`, MonoOps `9090`, CrowdSec `8095` | — |
| `static-checks.sh` : secrets DeployOps | refuse un jeton, mot de passe ou clé DeployOps en clair | — |
| Documentation (section 11 de la demande) | voir [README](../README.md#-documentation) | — |

### 2.4 Décision : connecteur Cloudflare Tunnel

DeployOps est publié par le service `cloudflared` **de son propre Compose**
(profil `tunnel`), et non par l’unité native `cloudflared-homelab.service`.

- Traefik ne fait confiance aux en-têtes `X-Forwarded-*` que depuis l’adresse
  fixe `172.31.250.20` du réseau `edge`. Un `cloudflared` natif atteindrait
  Traefik depuis la passerelle Docker (`172.31.250.1`) : l’API DeployOps
  verrait la même adresse pour tous les visiteurs (limitation de connexion par
  IP et journal d’audit faussés), sauf à élargir la confiance à tout processus
  de l’hôte.
- C’est le chemin prévu et testé par DeployOps (ADR-016).
- Le connecteur reste sur Debian, démarre avec Docker (service systemd
  `docker`, politique `unless-stopped`), et son jeton est dans le Vault puis
  dans `/opt/deployops/.env` (`0600`).

Le rôle natif reste disponible pour un **autre** tunnel (par exemple MonoOps
derrière Cloudflare Access) ; un contrôle refuse le même jeton pour les deux.

### 2.5 Ce qui n’est pas fait par Ansible

- Configuration d’OPNsense, Suricata, Unbound et du switch : documentation
  manuelle ([suricata-opnsense.md](suricata-opnsense.md),
  [unbound-opnsense.md](unbound-opnsense.md)).
- Configuration réseau de Debian (IP, passerelle, DNS) : faite à
  l’installation ([installation-debian13.md](installation-debian13.md)) ;
  Ansible ne la modifie pas pour ne pas couper SSH.
- Création du compte administrateur DeployOps et des applications : manuelle.
- Sauvegarde des bases des applications : procédure documentée, non
  automatisée (dépend des Compose de chaque application).
