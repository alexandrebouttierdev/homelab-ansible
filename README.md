<div align="center">
  <img src="docs/images/homelab-banner.svg" alt="Bannière homelab-ansible avec les logos Debian, Ansible, Docker, NestJS et MonoOps, et un résumé des composants système, sécurité, conteneurs, supervision, réseau et applications." width="100%">
  <br>
  <a href="https://github.com/alexandrebouttierdev/homelab-ansible/actions/workflows/ansible-checks.yml">
    <img src="https://github.com/alexandrebouttierdev/homelab-ansible/actions/workflows/ansible-checks.yml/badge.svg?branch=dev" alt="Ansible checks">
  </a>
  <img src="https://img.shields.io/badge/Ansible-Core%202.17%2B-111827?logo=ansible&logoColor=white" alt="Ansible Core 2.17+">
  <img src="https://img.shields.io/badge/Debian-13-A81D33?logo=debian&logoColor=white" alt="Debian 13">
  <img src="https://img.shields.io/badge/Deployment-manual-334155" alt="Manual deployment">
  <br><br>
  <strong>Provisionner un serveur domestique sans transformer son administration en usine à gaz.</strong>
  <br>
  Debian · sécurité · Docker Engine · DeployOps · CrowdSec · supervision · Cloudflare Tunnel
  <br><br>
  <a href="#-démarrage-rapide">Démarrage rapide</a> ·
  <a href="#-architecture">Architecture</a> ·
  <a href="#-sécurité">Sécurité</a> ·
  <a href="#-documentation">Documentation</a>
</div>

---

## À propos

`homelab-ansible` automatise la configuration système d’un homelab sous
**Debian 13 (Trixie)**. Le projet vise une infrastructure simple à comprendre,
reproductible et adaptée aux ressources limitées d’un serveur personnel.

