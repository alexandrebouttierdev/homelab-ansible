# CrowdSec sur Debian 13 (détection seule)

CrowdSec tourne **sur le serveur Debian natif du Fujitsu TX2540 M1** (ni sur OPNsense, ni en conteneur).
Il lit les journaux, détecte les comportements malveillants et produit des
alertes. Tant que le blocage n’est pas validé, ses décisions sont
**simulées** : aucune adresse n’est bloquée.

Rôle : `roles/crowdsec`, playbook dédié `playbooks/crowdsec.yml`, inclus dans
`site.yml` après DeployOps et MonoOps.

## 1. Installation

| Élément | Choix | Raison |
| --- | --- | --- |
| Paquet | dépôt officiel `packagecloud.io/crowdsec/crowdsec` (1.8.x) | Debian 13 ne fournit que 1.4.6, trop ancienne pour le hub actuel |
| Clé APT | `/etc/apt/keyrings/crowdsec.asc`, source deb822 `crowdsec.sources` | même schéma que Docker |
| Acquisitions automatiques | désactivées (`CROWDSEC_SETUP_UNATTENDED_DISABLE=1`) | le postinst créerait des doublons (`setup.sshd.yaml` : chaque échec SSH compté deux fois) ; un fichier `setup.*.yaml` existant est supprimé |
| API locale (LAPI) | `127.0.0.1:8095` (`crowdsec_lapi_port`) | `8080` est l’API DeployOps ; le paquet ne démarre pas CrowdSec si son port est pris |
| API centrale (CAPI) | enregistrée par le paquet (défaut) | reçoit la liste de blocage communautaire et partage les signaux d’alerte ; pour refuser, répondre non à la question debconf `crowdsec/capi` avant l’installation |
| Mise à jour du hub | `crowdsec-hubupdate.timer` du paquet | parseurs et scénarios à jour |

Réseau nécessaire à l’installation : `packagecloud.io` (et son CDN),
`api.crowdsec.net` (enregistrement), `cdn-hub.crowdsec.net` (hub).

## 2. Ce qui est surveillé

| Acquisition (`/etc/crowdsec/acquis.d/`) | Source réelle | Type | Collection |
| --- | --- | --- | --- |
| `homelab-sshd.yaml` | journald, `_SYSTEMD_UNIT=ssh.service` | `syslog` | `crowdsecurity/sshd` (via `linux`) |
| `homelab-kernel.yaml` (si `ufw_enabled`) | journald, `_TRANSPORT=kernel` | `syslog` | `crowdsecurity/iptables` (paquets `[UFW BLOCK]`, scans de ports) |
| `homelab-docker.yaml` (si `deployops_enabled`) | API Docker, conteneur `deployops-traefik` | `traefik` | `crowdsecurity/traefik` (+ `base-http-scenarios`, `http-cve`) |

Faits vérifiés sur Debian 13 :

- **SSH** : pas de `/var/log/auth.log` (pas de rsyslog) ; OpenSSH 10 journalise
  sous `sshd-session`, que le parseur `crowdsecurity/sshd-logs` reconnaît.
- **Docker** : pilote de journaux `json-file` (défini dans `daemon.json`),
  lu par la source `docker` de CrowdSec via le socket. Traefik écrit son
  journal d’accès en JSON sur la sortie standard.
- **UFW** : `ufw logging low` est activé par le rôle `firewall` pour produire
  les lignes `[UFW BLOCK]`.

### Sources non retenues, et pourquoi

| Source | Décision |
| --- | --- |
| API DeployOps (`deployops-api`) | ses échecs de connexion passent par Traefik (statut `401`, déjà analysé) et sont limités par DeployOps (`429`). Un parseur maison du JSON de l’API ajouterait du code à maintenir sans gain net. À réévaluer si une attaque ciblée apparaît. |
| PostgreSQL de DeployOps | réseau `internal` sans accès extérieur, aucun port publié : aucune tentative externe à détecter. |
| Applications déployées | elles sont derrière Traefik : leur trafic HTTP est déjà dans le journal d’accès. Ajouter une application à `homelab-docker.yaml` seulement si elle a des journaux d’authentification propres et un parseur du hub. |
| MonoOps | les échecs de connexion sont stockés dans sa base (verrouillage après 5 essais en 15 min), pas journalisés : rien à lire. Accès limité au LAN par UFW. |
| `cloudflared` | journal de connexion du tunnel, sans adresse de visiteur. |
| sudo / PAM | le seul parseur PAM du hub vise `pam_tally2`, absent de Debian 13. |

## 3. Adresse réelle derrière Cloudflare Tunnel

Dans le journal de Traefik, `ClientHost` vaut l’adresse de `cloudflared`
(`172.31.250.20`). Le rôle `deployops` ajoute `Cf-Connecting-Ip: keep` aux
en-têtes conservés par Traefik, et le parseur
`/etc/crowdsec/parsers/s02-enrich/homelab-cloudflare-real-ip.yaml` remplace
l’adresse source par cet en-tête seulement si :

