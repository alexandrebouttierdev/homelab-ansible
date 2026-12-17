# Architecture technique et choix de conception

Serveur cible : **Dell OptiPlex 3060** (Intel Core i5-8500, 16 Go de RAM,
SSD NVMe 256 Go, HDD 1 To prévu pour les données et sauvegardes), avec
**Debian 13 (Trixie) minimale installée directement sur le matériel**.
Ces caractéristiques sont celles du dépôt : le préflight affiche le matériel
réel, qui fait foi.

Le contrôleur Ansible est le poste d’administration. Les décisions de la
migration Debian 13 / DeployOps / CrowdSec sont justifiées dans
[`audit-migration-debian13.md`](audit-migration-debian13.md) ; la sécurité en
profondeur est détaillée dans [`security-architecture.md`](security-architecture.md).

---

## 1. Réseau physique

```text
Internet
   │
Livebox Sosh (DMZ vers l’interface WAN d’OPNsense)
   │
OPNsense — Sophos SG 135 Rev.3
   │   pare-feu, NAT, DHCP, Unbound (DNS), Suricata (IDS)
   │
TP-Link TL-SG108E (switch)
   │
LAN ── Dell OptiPlex 3060 (Debian 13)
   └── poste d’administration
```

- Le LAN derrière OPNsense **doit utiliser un sous-réseau différent** de celui
  de la Livebox (`192.168.1.0/24`), sinon le routage échoue. Quand le plan
  d’adressage change, mettre à jour `ansible_host` (`inventory/hosts.yml`),
  `admin_cidr` et `fail2ban_ignoreip` (`inventory/group_vars/all/main.yml`)
  **avant** le provisionnement : le rôle `firewall` refuse d’activer UFW si la
  session SSH d’Ansible ne provient pas de `admin_cidr`.
- Le Dell a une adresse fixe (bail DHCP statique dans OPNsense ou adresse
  statique, voir [`installation-debian13.md`](installation-debian13.md)).
- En mode `cloudflare-tunnel`, OPNsense n’ouvre **aucun port entrant** vers le Dell :
  la publication passe par le tunnel sortant. En mode `lan`, Traefik publie
  uniquement HTTP/80 sur l’IPv4 LAN du Dell ; UFW et `DOCKER-USER` limitent
  l'accès au réseau `admin_cidr`. Aucun NAT ni redirection depuis Internet.
- Unbound et Suricata tournent sur OPNsense uniquement :
  [`unbound-opnsense.md`](unbound-opnsense.md),
  [`suricata-opnsense.md`](suricata-opnsense.md). Ni AdGuard Home, ni Suricata,
  ni CrowdSec sur OPNsense dans cette architecture.

Architecture future envisagée (documentation seule) : VLAN 10 serveurs
`10.0.10.0/24`, VLAN 20 personnel `10.0.20.0/24`, VLAN 1 management
`10.0.1.0/24`. Le pool Docker `172.20.0.0/14` ne chevauche aucun de ces réseaux.

## 2. Chemin d’une requête publique

```text
Visiteur ─HTTPS─▶ Cloudflare (DNS, WAF, certificat)
                     │ tunnel sortant (QUIC/HTTP2) initié par le Dell
                     ▼
         cloudflared (conteneur DeployOps, 172.31.250.20)
                     │ HTTP
                     ▼
         Traefik (deployops-traefik, 172.31.250.10)
                     │
          console DeployOps (API) ou application déployée
```

- HTTPS est terminé chez Cloudflare ; le tunnel transporte du HTTP vers
  Traefik. Traefik ne fait confiance aux en-têtes `X-Forwarded-*` que de
  l’adresse fixe de `cloudflared`.
- En mode `cloudflare-tunnel`, les ports 80/443 de Traefik sont liés à
  `127.0.0.1` : ni le LAN ni Internet ne joignent Traefik directement.
- En mode `lan`, `compose.lan.yaml` remplace la publication des ports : seul
  HTTP/80 écoute sur l'IPv4 LAN configurée. Aucun port 443 ni tunnel n'est
  activé ; ce mode est réservé au réseau local de confiance.
- Suricata, sur OPNsense, ne voit que du trafic chiffré sortant vers
  Cloudflare : il ne peut pas inspecter les requêtes HTTP du tunnel. La
  détection applicative est faite sur le Dell par CrowdSec, à partir du
  journal d’accès de Traefik.

## 3. Séparation des couches

