# Architecture technique et choix de conception

## Matériel et responsabilités

Le serveur de production est un **Fujitsu PRIMERGY TX2540 M1** avec Debian 13
(Trixie) installée directement sur le matériel. Proxmox VE n'est pas utilisé.
Le Dell OptiPlex 3060 est conservé comme poste personnel et poste
d'administration ; il n'est pas la cible Ansible.

Le Sophos SG135 Rev.3 exécute OPNsense sur un matériel indépendant. Le
TP-Link TL-SG108E distribue les VLAN. Le plan réseau détaillé est décrit dans
le [guide réseau](network-guide.md).

## 1. Réseau et adressage

| VLAN | Nom | Réseau | Passerelle | Rôle |
| ---: | --- | --- | --- | --- |
| 10 | ADMIN | 10.0.10.0/24 | 10.0.10.1 | Administration des équipements réseau |
| 20 | PERSONNEL | 10.0.20.0/24 | 10.0.20.1 | PC, Xbox Series S, Apple TV |
| 30 | SERVEURS | 10.0.30.0/24 | 10.0.30.1 | Fujitsu Debian et services |
| 40 | INVITÉS | 10.0.40.0/24 | 10.0.40.1 | Réseau invité isolé |

| Équipement | Adresse | VLAN |
| --- | --- | ---: |
| OPNsense — ADMIN | 10.0.10.1/24 | 10 |
| TL-SG108E — gestion | 10.0.10.2/24 | 10 |
| PC d'administration | 10.0.20.10/24 (réservation) | 20 |
| OPNsense — PERSONNEL | 10.0.20.1/24 | 20 |
| Fujitsu — Debian 13 | 10.0.30.10/24 | 30 |
| OPNsense — SERVEURS | 10.0.30.1/24 | 30 |
| OPNsense — INVITÉS | 10.0.40.1/24 | 40 |

L'ancienne adresse 10.0.10.10, précédemment prévue pour la gestion Proxmox,
n'est plus attribuée. Le serveur Debian ne possède qu'une adresse LAN :
10.0.30.10/24. Le VLAN 10 reste utilisé par OPNsense et le switch.

## 2. Câblage du TL-SG108E

| Port | Équipement | VLAN | Mode / PVID |
| ---: | --- | --- | --- |
| 1 | Sophos / LAN OPNsense | 10, 20, 30, 40 tagués | Trunk |
| 2 | Fujitsu / Debian | 30 non tagué | Access / PVID 30 |
| 3 | PC personnel | 20 non tagué | Access / PVID 20 |
| 4 | Xbox Series S | 20 non tagué | Access / PVID 20 |
| 5 | Apple TV | 20 non tagué | Access / PVID 20 |
| 6 à 8 | Réserve | Aucun VLAN utilisateur | Désactivés ou quarantaine |

Le port 2 ne transporte pas le VLAN 10 : Debian n'a pas de sous-interface
802.1Q et ne reçoit aucun trafic de ce VLAN. Le PVID 30 affecte les trames
non taguées du serveur au VLAN SERVEURS. Vérifier la révision matérielle et
le firmware du switch avant application. Ne pas configurer un PVID de
quarantaine sans créer le VLAN correspondant.

## 3. Administration et filtrage

Le PC d'administration utilise 10.0.20.10/32. Les règles OPNsense
autorisent uniquement cette adresse vers les interfaces de gestion et le
serveur, selon les besoins :

- 10.0.10.1:443/TCP : interface web OPNsense ;
- 10.0.10.2 : ports de gestion réellement activés sur le switch ;
- 10.0.30.10:22/TCP : SSH et Ansible ;
- 10.0.30.10:9090/TCP : MonoOps si nécessaire.

Ne pas autoriser tout le VLAN 20 : la Xbox et l'Apple TV partagent ce réseau.
Le VLAN 20 ne doit pas disposer d'un accès général aux VLAN 10 et 30.
Le VLAN 40 est isolé des réseaux internes.

Le rôle firewall Ansible conserve admin_cidr: 10.0.20.10/32. Les règles
OPNsense et UFW doivent rester cohérentes. Tester la connectivité depuis le
PC avant tout provisionnement ou changement de pare-feu.

## 4. Services et flux publics

En mode Cloudflare Tunnel, le tunnel est initié depuis le serveur Debian.
Aucun port entrant n'est à rediriger sur la Livebox ou OPNsense. Traefik et
l'API DeployOps restent liés à loopback selon la configuration du dépôt.

Suricata fonctionne sur OPNsense en IDS. CrowdSec analyse les journaux
locaux de Debian et les journaux Traefik ; il reste en mode détection seule
tant que le passage en blocage n'a pas été explicitement validé.

## 5. Séparation des couches

| Composant | Exécution | Responsabilité |
| --- | --- | --- |
| OPNsense | Sophos SG135 Rev.3, physique | Routage, firewall inter-VLAN, DHCP, Unbound, Suricata IDS |
| TL-SG108E | Switch physique | Distribution des VLAN |
| Debian 13 | Fujitsu TX2540 M1, physique | Hôte des services et cible Ansible |
| SSH, sudo, UFW, Fail2ban, AppArmor | Debian | Sécurité locale |
| Docker Engine + Compose | Debian | Conteneurs |
| DeployOps | Docker Compose | Déploiements applicatifs et tunnel |
| MonoOps | Binaire natif systemd | Supervision de l'hôte |
| CrowdSec | Service systemd | Détection des journaux de l'hôte et de Traefik |
| Unbound / Suricata | OPNsense | DNS interne / IDS réseau |

Ansible gère Debian, SSH, le firewall local, Docker, DeployOps, MonoOps,
CrowdSec et les services natifs. Il ne configure pas OPNsense ni le switch :
ces composants restent administrés manuellement.

DeployOps gère les applications, leurs conteneurs et leurs bases. Ansible
ne doit ni supprimer ni réinitialiser leurs volumes ou bases de données.

## 6. Ports locaux du serveur

| Port | Service | Accès attendu |
| --- | --- | --- |
| TCP/22 | SSH | Depuis 10.0.20.10 uniquement |
| TCP/9090 | MonoOps | Depuis 10.0.20.10 uniquement |
| TCP/80, 443 | Traefik | Loopback en mode tunnel |
| TCP/8080 | API DeployOps | Loopback |
| TCP/8095 | API CrowdSec | Loopback |
| TCP/6060 | Métriques CrowdSec | Loopback |

Vérifier l'écoute réelle avec sudo ss -lntup et les ports Docker avec
sudo docker ps --format '{{.Names}} {{.Ports}}'.

## 7. Ressources, stockage et sauvegardes

Le TX2540 M1 possède un Xeon E5-2420 v2, 32 Go de RAM ECC, trois disques SAS
de 300 Go, un SSD de 256 Go et une carte RAID SAS avec cache. Le choix du
disque système, le niveau RAID et le partitionnement doivent être confirmés
sur la machine avant l'installation : ce document ne prescrit aucune
réinitialisation des disques.

Ansible ne partitionne, ne formate et ne déplace aucun disque. Les sauvegardes
du système et les sauvegardes applicatives DeployOps/MonoOps sont distinctes.
Copier les sauvegardes hors du serveur et tester les restaurations.
