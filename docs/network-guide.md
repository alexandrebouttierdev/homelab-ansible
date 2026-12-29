# Guide réseau v4 — OPNsense, Sophos SG135 Rev.3 et TL-SG108E

> Synthèse du guide HTML v4 fourni le 29 décembre 2026. Le plan ci-dessous
> est la référence réseau du dépôt ; les points à confirmer avant mise en
> service restent signalés comme tels.

## Architecture cible

- Livebox Sosh en mode routeur, reliée au WAN du Sophos.
- Sophos SG135 Rev.3 : OPNsense physique, routage inter-VLAN, DHCP, Unbound et Suricata en IDS.
- TP-Link TL-SG108E : switch Easy Smart 8 ports.
- Fujitsu TX2540 M1 : Proxmox VE, avec VM Debian 13 de production.
- Pas d'Archer C6 actuellement.
- Le Dell OptiPlex 3060 est conservé comme PC personnel.

## VLAN et adressage

| VLAN | Nom | Réseau | Passerelle | Usage |
| ---: | --- | --- | --- | --- |
| 10 | ADMIN | 10.0.10.0/24 | 10.0.10.1 | Administration réseau et hyperviseur |
| 20 | PERSONNEL | 10.0.20.0/24 | 10.0.20.1 | PC, Xbox Series S, Apple TV |
| 30 | SERVEURS | 10.0.30.0/24 | 10.0.30.1 | VM Debian et services |
| 40 | INVITÉS | 10.0.40.0/24 | 10.0.40.1 | Futur réseau invité |

### Adresses proposées

| Équipement | Adresse | VLAN |
| --- | --- | ---: |
| OPNsense ADMIN | 10.0.10.1 | 10 |
| Switch TL-SG108E | 10.0.10.2 | 10 |
| Proxmox | 10.0.10.10 | 10 |
| PC personnel | 10.0.20.10 (réservation DHCP) | 20 |
| OPNsense PERSONNEL | 10.0.20.1 | 20 |
| Debian production (VM) | 10.0.30.10 | 30 |
| OPNsense SERVEURS | 10.0.30.1 | 30 |
| VM laboratoire (exemple) | 10.0.30.20 | 30 |
| OPNsense INVITÉS | 10.0.40.1 | 40 |

Plages DHCP suggérées : .100 à .199 sur chaque VLAN. Vérifier les conflits
avant d'attribuer une adresse statique ou une réservation DHCP.

## Câblage du TL-SG108E

| Port | Équipement | VLAN transportés | Mode / PVID |
| ---: | --- | --- | --- |
| 1 | Sophos / LAN OPNsense | 10, 20, 30, 40 tagués | Trunk / 4094 |
| 2 | Fujitsu / Proxmox | 10, 30 tagués | Trunk limité / 4094 |
| 3 | PC personnel | 20 non tagué | Access / 20 |
| 4 | Xbox Series S | 20 non tagué | Access / 20 |
| 5 | Apple TV | 20 non tagué | Access / 20 |
| 6 à 8 | Libres | Aucun VLAN utilisateur | Désactivés ou quarantaine |

Le VLAN 4094 doit être créé et affecté en non tagué aux ports concernés si
le firmware le permet. Ne pas configurer un PVID sans vérifier l'appartenance
VLAN correspondante et le comportement du VLAN 1. Vérifier la révision
matérielle exacte du switch.

## Sophos SG135 Rev.3

Plan physique prévu : port 1 LAN vers le port 1 du switch (trunk VLAN
10/20/30/40), port 2 WAN vers la Livebox (DHCP IPv4 au départ), ports 3 à 8
en réserve. Les noms exacts des interfaces doivent être confirmés dans la
console OPNsense ; ne pas supposer que l'ordre logique correspond aux prises.

Créer les VLAN 10, 20, 30 et 40 sur l'interface LAN identifiée, puis les
assigner avec les adresses suivantes :

- ADMIN : 10.0.10.1/24
- PERSONNEL : 10.0.20.1/24
- SERVEURS : 10.0.30.1/24
- INVITÉS : 10.0.40.1/24

Ne pas attribuer d'adresse IP au parent LAN ; les IP sont portées par les
interfaces VLAN. Pas de passerelle configurée sur les interfaces LAN.

## Proxmox et VM Debian

Le port 2 du switch transporte VLAN 10 et 30 tagués. Activer VLAN-aware
sur le bridge Proxmox. Exemple :

