# Architecture technique et choix de conception

## 1. Matériel et architecture réseau

Le pare-feu est un **Sophos SG135 Rev.3 dédié à OPNsense**. Le switch est un
**TP-Link TL-SG108E**. Le serveur **Fujitsu PRIMERGY TX2540 M1** héberge
Proxmox VE ; la production Ansible s'exécute dans une VM Debian 13.

La topologie, les ports, les VLAN, les adresses, les règles de filtrage et les
tests de mise en service sont définis dans le
[Guide réseau OPNsense & TL-SG108E v4](network-architecture.md). Ce guide est
la référence réseau du dépôt.

Résumé des réseaux :

| VLAN | Usage | Réseau | Passerelle |
| --- | --- | --- | --- |
| 10 | ADMIN | 10.0.10.0/24 | 10.0.10.1 |
| 20 | PERSONNEL | 10.0.20.0/24 | 10.0.20.1 |
| 30 | SERVEURS | 10.0.30.0/24 | 10.0.30.1 |
| 40 | INVITÉS | 10.0.40.0/24 | 10.0.40.1 |

Adresses principales : switch `10.0.10.2`, Proxmox `10.0.10.10`, PC
d'administration réservé `10.0.20.10`, VM Debian de production
`10.0.30.10`.

Le port 2 du TL-SG108E vers Proxmox transporte les VLAN 10 et 30. Le bridge
Proxmox est VLAN-aware ; la gestion de l'hyperviseur est sur le VLAN 10 et la
carte réseau de la VM Debian est taguée VLAN 30.

## 2. Chemin d'une requête publique

```text
Visiteur ─HTTPS─▶ Cloudflare (DNS, WAF, certificat)
                     │ tunnel sortant
                     ▼
         cloudflared (conteneur DeployOps)
                     │ HTTP
                     ▼
         Traefik (DeployOps)
                     │
          console DeployOps ou application déployée
```

- En mode `cloudflare-tunnel`, Traefik reste lié à `127.0.0.1` et le tunnel
  Cloudflare est initié depuis le homelab : aucun port entrant n'est requis
  sur la Livebox ou OPNsense.
- Traefik ne fait confiance aux en-têtes `X-Forwarded-*` que de l'adresse
  fixe de cloudflared.
- Suricata sur OPNsense voit le transport chiffré vers Cloudflare, pas le
  contenu HTTP du tunnel. CrowdSec côté Debian analyse notamment les journaux
  Traefik.

## 3. Séparation des responsabilités

| Composant | Rôle |
| --- | --- |
| Ansible | Debian, SSH, UFW, Fail2ban, AppArmor, Docker, DeployOps, MonoOps, CrowdSec |
| OPNsense | Routage, filtrage inter-VLAN, DHCP, Unbound DNS, Suricata |
| Proxmox | Hyperviseur du Fujitsu, bridges VLAN et machines virtuelles |
| DeployOps | Déploiements applicatifs, conteneurs, bases, domaines et sauvegardes applicatives |
| MonoOps | Supervision et administration de l'hôte Debian |
| Cloudflare | DNS public, WAF et publication via tunnel |

Ansible ne gère pas les applications déployées dans DeployOps et ne modifie
pas leurs bases de données ni leurs données persistantes. Ne pas supprimer
les volumes applicatifs ou les bases pour résoudre un problème de provisionnement.

DeployOps remplace Coolify ; les deux ne doivent pas coexister, car ils
entreraient en concurrence sur les ports et l'accès au socket Docker.

## 4. Ports locaux

| Port | Écoute | Service | Accès |
| --- | --- | --- | --- |
| 22/TCP | Hôte Debian | SSH | Depuis le poste d'administration autorisé |
| 9090/TCP | Hôte Debian | MonoOps | Réseau d'administration autorisé |
| 80/443 | Loopback en mode tunnel | Traefik | Tunnel / hôte |
| 8080/TCP | Loopback | API DeployOps | Hôte / tunnel SSH |
| 8095/TCP | Loopback | API locale CrowdSec | Hôte |
| 6060/TCP | Loopback | Métriques CrowdSec | Hôte |

Les ports et publications effectifs doivent être contrôlés sur l'hôte après
déploiement ; cette table décrit les valeurs par défaut du dépôt.

## 5. Ressources et stockage

- La VM Debian est dimensionnée selon les ressources attribuées dans Proxmox.
- Le stockage de Proxmox et les disques du Fujitsu sont gérés hors de ce dépôt.
- Ansible ne partitionne, ne formate et ne déplace aucun disque.
- Docker utilise le pool `172.20.0.0/14`, distinct des réseaux VLAN du homelab.
- BuildKit est limité par `deployops_buildkit_memory` et
  `deployops_buildkit_cpus`.

## 6. Hygiène Docker

Voir [Docker](docker.md) : dépôt officiel, plugin Compose, pilote de journaux
avec rotation, `live-restore`, pool d'adresses dédié, pas d'écoute TCP du
démon et filtre `DOCKER-USER` persistant.

Le groupe `docker` est pratiquement équivalent à root. Ne pas ajouter le
compte administrateur au groupe Docker sans nécessité. Le Worker DeployOps
qui accède au socket Docker constitue une frontière de confiance importante.

## 7. Provisionnement

Installer d'abord Debian 13 dans la VM Proxmox, configurer son interface
réseau dans le VLAN 30 et vérifier l'accès SSH par clé. L'inventaire Ansible
cible par défaut `10.0.30.10`. Le poste d'administration est réservé à
`10.0.20.10` ; `admin_cidr` est limité à `10.0.20.10/32`.

Voir [Installation Debian 13](installation-debian13.md) pour le bootstrap
et [Guide réseau v4](network-architecture.md) pour les prérequis réseau.

## 8. Supervision

La supervision de l'hôte est confiée à
[MonoOps](https://github.com/alexandrebouttierdev/monoops), service Go natif
(systemd, pas un conteneur), qui écoute sur le port 9090. CrowdSec analyse
les journaux système et Traefik en mode détection seule par défaut. Son
passage en blocage nécessite une validation préalable de l'allowlist et du
bouncer. Suricata reste sur OPNsense et démarre en IDS.
