# Audit de sécurité : dépôt homelab-ansible

Date : 6 décembre 2026. Audit **statique**, en lecture seule : aucun fichier
de configuration n'a été modifié et rien n'a été exécuté sur le serveur.

| Élément audité | Version |
| --- | --- |
| `homelab-ansible` | commit `e59d7ee` (fusion de la PR #2, migration Debian 13) |
| DeployOps (code amont relu) | commit `67422758b71c5da1104d0537362a8e06d6485417` (`deployops_version`) |
| MonoOps (code amont relu) | tag `v3.0.0` (`monoops_version`) |

## 1. Résumé

Le dépôt est **au-dessus de la moyenne d'un homelab** : sudo avec mot de
passe, `alex` hors du groupe `docker`, durcissement SSH protégé par des
garde-fous, filtre `DOCKER-USER` rejoué par systemd, garde anti-coupure UFW,
secrets en Vault avec `no_log`, versions épinglées (commit DeployOps,
SHA-256 de MonoOps et Grype), conteneurs DeployOps en lecture seule et sans
capacités, API et Traefik liés à `127.0.0.1`.

Les risques restants tiennent surtout à **ce qui est exposé et à qui** :

1. **La console DeployOps sera publiée sur Internet** par le tunnel, avec une
   authentification à un seul facteur, alors que le Worker de DeployOps
   pilote le socket Docker (≈ root sur l'hôte). Rien n'impose Cloudflare
   Access devant elle.
2. **Le plan d'adressage de l'inventaire contredit l'architecture
   documentée** : `192.168.1.0/24` est décrit comme le réseau de la Livebox,
   pas celui d'OPNsense. Si le Dell est sur ce réseau, OPNsense et Suricata
   ne le protègent pas et `admin_cidr` couvre tous les appareils de la box.
3. `admin_cidr` (tout un `/24`) sert à la fois de « LAN » et de « poste
   d'administration » : SSH, MonoOps (en HTTP clair, avec des droits de fait
   d'administrateur des données) et les ports Docker publiés sont ouverts à
   tout appareil du réseau.
4. Docker, containerd/runc, CrowdSec et cloudflared ne sont **pas** mis à
   jour par `unattended-upgrades` : les correctifs d'évasion de conteneur
   dépendent d'une action manuelle.

Aucun secret en clair n'a été trouvé dans le dépôt.

Suivi : S5 (point 4) et S6 sont corrigés dans le dépôt depuis le
6 décembre 2026, pas encore déployés sur le serveur (détail dans leurs
sections).

| Sévérité | Nombre | Constats |
| --- | --- | --- |
| Élevée | 2 | S1, S2 (à vérifier) |
| Moyenne | 5 | S3 à S7 |
| Faible | 8 | S8 à S15 |
| Information | 3 | I1 à I3 |

## 2. Périmètre, méthode et limites

- Lus intégralement : `ansible.cfg`, inventaire, `group_vars`, les 11
  playbooks, les 14 rôles (tâches, handlers, templates, vars), les scripts,
  la CI, les documents de `docs/`.
- Code amont relu aux versions épinglées : `deploy/compose/compose.yaml`,
  `deploy/backup.sh` et la revue de sécurité de DeployOps ; proxy Docker,
  cookie de session et documentation de sécurité de MonoOps.
- **Pas d'accès au serveur** (`192.168.1.17`) : versions installées, ports
  réellement ouverts, état d'AppArmor et du noyau ne sont pas vérifiés. La
  section 6 donne les commandes en lecture seule pour les relever.
- **CVE** : analyse partielle (section 5). Sans la liste des paquets
  installés, aucune conclusion n'est possible sur les paquets Debian.
- Hors périmètre : OPNsense, Livebox, compte Cloudflare (configurés à la
  main), applications déployées par DeployOps.

## 3. Points forts vérifiés

| Domaine | Constat | Preuve |
| --- | --- | --- |
| Privilèges | sudo avec mot de passe, aucune règle `NOPASSWD`, ancienne règle supprimée | `playbooks/bootstrap.yml` |
| Docker | `alex` hors du groupe `docker` ; refus d'une écoute TCP du démon | `roles/docker/tasks/main.yml:141-172` |
| Pare-feu | chaîne dédiée `HOMELAB-DOCKER-USER`, `DOCKER-USER` jamais vidée, rejouée à chaque démarrage de Docker, contrôlée par `verify` | `roles/docker/templates/docker-user-filter.j2` |
| Anti-coupure | UFW refusé si la session Ansible ne vient pas de `admin_cidr` | `roles/firewall/tasks/main.yml:46-88` |
| SSH | durcissement refusé sans clé hôte ni `authorized_keys`, `sshd -t` avant redémarrage, drop-in `00-` (prioritaire) | `roles/ssh/tasks/main.yml` |
| Secrets | Vault exclu de Git, `no_log`/`diff: false` sur `.env` (`0600`), jeton cloudflared lu par fichier (pas dans `ps`) | `roles/deployops/tasks/install.yml:239-250`, `roles/cloudflared/` |
| Chaîne d'approvisionnement | commit DeployOps complet, SHA-256 de MonoOps et Grype, collections épinglées | `inventory/group_vars/all/main.yml`, `requirements.yml` |
| DeployOps | API et Traefik sur `127.0.0.1`, PostgreSQL/Redis sur réseau `internal`, conteneurs `read_only`, `cap_drop: ALL`, `no-new-privileges`, UID 10001 ; archives de sauvegarde en `umask 077` | `deploy/compose/compose.yaml`, `deploy/backup.sh:20,89` (amont) |
| MonoOps | Manager non root ; proxy Docker en GET sur liste blanche, qui **retire `Env`, `Labels` et options** des réponses (vérifié dans le code) | `backend/internal/dockerproxy/proxy.go` (amont) |
| CrowdSec | liste blanche « réseaux privés » retirée ; adresse `Cf-Connecting-Ip` prise **seulement** depuis l'IP fixe de cloudflared | `roles/crowdsec/templates/homelab-cloudflare-real-ip.yaml.j2` |
| cloudflared natif | unité systemd fortement durcie (`ProtectSystem=strict`, aucune capacité…) | `roles/cloudflared/templates/cloudflared-homelab.service.j2` |
| CI | `permissions: contents: read`, aucun secret, aucun accès au serveur | `.github/workflows/ansible-checks.yml` |

## 4. Constats

Chaque constat indique : la preuve, le risque, la correction proposée et son
risque de coupure. **Aucune correction n'est appliquée** : chacune attend
votre accord.

### S1 — Console DeployOps sur Internet, un seul facteur, chemin vers root · ÉLEVÉE

- **Preuve** : `roles/deployops/templates/env.j2:10`
  (`DEPLOYOPS_TRAEFIK_CONSOLE_ROUTE=true`) et `docs/deployops.md` §2 (route
  publique `deploy.<domaine>`). La revue de sécurité de DeployOps
  (`docs/security/security-review.md`, risque résiduel 3) : « pas de 2FA en
  V1 ». Le Worker monte `/var/run/docker.sock` (`compose.yaml:177`).
  Aucune mention de Cloudflare Access pour DeployOps dans ce dépôt
  (seulement pour MonoOps, `docs/SECURITY.md:110`).
- **Risque** : un mot de passe volé, réutilisé ou hameçonné, ou une faille
  de l'API, donne depuis Internet le droit de déployer un conteneur
  arbitraire, donc root sur le Dell, puis un pivot vers le LAN. Le rate
  limiting (10 essais/IP, 5/email) freine la force brute, pas le vol de
  mot de passe.
- **Correction** (Cloudflare, manuelle, sans coupure) : application
  **Cloudflare Access** sur `deploy.<domaine>` (politique : votre email,
  code à usage unique ou fournisseur d'identité). Si des webhooks Git sont
  utilisés, une politique *Bypass* limitée à `/api/v1/webhooks/*` (ils sont
  authentifiés par signature). Les noms des applications (`*.<domaine>`)
  restent publics. Documenter la décision dans `docs/deployops.md` §2 et
  `docs/SECURITY.md`.
- **Alternative** : ne pas publier la console (`DEPLOYOPS_TRAEFIK_CONSOLE_ROUTE`)
  et y accéder par tunnel SSH. À vérifier dans DeployOps avant de choisir :
  cette option conditionne aussi la route des webhooks.

### S2 — Plan d'adressage incohérent avec l'architecture documentée · ÉLEVÉE (à vérifier)

- **Preuve** : `inventory/hosts.yml` (`192.168.1.17`, commit `473b2e0`)
  et `inventory/group_vars/all/main.yml` (`admin_cidr: 192.168.1.0/24`).
  Or `docs/architecture.md:32-33` et
  `docs/installation-debian13.md:18-22` décrivent `192.168.1.0/24` comme
  **le réseau de la Livebox** et placent le Dell en `192.168.10.0/24`
  derrière OPNsense.
- **Risque** : deux cas.
  - Le Dell est sur le réseau de la Livebox : OPNsense, Suricata et Unbound
    ne sont pas sur son chemin ; `admin_cidr` inclut le Wi-Fi de la box
    (téléphones, invités, objets connectés).
  - OPNsense utilise en réalité `192.168.1.0/24` : alors c'est la
    documentation qui est fausse (et la Livebox devrait être sur un autre
    réseau).
- **Vérification** : `ip route` sur le Dell (passerelle = OPNsense ou
  Livebox ?), table DHCP d'OPNsense.
- **Correction** : aligner l'inventaire ou la documentation sur la réalité ;
  si le Dell est sur le réseau de la box, le déplacer derrière OPNsense
  (changement d'adresse : session console, `admin_cidr` mis à jour avant,
  procédure de `docs/architecture.md` §1).

### S3 — `admin_cidr` couvre tout le LAN · MOYENNE

- **Preuve** : la même variable ouvre SSH (`firewall/tasks/main.yml:90`),
  MonoOps `9090` (`:101`) et **tous** les ports publiés par Docker
  (`docker-user-filter.j2:22`, `-s {{ admin_cidr }} -j RETURN`).
- **Risque** : n'importe quel appareil du réseau (y compris un appareil
  compromis) peut tenter SSH (clé seule, donc risque limité) et surtout
  atteindre MonoOps (S4).
- **Correction** : séparer deux notions : `admin_cidr` = poste
  d'administration (`192.168.x.20/32` ou futur VLAN de management) pour SSH
  et MonoOps ; le filtre `DOCKER-USER` peut garder le LAN si un service doit
  y être publié (aucun aujourd'hui). **Risque de coupure SSH** : la garde du
  rôle `firewall` refuse UFW si la session vient d'ailleurs ; garder une
  session ouverte et un accès console. Retour arrière : remettre la valeur
  précédente et relancer `--tags firewall`.

### S4 — MonoOps en HTTP clair, administrateur de fait des données · MOYENNE

- **Preuve** : `roles/monoops/templates/manager.yaml.j2:4-7`
  (`http_address: ":9090"`, pas de TLS). Côté MonoOps : cookie `Secure`
  seulement avec TLS (`docs/API_CONTRACTS.md:147`), compte initial
  `admin`/`admin` jusqu'à la première connexion (`docs/monoops.md` §2), et
  un administrateur peut sauvegarder n'importe quel fichier vers un dépôt
  distant, restaurer en place, redémarrer ou éteindre la machine
  (`docs/SECURITY.md` amont, « Un administrateur du Manager est donc de fait
  administrateur des données de la machine »).
- **Risque** : mot de passe, code TOTP et cookie de session lisibles par un
  appareil du LAN capable d'écouter ou d'usurper (ARP) ; prise du compte
  `admin` si quelqu'un se connecte avant vous après un déploiement.
- **Correction recommandée** (simple) : `http_address:
  "127.0.0.1:{{ monoops_port }}"`, suppression de la règle UFW `9090`, accès
  par `ssh -L 9090:127.0.0.1:9090 alex@<dell>`. `verify` interroge déjà
  `127.0.0.1`. Alternative : tunnel cloudflared natif + Cloudflare Access +
  passkeys (plus de pièces). Sans coupure de service, mais change la façon
  d'accéder à MonoOps ; retour arrière : remettre `":{{ monoops_port }}"`.

### S5 — Paquets tiers hors des mises à jour automatiques · MOYENNE

- **Preuve** : `roles/base/tasks/main.yml:41-49` n'écrit que
  `20auto-upgrades` ; la politique par défaut de Debian
  (`50unattended-upgrades`) ne retient que les origines Debian. Les paquets
  de `download.docker.com` (`docker-ce`, `containerd.io`, qui fournit runc),
  `packagecloud.io` (CrowdSec) et `pkg.cloudflare.com` n'y sont pas.
  `docs/MAINTENANCE.md` (« Les dépôts tiers sont mis à jour par APT comme
  Debian ») laisse croire le contraire.
- **Risque** : les évasions de conteneur corrigées dans runc (par exemple
  CVE-2025-31133, CVE-2025-52565, CVE-2025-52881, novembre 2025) restent
  ouvertes tant qu'un `apt full-upgrade` manuel n'est pas fait. DeployOps
  construit et exécute du code tiers (dépendances npm/Go) : c'est le
  scénario visé.
- **Statut : corrigé dans le dépôt le 6 décembre 2026, pas encore déployé.**
  - Rôle `base` : `/etc/apt/apt.conf.d/51homelab-unattended-upgrades`
    ajoute les dépôts par leur hôte (`site=download.docker.com`,
    `site=packagecloud.io`, `site=pkg.cloudflare.com` ; variable
    `unattended_upgrades_third_party_sites`), sans modifier le fichier
    Debian.
  - Rôle `docker` : `/etc/apt/preferences.d/homelab-docker` retient chaque
    paquet Docker sur sa version majeure installée (priorité 990, jamais de
    retour en arrière) : correctifs automatiques, version majeure manuelle.
  - Testé hors serveur avec `unattended-upgrade --dry-run` : sans le
    fichier, aucun paquet Docker n'est retenu ; avec, les cinq le sont ; un
    faux dépôt contenant une version majeure supérieure n'est pas choisi.
  - Effet sur le serveur : redémarrage de `dockerd` ou `containerd` lors
    d'une mise à jour (matin) ; `live-restore` garde les conteneurs,
    `docker-user-filter.service` rejoue le filtre. Procédure et retour
    arrière : `docs/docker.md` §8, `docs/RECOVERY.md`.

### S6 — Les conteneurs peuvent joindre tout le LAN · MOYENNE

- **Preuve** : `docker-user-filter.j2:23` (`-s 172.16.0.0/12 -j RETURN`)
  accepte tout trafic sortant des conteneurs, y compris vers le LAN.
  BuildKit tourne avec `seccomp=unconfined` et `apparmor=unconfined`
  (`compose.yaml:68-71`, rootless) sur le réseau `build`, non interne.
- **Risque** : une application ou un build compromis (dépendance
  malveillante) peut atteindre l'interface d'OPNsense, la Livebox, le poste
  d'administration, puis s'y attaquer.
- **Statut : corrigé dans le dépôt le 6 décembre 2026, pas encore déployé.**
  `HOMELAB-DOCKER-USER` refuse (`REJECT`, journalisé `HOMELAB-DOCKER-LAN`)
  les nouvelles connexions des conteneurs vers `10.0.0.0/8` et
  `192.168.0.0/16`, avant le `RETURN` des réseaux Docker.
  - Exceptions : DNS (port 53) et `docker_lan_egress_allowed_cidrs` (vide
    par défaut ; à remplir pour un Gotify, un NAS ou un Git local).
  - Correction de la première version de ce constat : le DNS **doit** rester
    ouvert. Les conteneurs du réseau par défaut, dont les scanners
    Grype/Trivy de DeployOps (`docker run` sans `--network`,
    `internal/infrastructure/scanner/runner.go` amont), interrogent
    directement le résolveur du LAN.
  - Testé hors serveur (espaces de noms réseau, `iptables-nft`) : Internet et
    DNS passent, HTTP vers le LAN est refusé immédiatement, le poste
    d'administration joint toujours un port publié, le chargement est
    idempotent et `docker_block_lan_egress: false` rétablit l'ancienne
    chaîne.
  - Contrôle : rôle `verify`. Retour arrière : `docker_block_lan_egress:
    false` puis `playbooks/docker.yml`, ou `docker-user-filter remove` en
    urgence (`docs/docker.md` §6, `docs/RECOVERY.md`).

### S7 — Sauvegardes sur le même disque, hors site non automatisé · MOYENNE

- **Preuve** : `deployops_backup_dir: /var/backups/deployops` (même SSD) ;
  `docs/backup-restore.md` §3.2-3.3 : données des applications non
  sauvegardées, copie hors serveur laissée à configurer dans MonoOps.
- **Risque** : panne du SSD, vol, rançongiciel ou erreur root = perte de
  la base DeployOps **et** de ses sauvegardes ; aucune sauvegarde des bases
  applicatives.
- **Correction** : configurer le dépôt restic de MonoOps vers une
  destination hors du Dell (ou au minimum le HDD, puis une copie distante),
  ajouter les `pg_dump` applicatifs, tester une restauration (liste de
  contrôle §5 déjà présente). Noter que la source conseillée
  `/opt/deployops/.env` met la clé de chiffrement dans le même dépôt que les
  archives : acceptable si le mot de passe restic est hors ligne, à
  documenter comme choix.

### S8 — Disque et swap non chiffrés (non documenté) · FAIBLE

- **Preuve** : `docs/installation-debian13.md` §2 (partitionnement assisté,
  pas de LUKS) ; `/swapfile` en clair (`roles/swap`).
- **Risque** : vol du Dell (domicile) = jetons Cloudflare, clé DeployOps et
  bases lisibles. Un jeton de tunnel volé permet de servir du contenu sous
  vos noms de domaine.
- **Correction** : documenter la procédure de réponse (révoquer les jetons
  Cloudflare, changer la clé DeployOps) ; à la prochaine réinstallation,
  envisager LUKS avec déverrouillage TPM (`systemd-cryptenroll`). Pas de
  changement Ansible.

### S9 — Clés APT tierces sans contrôle d'empreinte · FAIBLE

- **Preuve** : `get_url` sans `checksum` (`roles/docker/tasks/main.yml:46`,
  `roles/crowdsec/tasks/install.yml:39`) ; `signed_by` par URL
  (`roles/cloudflared/tasks/main.yml:36`).
- **Risque** : confiance à la première utilisation sur HTTPS ; une clé
  remplacée à la source serait acceptée.
- **Correction** : contrôler l'empreinte publiée par l'éditeur
  (`gpg --show-keys`) ou épingler le SHA-256 du fichier de clé, comme pour
  MonoOps.

### S10 — Paramètres noyau réseau non durcis · FAIBLE

- **Preuve** : `roles/sysctl/templates/99-provision-serveur.conf.j2` ne
  règle que `kptr_restrict` et les protections de liens.
- **Risque** : faible derrière OPNsense ; l'hôte route (Docker active
  `ip_forward`), les redirections ICMP restent acceptées.
- **Correction** : `net.ipv4.conf.{all,default}.accept_redirects = 0`,
  `send_redirects = 0`, `net.ipv6.conf.{all,default}.accept_redirects = 0`,
  `log_martians = 1`, après relevé des valeurs actuelles (section 6).
  Éviter `rp_filter = 1` strict sans test (réseaux Docker).

### S11 — Compléments SSH · FAIBLE

- **Preuve** : `roles/ssh/templates/00-provision-serveur.conf.j2`.
- **Correction** : `AllowAgentForwarding no`, `AllowTcpForwarding local`
  (conserve les tunnels `-L` vers DeployOps et MonoOps), `PermitTunnel no`,
  `LoginGraceTime 30`, `AuthenticationMethods publickey`. Les algorithmes
  par défaut d'OpenSSH 10 conviennent ; contrôler avec `sshd -T`.
  `authorized_key` n'est pas exclusif : vérifier à la main qu'aucune
  ancienne clé ne traîne. **Changement SSH** : garder une session ouverte,
  `sshd -t` (déjà fait par le rôle), tester une seconde session.

### S12 — `su` utilisable par tout compte local · FAIBLE

- **Preuve** : le mot de passe root reste défini après le bootstrap
  (`docs/SECURITY.md`, « Élévation de privilèges »), aucune restriction
  `pam_wheel`.
- **Risque** : `su` contourne la journalisation de sudo ; un mot de passe
  root faible devient une voie d'élévation.
- **Correction** : `auth required pam_wheel.so group=sudo` dans
  `/etc/pam.d/su` (après le bootstrap, qui utilise `su`). Ne pas verrouiller
  root : le mode de secours de Debian demande son mot de passe.

### S13 — Mises à jour du noyau sans politique de redémarrage · FAIBLE

- **Preuve** : `needrestart` en mode liste, pas de redémarrage automatique
  (`roles/base/tasks/main.yml:59-68`).
- **Risque** : un noyau corrigé sur disque mais pas en mémoire.
- **Correction** : contrôle de `/run/reboot-required` (alerte MonoOps ou
  `verify`) et redémarrage planifié à la main.

### S14 — CI : actions et outils non épinglés · FAIBLE

- **Preuve** : `actions/checkout@v4`, `actions/setup-python@v5`,
  `pip install` sans version.
- **Risque** : limité (aucun secret, `contents: read`).
- **Correction** : épingler les actions par SHA et les outils par version.

### S15 — Commentaires et documentation trompeurs · FAIBLE

- `fail2ban_ignoreip` : le commentaire dit « évite de se bannir depuis le
  LAN d'admin » alors que la valeur ne contient que la boucle locale.
- `docs/MAINTENANCE.md` : voir S5.
- `docs/security-architecture.md` §2 : l'exposition « LAN (`admin_cidr`) »
  dépend de S2.

### Informations (risques acceptés ou à surveiller)

- **I1** — Le Worker DeployOps (socket Docker) et BuildKit sans seccomp ni
  AppArmor sont des choix documentés de DeployOps (ADR-008) ; les espaces de
  noms utilisateur non privilégiés restent ouverts pour BuildKit
  (`roles/deployops/tasks/install.yml:38-66`), ce qui élargit la surface du
  noyau.
- **I2** — Le filtre `DOCKER-USER` ne couvre qu'IPv4. Aucun réseau Docker
  n'a IPv6 aujourd'hui ; à revoir si IPv6 est activé
  (`ip6tables -S DOCKER-USER`).
- **I3** — `cloudflared_tunnel_token: ""` est défini dans `main.yml` **et**
  dans le Vault : le Vault l'emporte car `vault.yml` est chargé après
  `main.yml` (ordre alphabétique). Renommer le Vault en un nom classé avant
  `main.yml` viderait silencieusement le jeton.

## 5. CVE : ce qui a pu être vérifié

Sources consultées le 6 décembre 2026 : annonces de sécurité Traefik
(community.traefik.io), NVD, blog Docker Engine v28. **Non consultés faute
de versions installées** : Debian Security Tracker pour les paquets de
l'hôte. Aucune CVE n'est déclarée applicable sans cette vérification.

| Composant | Version | Constat | Statut |
| --- | --- | --- | --- |
| Traefik | `v3.7.18` (épinglé par DeployOps) | les avis 2026 trouvés sur la branche 3.7 sont corrigés au plus tard en 3.7.12 (26 août 2026) | probablement corrigé ; pas de garantie pour des avis postérieurs |
| runc (`containerd.io`) | inconnue | CVE-2025-31133 / 52565 / 52881 (évasions, nov. 2025) corrigées dans runc 1.2.8, 1.3.3, 1.4.0-rc.3 | à vérifier : `runc --version` |
| Docker Engine | inconnue | CVE-2025-54388 (ports `127.0.0.1` exposés après rechargement de firewalld), corrigée en 28.3.3 | non applicable sans firewalld ; vérifier la version |
| Docker Engine ≥ 28 | inconnue | durcissement réseau par défaut (accès direct aux ports non publiés ou liés à `127.0.0.1` bloqué) : important ici car `userland-proxy: false` | à vérifier : `iptables -t raw -S PREROUTING` |
| PostgreSQL 18.7, Redis 8.12.0, BuildKit 0.35.0, cloudflared 2026.11.1 | épinglés par DeployOps | non analysés | à scanner (ci-dessous) |
| MonoOps 3.0.0, Grype 0.121.3 | épinglés | audit amont du 25 nov. 2026 sans avis en attente (déclaratif) | non vérifié indépendamment |
| Paquets Debian | inconnues | — | à relever (section 6), Grype de MonoOps |

Pour compléter : page « Vulnérabilités » de MonoOps (Grype sur les paquets
Debian), puis depuis le Mac Studio :
`grype traefik:v3.7.18`, `grype postgres:18.7-alpine`,
`grype redis:8.12.0-alpine`, `grype moby/buildkit:v0.35.0-rootless`,
`grype cloudflare/cloudflared:2026.11.1`, et l'image `deployops:67422758b71c`
exportée du serveur.

## 6. Commandes de vérification en lecture seule (sur le Dell)

```bash
# Réseau réel (S2, S3)
ip -br address; ip route
sudo ss -ltnup
sudo ufw status verbose
sudo iptables -S DOCKER-USER; sudo iptables -S HOMELAB-DOCKER-USER
sudo iptables -t raw -S PREROUTING
sudo ip6tables -S DOCKER-USER 2>/dev/null
sudo docker ps --format '{{.Names}}\t{{.Ports}}'

# Mises à jour (S5, S13, CVE)
apt list --upgradable 2>/dev/null
dpkg-query -W docker-ce containerd.io crowdsec openssh-server sudo systemd linux-image-amd64
runc --version; uname -r; ls /run/reboot-required 2>/dev/null
apt-cache policy docker-ce crowdsec | grep -E 'release|Installed|Candidate'
grep -A12 'Origins-Pattern' /etc/apt/apt.conf.d/50unattended-upgrades
systemctl list-timers 'apt-daily*'

# SSH effectif (S11)
sudo sshd -T | grep -Ei '^(permitrootlogin|passwordauthentication|kbdinteractiveauthentication|allowusers|allowtcpforwarding|allowagentforwarding|maxauthtries|kexalgorithms|ciphers|macs) '
sudo wc -l /home/alex/.ssh/authorized_keys

# Noyau, AppArmor, comptes (S10, S12, I1)
sysctl net.ipv4.ip_forward net.ipv4.conf.all.accept_redirects net.ipv4.conf.all.send_redirects \
  net.ipv4.conf.all.rp_filter net.ipv4.conf.all.route_localnet kernel.dmesg_restrict \
  kernel.yama.ptrace_scope kernel.unprivileged_bpf_disabled kernel.unprivileged_userns_clone \
  fs.protected_fifos fs.protected_regular
sudo aa-status | head -15
getent group sudo docker
grep -v '^#' /etc/pam.d/su | grep -i wheel

# Disque, TPM (S8)
lsblk -o NAME,FSTYPE,MOUNTPOINTS; ls /dev/tpm* 2>/dev/null
```

Côté Cloudflare (S1) : Zero Trust → Access → Applications : une application
couvre-t-elle `deploy.<domaine>` ?

## 7. Plan de correction proposé

Par ordre, chaque étape validée avant la suivante, testée d'abord sur le
banc VirtualBox (`docs/security-testing.md`).

| # | Action | Constat | Où | Coupure possible |
| --- | --- | --- | --- | --- |
| 1 | Relever l'état réel (section 6) | S2, CVE | serveur, lecture seule | aucune |
| 2 | Cloudflare Access sur la console DeployOps | S1 | Cloudflare + docs | aucune |
| 3 | Corriger l'adressage (inventaire ou réseau) | S2 | `hosts.yml`, `main.yml`, docs | SSH si l'adresse change : console physique |
| 4 | MonoOps en `127.0.0.1` + tunnel SSH ; `admin_cidr` restreint au poste | S4, S3 | rôles `monoops`, `firewall`, docs | SSH (garde UFW, session de secours) |
| 5 | Mises à jour automatiques des dépôts tiers — **fait dans le dépôt** | S5 | rôles `base`, `docker`, `verify`, docs | redémarrage matinal de `dockerd` |
| 6 | Sauvegarde hors site + dumps applicatifs + test de restauration | S7 | MonoOps, docs | aucune |
| 7 | Isolation conteneurs → LAN — **fait dans le dépôt** | S6 | `docker-user-filter.j2`, rôle `verify`, docs | applications qui joignent le LAN (exceptions : `docker_lan_egress_allowed_cidrs`) |
| 8 | Durcissements faibles (sysctl, SSH, `pam_wheel`, clés APT, CI, commentaires) | S9-S15 | rôles concernés | SSH pour S11 : session de secours |

Après chaque modification : `./scripts/static-checks.sh`, `--check --diff`,
application, seconde exécution (idempotence), `playbooks/verify.yml`, et
les contrôles ciblés de la section 6.