Ansible prépare l’hôte, installe et met à jour
[DeployOps](https://github.com/alexandrebouttierdev/deployops) ;
**DeployOps garde la responsabilité des déploiements applicatifs**, de leurs
bases et de leurs domaines. Ansible ne touche pas aux données applicatives.

> **Déploiement manuel uniquement.** GitHub Actions contrôle le dépôt, mais ne
> se connecte jamais au serveur et ne déclenche aucun changement en production.

## ✨ Ce que le projet configure

| Domaine | Composants |
| --- | --- |
| Socle système | Debian, paquets de base, fuseau horaire français (Europe/Paris), Chrony, journald, mises à jour de sécurité |
| Accès et sécurité | compte administrateur, SSH, AppArmor, UFW, Fail2ban, paramètres noyau, [CrowdSec](docs/crowdsec.md) (détection seule) |
| Conteneurs | Docker Engine, Compose, Buildx, rotation des logs, filtre `DOCKER-USER` persistant |
| Déploiement | [DeployOps](docs/deployops.md) (Docker Compose, Traefik, PostgreSQL, Cloudflare Tunnel) et sa sauvegarde quotidienne |
| Supervision | [MonoOps](https://github.com/alexandrebouttierdev/monoops) : métriques, journaux, alertes, sauvegardes restic, scans Grype |
| Optionnels | Cloudflare Tunnel, activé explicitement |

## 🏗️ Architecture

L'architecture réseau de référence est désormais documentée dans
[**Guide réseau OPNsense & TL-SG108E (v4)**](docs/network-architecture.md) :
Sophos SG135 Rev.3 sous OPNsense, VLAN 10/20/30/40, TL-SG108E et Fujitsu
TX2540 M1 sous Proxmox avec une VM Debian de production en VLAN 30.

### Frontières de responsabilité

- **Ansible** : Debian, SSH, firewall, Docker Engine, installation et mise à
  jour de DeployOps (dernière release GitHub), CrowdSec, MonoOps et services natifs.
- **DeployOps** : déploiements applicatifs, conteneurs, bases PostgreSQL et API
  des applications, domaines (HTTPS par Cloudflare).
- **Manuel (documenté)** : OPNsense ([Suricata](docs/suricata-opnsense.md),
  [Unbound](docs/unbound-opnsense.md)), switch, VLAN, Cloudflare,
  partitionnement du HDD, installation de Debian
  ([guide](docs/installation-debian13.md)).

> **Réseau Docker :** les ports publiés par Docker peuvent contourner les règles
> UFW habituelles. Le rôle Docker filtre ces ports dans une chaîne dédiée
> appelée depuis `DOCKER-USER`, rejouée à chaque démarrage de Docker, et les
> limite au réseau d’administration et aux réseaux Docker internes. Traefik et
> l’API DeployOps sont de plus liés à `127.0.0.1`. Ne pas publier PostgreSQL
> ou Redis.

## 🚀 Démarrage rapide

### 1. Prérequis

**Sur le serveur Debian** (étapes manuelles : [installation-debian13.md](docs/installation-debian13.md))

- Debian 13 minimale installée, avec les comptes `root` et `alex` ;
- SSH actif et clé publique du poste de contrôle autorisée pour `alex` ;
- accès réseau stable et adresse IP connue ;
- mot de passe root défini pour le bootstrap initial.

**Sur le poste de contrôle**

- Python 3 et Ansible Core ;
- accès SSH par clé à `alex` ;
- collections Ansible requises par [`requirements.yml`](requirements.yml).

### 2. Préparer Ansible (Ubuntu)

```bash
# Installer Python et ses dépendances
sudo apt update
sudo apt install -y python3-full python3-venv python3-pip

# Créer l'environnement virtuel
mkdir -p ~/.venvs
python3 -m venv ~/.venvs/homelab-ansible

# Activer l'environnement virtuel
source ~/.venvs/homelab-ansible/bin/activate

# Installer Ansible et les outils de validation
python -m pip install --upgrade pip
python -m pip install ansible-core ansible-lint yamllint

# Accéder au projet
cd /chemin/vers/homelab-ansible

# Installer les collections Ansible
ansible-galaxy collection install -r requirements.yml

# Vérifier l'installation
ansible --version
ansible-lint --version
yamllint --version
```

### 3. Préparer l’inventaire et la clé

Vérifier l’adresse, l’utilisateur et le chemin de clé dans
[`inventory/hosts.yml`](inventory/hosts.yml). Les valeurs du dépôt sont des
exemples propres à l’environnement ; adaptez-les à la machine ciblée.

La clé publique locale est lue depuis
`~/.ssh/homelab_ed25519.pub`. Pour créer la paire et installer la clé :

```bash
ssh-keygen -t ed25519 -a 64 -f ~/.ssh/homelab_ed25519
ssh-copy-id -i ~/.ssh/homelab_ed25519.pub alex@10.0.30.10
ssh -i ~/.ssh/homelab_ed25519 -o PasswordAuthentication=no alex@10.0.30.10
```

Adapter aussi `inventory/group_vars/all/main.yml` (notamment `admin_cidr` à l'IP réservée du PC, par défaut `10.0.20.10/32`, et
`deployops_public_url`) et créer le Vault
([Secrets et configuration](#-secrets-et-configuration)) : le préflight
refuse de continuer tant qu’une valeur d’exemple reste.

### 4. Premier provisionnement : une commande

```bash
./scripts/first-run.sh
```

Le script demande le mot de passe du Vault une seule fois, puis enchaîne :

1. `playbooks/bootstrap.yml` (`BECOME password` : mot de passe **root**) :
   installe `python3` et `sudo`, ajoute `alex` au groupe `sudo` et
   réinitialise la connexion SSH ;
2. `playbooks/site.yml` (`BECOME password` : mot de passe sudo d’**alex**) :
   préflight, qui s’arrête avant toute modification si l’inventaire ou le
   Vault est incomplet, puis tous les rôles et le rôle `verify`.

Les mots de passe ne sont ni stockés ni écrits sur disque. Après un arrêt,
corriger puis relancer le script. Le premier build de DeployOps prend
plusieurs minutes. Les options passées au script sont transmises aux deux
playbooks (par exemple `-i` vers un inventaire de test).

> Ansible ne peut pas installer Debian, activer SSH ou créer le premier accès
> réseau : la cible doit déjà être joignable par SSH.

### 5. Exécutions suivantes

```bash
ansible homelab -m ping

# Prévisualiser une modification
ansible-playbook playbooks/site.yml --check --diff --ask-become-pass --ask-vault-pass

# Appliquer la configuration
ansible-playbook playbooks/site.yml --ask-become-pass --ask-vault-pass

# Vérifier les services
ansible-playbook playbooks/verify.yml --ask-become-pass --ask-vault-pass
```

Playbooks ciblés : `security.yml`, `docker.yml`, `deployops.yml`,
`crowdsec.yml`, `monitoring.yml`, `cloudflare-tunnel.yml`, et
`pre-reinstall-inventory.yml` (relevé en lecture seule avant réinstallation).

Le rôle `deployops` construit l’image de DeployOps depuis la dernière release GitHub,
génère `/opt/deployops/.env` depuis le Vault et démarre la pile Compose
(Traefik lié à `127.0.0.1`, publication par Cloudflare Tunnel). Créer ensuite
l’administrateur : voir [DeployOps](docs/deployops.md).

MonoOps est installé avec le site (port `9090`, le `8080` étant l’API
DeployOps). Dès le déploiement, ouvrez `http://IP_LOCALE_SERVEUR:9090` depuis
le réseau d’administration : le compte initial est `admin` / `admin` et
l’interface impose aussitôt un nouveau mot de passe. Voir
[MonoOps](docs/monoops.md).

CrowdSec est installé en **détection seule** (simulation, aucun bouncer) :
voir [CrowdSec](docs/crowdsec.md) avant tout passage en blocage.

Lors d’une première prévisualisation, les règles UFW, le démarrage des
services installés par le playbook et la configuration du swap peuvent ne pas
être vérifiés si leurs paquets, services ou fichiers n’existent pas encore :
Ansible simule les créations sans produire les exécutables, unités systemd ou
fichiers. Ces étapes seront effectuées pendant l’application réelle du playbook.
Le rôle Docker installe aussi sa clé APT, écrit son dépôt officiel dans
`/etc/apt/sources.list.d/docker.sources`, actualise l’index puis vérifie que
`docker-ce` est disponible avant l’installation.

Conserver une session SSH de secours. Avant d’activer ou de changer le
durcissement SSH, tester l’authentification par clé dans une deuxième session.
Le mode `--check` ne remplace pas un test réel.

## 🔐 Secrets et configuration

Les paramètres non sensibles sont dans
[`inventory/group_vars/all/main.yml`](inventory/group_vars/all/main.yml).
Ne commitez jamais un token, mot de passe ou secret en clair.

```bash
cp inventory/group_vars/all/vault.yml.example \
  inventory/group_vars/all/vault.yml
ansible-vault encrypt inventory/group_vars/all/vault.yml
ansible-vault edit inventory/group_vars/all/vault.yml
```

Le fichier `vault.yml` est exclu de Git. Les variables sensibles sont masquées
par les tâches Ansible concernées. N’ajoutez pas de secrets réels au fichier
d’exemple.

| Variable / option | Valeur initiale | Rôle |
| --- | --- | --- |
| `ssh_hardening_enabled` | `true` | Durcissement SSH, protégé par des assertions |
| `ufw_enabled` | `true` | Pare-feu local |
| `fail2ban_enabled` | `true` | Protection des tentatives SSH |
| `docker_add_admin_user` | `false` | Évite d’accorder à `alex` l’accès root via Docker |
| `deployops_enabled` | `true` | DeployOps, dernière release GitHub |
| `deployops_public_url` | `https://deploy.example.com` | **À définir** : nom publié dans le tunnel |
| `crowdsec_enabled` | `true` | CrowdSec, détection (`crowdsec_simulation: true`) |
| `crowdsec_firewall_bouncer_enabled` | `false` | Blocage nftables, après validation seulement |
| `monoops_enabled` | `true` | MonoOps installé depuis une release épinglée (SHA-256) |
| `monoops_*_enabled` | `true` | Modules sauvegardes, vulnérabilités, nettoyage du journal, alimentation |
| `cloudflared_enabled` | `false` | Tunnel natif distinct de celui de DeployOps, à activer après ajout du token au Vault |

## 🧪 Vérifications automatiques

À chaque push ou pull request vers `dev` ou `main`, GitHub Actions lance les
contrôles statiques du dépôt :

- recherche de secrets évidents ;
- validation YAML et syntaxe des playbooks ;
- validation de l’inventaire ;
- `ansible-lint`.

L’action n’a que les permissions de lecture du dépôt. Elle ne contient pas de
secrets de déploiement et n’accède pas au réseau du homelab.

Pour lancer les mêmes contrôles localement :

```bash
./scripts/static-checks.sh
```

## 📚 Documentation

| Guide | Contenu |
| --- | --- |
| [Guide réseau OPNsense & TL-SG108E v4](docs/network-architecture.md) | Architecture Sophos, VLAN, switch, Proxmox, règles firewall et checklist réseau |
| [Installation Debian 13](docs/installation-debian13.md) | Installation de la VM Debian 13 de production et premier provisionnement Ansible |
| [Architecture](docs/architecture.md) | Réseau, composants, ports et frontières de responsabilité |
| [Architecture de sécurité](docs/security-architecture.md) | Défense en profondeur, de Cloudflare à AppArmor |
| [Sécurité](docs/SECURITY.md) | Règles : SSH, firewall, Docker, secrets, privilèges |
| [Docker](docs/docker.md) | Installation, démon, réseaux, ports, filtre `DOCKER-USER` |
| [DeployOps](docs/deployops.md) | Installation, Cloudflare Tunnel, mise à jour |
| [MonoOps](docs/monoops.md) | Supervision, première connexion, mise à jour, réinstallation |
| [CrowdSec](docs/crowdsec.md) | Acquisitions, détection, passage en blocage, déblocage |
| [Suricata sur OPNsense](docs/suricata-opnsense.md) | IDS réseau (manuel) |
| [Unbound sur OPNsense](docs/unbound-opnsense.md) | DNS du LAN (manuel) |
| [Sauvegarde et restauration](docs/backup-restore.md) | Avant réinstallation, DeployOps, données applicatives, secrets |
| [Tests](docs/security-testing.md) | Banc VirtualBox et tests de détection non agressifs |
| [Audit de migration](docs/audit-migration-debian13.md) | Audit et plan de la migration Debian 13 / DeployOps / CrowdSec |
| [Audit de sécurité](docs/audit-securite-2026-12.md) | Constats classés, vérifications à faire sur le serveur, plan de correction (déc. 2026) |
| [Maintenance](docs/MAINTENANCE.md) | Mises à jour, commandes et idempotence |
| [Exploitation](docs/OPERATIONS.md) | Vérifications système et services |
| [Récupération](docs/RECOVERY.md) | SSH, firewall, Docker et incidents |
| [Gestion des vulnérabilités](docs/VULNERABILITY-MANAGEMENT.md) | Sources et procédure CVE |
| [Instructions pour les assistants IA](AGENTS.md) | Contexte et règles à respecter dans ce dépôt |

## 🤖 Assistants de développement

Les consignes communes sont dans [`AGENTS.md`](AGENTS.md). Les points d’entrée
pour Claude Code et Cursor sont dans [`CLAUDE.md`](CLAUDE.md) et
[`.cursor/rules/homelab-ansible.mdc`](.cursor/rules/homelab-ansible.mdc).

## ⚠️ Limites et précautions

- Ce dépôt installe DeployOps mais **ne gère pas** ses applications ni leurs
  données ; leurs bases sont à sauvegarder séparément
  ([sauvegardes](docs/backup-restore.md#32-données-des-applications-non-automatisé)).
- Il ne formate aucun disque et ne déplace aucune donnée persistante.
- UFW seul ne suffit pas pour conclure qu’un port Docker est filtré.
- Le groupe `docker` est pratiquement équivalent à root ; seul le proxy
  restreint de MonoOps (`monoops-docker-proxy`, routes GET en liste
  blanche) en est membre. Le Worker de DeployOps monte le socket Docker
  (équivalent root, choix de DeployOps).
- Toute exposition d’un service via Cloudflare doit être explicitement définie
  et protégée, par exemple avec Cloudflare Access pour une interface d’administration.
- Vérifier l’inventaire, les variables et l’état réel du serveur avant chaque
  exécution sur une machine de production.