- la ligne vient de Traefik (`http_access-log`) ;
- la source est **exactement** l’adresse fixe de `cloudflared` ;
- l’en-tête contient une IP valide.

Tout autre client voit son en-tête ignoré.

## 4. Listes blanches

- `crowdsecurity/whitelists` (réseaux privés `10/8`, `172.16/12`,
  `192.168/16`) est retirée : elle rendrait invisible une attaque depuis le LAN.
- `homelab/allowlist` (`postoverflows/s01-whitelist/`) écarte seulement les
  alertes de `127.0.0.0/8`, `::1`, des réseaux Docker (`172.16.0.0/12`) et de
  `crowdsec_allowlist_cidrs`. Y mettre l’adresse du poste d’administration
  (exemple : `["10.0.20.10/32"]`) avant tout passage en blocage.

## 5. Exploitation

```bash
sudo cscli lapi status                     # API locale joignable (port 8095)
sudo cscli simulation status               # « global simulation: enabled »
sudo cscli metrics show acquisition        # lignes lues / analysées par source
sudo cscli metrics show parsers scenarios
sudo cscli alerts list                     # alertes (décisions simulées)
sudo cscli alerts inspect <id>             # « Simulation : true »
sudo cscli decisions list                  # doit rester vide en détection
sudo cscli explain --type syslog --log "<ligne>"   # chemin d’une ligne
sudo journalctl -u crowdsec -n 50
```

Pendant la période d’observation (2 à 4 semaines conseillées), relever chaque
semaine `cscli alerts list` : une alerte sur une adresse légitime
(poste d’administration, sonde de supervision, webhook GitHub) se corrige par
`crowdsec_allowlist_cidrs`, jamais en retirant un scénario entier sans
analyse.

Tests de détection sans risque : [`security-testing.md`](security-testing.md).

## 6. Passer en blocage

Le blocage sur l’hôte se fait par le bouncer pare-feu nftables
(`crowdsec-firewall-bouncer-nftables`), qui crée ses propres tables nftables
sans toucher aux règles UFW ni Docker.

Étude de compatibilité :

- Le bouncer s’accroche par défaut aux chaînes `input` et `forward`. Le rôle
  le limite à **`input`** : le trafic des conteneurs reste filtré par
  `DOCKER-USER`, et les ports de DeployOps sont liés à `127.0.0.1`.
- Derrière le tunnel, les visiteurs n’arrivent **pas** par le réseau : leur
  adresse n’est jamais la source d’un paquet sur la VM Debian. Le bouncer nftables
  ne bloque donc que le LAN et les accès directs (SSH, MonoOps). Bloquer les
  visiteurs du tunnel demande un bouncer applicatif (plugin Traefik) ou une
  règle Cloudflare : hors périmètre, à étudier après la phase de détection.
- Une décision contre l’adresse du poste d’administration couperait SSH. D’où
  l’obligation (vérifiée par le rôle) d’avoir `crowdsec_allowlist_cidrs`
  non vide avant d’installer le bouncer.

Procédure :

1. Vérifier la période d’observation (section 5) et compléter
   `crowdsec_allowlist_cidrs`.
2. Garder une session SSH ouverte et un accès console au Dell.
3. Dans `inventory/group_vars/all/main.yml` :
   `crowdsec_firewall_bouncer_enabled: true` et `crowdsec_simulation: false`
   (tant que la simulation globale reste active, les décisions sont
   simulées et le bouncer ne bloque rien).
4. `ansible-playbook playbooks/crowdsec.yml --ask-become-pass`.
5. Contrôler : `sudo cscli bouncers list`, `sudo nft list tables`
   (table `crowdsec`), `sudo cscli decisions list`.
6. Ouvrir une **nouvelle** session SSH depuis le poste d’administration avant
   de fermer l’ancienne.

On peut aussi exclure un scénario de la simulation sans tout activer :
`sudo cscli simulation disable crowdsecurity/ssh-bf` (non géré par Ansible :
le fichier `simulation.yaml` est réécrit par le rôle à chaque exécution ; le
noter dans l’inventaire si ce choix est durable).

## 7. Retour arrière et déblocage

```bash
sudo cscli decisions delete --ip <IP>           # lever une décision
sudo cscli decisions delete --all               # lever toutes les décisions
sudo systemctl stop crowdsec-firewall-bouncer   # retire ses règles nftables
```

Puis remettre `crowdsec_firewall_bouncer_enabled: false` et
`crowdsec_simulation: true`. Le rôle ne désinstalle pas le bouncer :
`sudo apt purge crowdsec-firewall-bouncer-nftables` si nécessaire.

En cas de blocage du poste d’administration sans session ouverte : console
physique de la VM Debian, puis les commandes ci-dessus. Une décision a une durée
(4 h par défaut) : elle expire seule.