- vmbr0 : bridge VLAN-aware, sans IP sur le parent ;
- vmbr0.10 : gestion Proxmox, 10.0.10.10/24, passerelle 10.0.10.1 ;
- carte réseau VM Debian : tag VLAN 30 ;
- VM Debian : 10.0.30.10/24, passerelle 10.0.30.1.

Préparer le trunk et valider le VLAN 10 avant de déplacer l'accès de gestion.
Conserver l'accès console local à Proxmox.

## DHCP et DNS Unbound

Activer DHCP sur chaque VLAN dans OPNsense selon les plages retenues.
Activer Unbound, l'écouter uniquement sur les interfaces internes nécessaires
et distribuer l'adresse de la passerelle du VLAN comme DNS via DHCP.
Exemples de noms locaux : proxmox.home.arpa et debian.home.arpa.

## Politique firewall de départ

- VLAN 10 ADMIN : accès aux équipements d'administration et aux serveurs sur les ports explicitement requis ; Internet pour les mises à jour.
- VLAN 20 PERSONNEL : DNS/DHCP et Internet ; pas d'accès général aux VLAN 10 et 30. Exceptions d'administration limitées à 10.0.20.10.
- VLAN 30 SERVEURS : DNS/DHCP et sorties Internet nécessaires ; accès entrant depuis ADMIN pour SSH/HTTPS et services explicitement requis ; pas d'initiation générale vers ADMIN ou PERSONNEL.
- VLAN 40 INVITÉS : DNS/DHCP et Internet ; blocage des réseaux internes.

Depuis le PC 10.0.20.10, autoriser uniquement les flux requis :

- 10.0.10.1 TCP/443 : OPNsense ;
- 10.0.10.2 : ports de gestion réellement activés sur le switch ;
- 10.0.10.10 TCP/8006 et TCP/22 si nécessaire : Proxmox ;
- 10.0.30.10 TCP/22 : Ansible/SSH ;
- 10.0.30.10 TCP/9090 : MonoOps si nécessaire.

Ces exceptions doivent précéder le blocage général des réseaux internes.
Ne jamais autoriser tout le VLAN 20 à administrer les équipements.

## Suricata

Commencer en IDS, avec l'interface WAN et un jeu de règles maintenu comme
ET Open. Observer les alertes et corriger les faux positifs. N'envisager l'IPS
qu'après validation du pilote, du mode de capture et de la compatibilité
Netmap de la version OPNsense et des interfaces du SG135. Suricata ne remplace
pas le firewall ni la sécurité locale Debian.

## Contrôles avant mise en service

- [ ] Réseau LAN Livebox distinct des réseaux 10.0.10.0/24 à 10.0.40.0/24.
- [ ] Interfaces WAN/LAN physiques du Sophos identifiées.
- [ ] VLAN 10/20/30/40 créés et assignés dans OPNsense.
- [ ] Port 1 switch : VLAN 10/20/30/40 tagués.
- [ ] Port 2 switch : VLAN 10 et 30 tagués.
- [ ] PC, Xbox et Apple TV reçoivent une adresse 10.0.20.x.
- [ ] Switch joignable sur 10.0.10.2 depuis ADMIN.
- [ ] Proxmox joignable sur 10.0.10.10 depuis ADMIN.
- [ ] VM Debian joignable sur 10.0.30.10 depuis le PC d'administration.
- [ ] DHCP et Unbound fonctionnent.
- [ ] VLAN 20 ne peut pas accéder librement aux VLAN 10 et 30.
- [ ] VLAN 30 ne peut pas initier de connexions vers ADMIN/PERSONNEL sans exception.
- [ ] VLAN 40 isolé des réseaux internes avant son utilisation.
- [ ] Configurations OPNsense et switch sauvegardées.
- [ ] Suricata IDS actif et alertes vérifiées.

## Points à confirmer avant application

- Sous-réseau LAN réel de la Livebox et éventuel double NAT.
- Noms exacts des interfaces du Sophos dans OPNsense.
- Révision matérielle et firmware du TL-SG108E.
- Support du VLAN de quarantaine 4094 et fonction Management VLAN du switch.
- Compatibilité du mode IPS/Netmap avec les interfaces et pilotes du SG135.
- Réservations DHCP et adresses effectivement disponibles.

Ce document est un plan de conception, pas une preuve de configuration
effective. Valider chaque étape sur le matériel avant d'appliquer les règles.