| Composant | Exécution | Rôle Ansible | Données persistantes |
| :--- | :--- | :--- | :--- |
| Debian 13 | Matériel | `base`, `sysctl`, `swap` | — |
| SSH, sudo | `systemd` | `admin_user`, `ssh` | `/etc/ssh/sshd_config.d/` |
| UFW, Fail2ban, AppArmor | `systemd` / noyau | `firewall`, `fail2ban`, `apparmor` | `/etc/ufw/` |
| Docker Engine + Compose | `systemd` (dépôt officiel Docker) | `docker` | `/var/lib/docker` |
| Filtre `DOCKER-USER` | unité `docker-user-filter.service` | `docker` | — (règles régénérées) |
| DeployOps | Docker Compose (`/opt/deployops`) | `deployops` | `/var/lib/deployops`, volumes `deployops_*`, `/var/backups/deployops` |
| CrowdSec (moteur) | `systemd` (dépôt officiel CrowdSec) | `crowdsec` | `/etc/crowdsec`, `/var/lib/crowdsec` |
| MonoOps | binaires Go natifs `systemd`, compte non root | `monoops` | `/var/lib/monoops`, `/etc/monoops`, `/etc/credstore.encrypted` |
| cloudflared natif | `systemd`, désactivé par défaut | `cloudflared` | `/etc/cloudflared` |

Frontières de responsabilité :

- **Ansible** gère l’hôte, la sécurité, Docker, l’installation et la mise à
  jour de DeployOps (dernière release GitHub), MonoOps et CrowdSec.
- **DeployOps** gère les applications : dépôts, builds (BuildKit rootless),
  déploiements, domaines, variables, et ses propres sauvegardes
  (`backup.sh`, planifié par Ansible). Ansible ne crée ni ne modifie les
  applications, leurs conteneurs ou leurs bases.
- **OPNsense** gère le routage, le pare-feu périmétrique, le DNS et l’IDS ;
  sa configuration est manuelle et documentée.
- **Cloudflare** gère DNS, WAF, certificats et le tunnel (jetons en Vault).

DeployOps remplace Coolify : les deux ne doivent jamais coexister (ils se
disputeraient les ports 80/443 et le socket Docker). Le retrait des données
Coolify de l’ancien système est décrit dans [`backup-restore.md`](backup-restore.md).

## 4. Ports locaux

| Port | Écoute | Service | Accès |
| --- | --- | --- | --- |
| 22 | `0.0.0.0` | SSH | UFW : `admin_cidr` |
| 9090 | `0.0.0.0` | MonoOps | UFW : `admin_cidr` |
| 80, 443 | `127.0.0.1` (tunnel) ou IPv4 LAN:80 (LAN) | Traefik (DeployOps) | tunnel/hôte, ou `admin_cidr` en LAN |
| 8080 | `127.0.0.1` | API DeployOps (diagnostic) | hôte, tunnel SSH |
| 8095 | `127.0.0.1` | API locale CrowdSec (déplacée depuis 8080) | hôte |
| 6060 | `127.0.0.1` | métriques CrowdSec | hôte |

Le préflight refuse un chevauchement entre `deployops_api_port`,
`monoops_port` et `crowdsec_lapi_port`.

## 5. Mémoire et stockage

- Swap fichier `/swapfile` **2 Gio**, `vm.swappiness=10`,
  `vm.vfs_cache_pressure=50` ; `vm.overcommit_memory` laissé à `0`.
- Journald plafonné (`SystemMaxUse=500M`) pour protéger le SSD.
- BuildKit limité à `deployops_buildkit_memory` (4 Gio) et
  `deployops_buildkit_cpus` (2).
- Docker reste sur le SSD système. Le HDD 1 To n’est ni partitionné ni
  formaté par Ansible.

## 6. Hygiène Docker

Voir [`docker.md`](docker.md) : dépôt officiel, plugin Compose, pilote de
journaux `json-file` avec rotation (`10m` × 3), `live-restore`, pool
`172.20.0.0/14` en `/24`, pas d’écoute TCP du démon, filtre `DOCKER-USER`
persistant.

## 7. Premier provisionnement

Une Debian 13 minimale doit d’abord avoir le réseau, SSH, un compte `alex`
joignable par clé et un mot de passe root : ces étapes manuelles sont
décrites dans [`installation-debian13.md`](installation-debian13.md).
`scripts/first-run.sh` lance ensuite `playbooks/bootstrap.yml` (installe
`python3` et `sudo` via `su`), réinitialise la connexion SSH, puis
`playbooks/site.yml` (préflight, rôles, vérifications).

## 8. Supervision : MonoOps

Décision conservée : la supervision de l’hôte est confiée à
[MonoOps](https://github.com/alexandrebouttierdev/monoops), service Go natif
(pas un conteneur), détaillé dans [`monoops.md`](monoops.md). Il écoute sur
`9090` (le `8080` est pris par l’API DeployOps), accède à Docker en lecture
seule par `monoops-docker-proxy` et regroupe métriques, journaux, alertes,
sauvegardes restic et scans Grype.
