# Architecture technique et choix de conception

## Matériel et virtualisation

Le serveur de production est un Fujitsu PRIMERGY TX2540 M1. Il héberge
Proxmox VE ; Debian 13 (Trixie) est installée dans une VM dédiée aux services.
Le Dell OptiPlex 3060 est conservé comme poste personnel et n'est pas la
cible de cet inventaire Ansible.

Le Sophos SG135 Rev.3 exécute OPNsense sur un matériel indépendant. Le plan
réseau complet est documenté dans le [guide réseau v4](network-guide.md).

## 1. Réseau physique et VLAN

| Équipement | Adresse | VLAN |
| --- | --- | ---: |
| OPNsense ADMIN | 10.0.10.1/24 | 10 |
| Switch TL-SG108E | 10.0.10.2/24 | 10 |
| Proxmox | 10.0.10.10/24 | 10 |
| PC personnel | 10.0.20.10/24 (réservation DHCP) | 20 |
| OPNsense PERSONNEL | 10.0.20.1/24 | 20 |
| OPNsense SERVEURS | 10.0.30.1/24 | 30 |
| Debian production (VM) | 10.0.30.10/24 | 30 |
| VM laboratoire (exemple) | 10.0.30.20/24 | 30 |
| OPNsense INVITÉS | 10.0.40.1/24 | 40 |

- VLAN 10 ADMIN : administration réseau et hyperviseur.
- VLAN 20 PERSONNEL : PC, Xbox Series S et Apple TV.
- VLAN 30 SERVEURS : VM Debian et services.
- VLAN 40 INVITÉS : réservé à un usage futur.

### Affectation des ports du TL-SG108E

| Port | Équipement | Configuration |
| ---: | --- | --- |
| 1 | Sophos / LAN OPNsense | Trunk tagué 10, 20, 30, 40 ; PVID 4094 |
| 2 | Fujitsu / Proxmox | Trunk tagué 10, 30 ; PVID 4094 |
| 3 | PC personnel | Access VLAN 20 |
| 4 | Xbox Series S | Access VLAN 20 |
| 5 | Apple TV | Access VLAN 20 |
| 6 à 8 | Réserve | Désactivés ou quarantaine |

Le PVID 4094 ne doit être appliqué que si le VLAN correspondant est créé et
affecté de façon cohérente selon les possibilités du firmware. Vérifier la
révision matérielle du switch et le comportement du VLAN 1.

## 2. Proxmox et VM Debian

Le port 2 du switch transporte les VLAN 10 et 30. Le bridge Proxmox doit être
VLAN-aware. L'hôte Proxmox utilise le VLAN 10 (10.0.10.10/24, passerelle
10.0.10.1). La carte réseau de la VM Debian porte le tag VLAN 30 ; la VM
utilise 10.0.30.10/24, passerelle 10.0.30.1 et DNS 10.0.30.1.

Ne pas placer simultanément la même adresse IP sur le bridge parent et son
interface VLAN. Préparer et vérifier le trunk avant de déplacer l'accès de
gestion Proxmox ; conserver un accès console local.

## 3. Contrôle Ansible et règles d'administration

L'inventaire Ansible cible la VM Debian 10.0.30.10. Le PC personnel est
réservé en 10.0.20.10. Les autorisations d'administration doivent cibler
uniquement cette adresse /32, pas tout le VLAN 20 (qui contient aussi la
Xbox et l'Apple TV).

Flux à autoriser depuis 10.0.20.10 selon le besoin :
- SSH TCP/22 vers 10.0.30.10 pour Ansible ;
- MonoOps TCP/9090 vers 10.0.30.10 ;
- OPNsense 10.0.10.1 TCP/443 ;
- switch 10.0.10.2 sur ses ports de gestion actifs ;
- Proxmox 10.0.10.10 TCP/8006 et TCP/22 si nécessaire.

Les règles OPNsense et UFW doivent être cohérentes. Tester la connectivité
depuis le PC avant tout provisionnement ou changement de pare-feu.

## 4. Chemin d'une requête publique

```text
Visiteur HTTPS
    |
Cloudflare (DNS, WAF, Access selon configuration)
    | tunnel sortant
cloudflared (conteneur DeployOps, 172.31.250.20)
    | HTTP interne
Traefik (172.31.250.10)
    |
Console DeployOps ou application déployée
```

En mode cloudflare-tunnel, Traefik reste lié à 127.0.0.1 sur l'hôte. Aucun
port entrant n'est à rediriger sur la Livebox ou OPNsense pour le tunnel.
Cloudflare Access devant la console d'administration doit être configuré et
vérifié dans Cloudflare ; il n'est pas provisionné par ce dépôt.

Suricata sur OPNsense voit le trafic chiffré du tunnel et ne peut pas
inspecter le contenu HTTP transporté. CrowdSec sur Debian analyse les
journaux SSH, UFW et Traefik.

## 5. Séparation des couches

| Composant | Exécution | Responsabilité |
| --- | --- | --- |
| OPNsense | Sophos SG135 Rev.3, physique | Routage, firewall inter-VLAN, DHCP, Unbound, Suricata IDS |
| Proxmox VE | Fujitsu TX2540 M1, physique | Hyperviseur et réseau VLAN-aware |
| Debian 13 | VM VLAN 30 | Hôte des services et cible Ansible |
| SSH, sudo, UFW, Fail2ban, AppArmor | VM Debian | Sécurité locale |
| Docker Engine + Compose | VM Debian | Conteneurs |
| DeployOps | Docker Compose | Déploiements applicatifs et tunnel |
| MonoOps | Binaire natif systemd | Supervision de l'hôte |
| CrowdSec | Service systemd | Détection des journaux de l'hôte et de Traefik |
| Unbound / Suricata | OPNsense | DNS interne / IDS réseau |

Ansible gère Debian, SSH, le firewall local, Docker, DeployOps, MonoOps,
CrowdSec et les services natifs. Il ne configure pas OPNsense, le switch ou
Proxmox : ces composants restent administrés manuellement selon le guide
réseau v4.

DeployOps gère les applications, leurs conteneurs et leurs bases. Ansible
ne doit ni supprimer ni réinitialiser leurs volumes ou bases de données.

## 6. Ports locaux de la VM Debian

| Port | Service | Accès attendu |
| --- | --- | --- |
| TCP/22 | SSH | Depuis 10.0.20.10 uniquement |
| TCP/9090 | MonoOps | Depuis 10.0.20.10 uniquement |
| TCP/80, 443 | Traefik | Loopback en mode tunnel |
| TCP/8080 | API DeployOps | Loopback |
| TCP/8095 | API CrowdSec | Loopback |
| TCP/6060 | Métriques CrowdSec | Loopback |

Vérifier l'écoute réelle avec `sudo ss -lntup` et les ports Docker avec
`sudo docker ps --format '{{.Names}} {{.Ports}}'`.

## 7. Ressources, stockage et sauvegardes

Les ressources CPU, RAM et stockage de la VM sont configurées dans Proxmox
et doivent être ajustées après observation de la charge réelle. Le rôle
Ansible configure un swap fichier de 2 Gio par défaut. Les limites BuildKit
restent configurables dans l'inventaire.

Les sauvegardes Proxmox de la VM et les sauvegardes applicatives DeployOps
et MonoOps sont des mécanismes distincts. Copier les sauvegardes hors du
serveur et tester les restaurations. Aucun playbook ne formate un disque.