# Guide réseau — Debian native, OPNsense et TL-SG108E

> Architecture cible du Homelab. Le Fujitsu TX2540 M1 exécute Debian 13
> directement sur le matériel. Proxmox n'est pas utilisé.

## Architecture générale

- Livebox Sosh : accès fibre et routeur WAN.
- Sophos SG135 Rev.3 : OPNsense sur matériel dédié, routage inter-VLAN,
  firewall, DHCP, Unbound et Suricata en IDS.
- TP-Link TL-SG108E : switch Easy Smart 8 ports.
- Fujitsu PRIMERGY TX2540 M1 : Debian 13 native, serveur des services.
- Dell OptiPlex 3060 : poste personnel et poste d'administration.
- Aucun Proxmox, bridge VLAN-aware ou interface VLAN Debian dans la cible.

```text
Internet / fibre Sosh
        |
Livebox
        |
WAN Sophos SG135 / OPNsense
        |
LAN trunk 802.1Q
        |
TP-Link TL-SG108E
  |       |       |       |
Fujitsu  PC     Xbox   Apple TV
VLAN30  VLAN20  VLAN20  VLAN20
```

## VLAN et adressage

| VLAN | Nom | Réseau | Passerelle | Usage |
| ---: | --- | --- | --- | --- |
| 10 | ADMIN | 10.0.10.0/24 | 10.0.10.1 | Administration réseau |
| 20 | PERSONNEL | 10.0.20.0/24 | 10.0.20.1 | PC, Xbox Series S, Apple TV |
| 30 | SERVEURS | 10.0.30.0/24 | 10.0.30.1 | Fujitsu Debian et services |
| 40 | INVITÉS | 10.0.40.0/24 | 10.0.40.1 | Réseau invité isolé |

### Adresses de référence

| Équipement | Adresse | VLAN |
| --- | --- | ---: |
| OPNsense ADMIN | 10.0.10.1/24 | 10 |
| Switch TL-SG108E | 10.0.10.2/24 | 10 |
| PC d'administration | 10.0.20.10/24 (réservation DHCP) | 20 |
| OPNsense PERSONNEL | 10.0.20.1/24 | 20 |
| Fujitsu Debian 13 | 10.0.30.10/24 | 30 |
| OPNsense SERVEURS | 10.0.30.1/24 | 30 |
| OPNsense INVITÉS | 10.0.40.1/24 | 40 |

L'adresse 10.0.10.10, précédemment utilisée pour la gestion Proxmox, n'est
plus attribuée. Le serveur Debian ne possède qu'une adresse, 10.0.30.10/24.
Le VLAN 10 reste réservé à l'administration des équipements réseau.

Plages DHCP suggérées : .100 à .199 sur chaque VLAN. Vérifier les conflits
avant d'attribuer une adresse statique ou une réservation DHCP.

## Câblage du TL-SG108E

| Port | Équipement | VLAN transportés | Mode / PVID |
| ---: | --- | --- | --- |
| 1 | Sophos / LAN OPNsense | 10, 20, 30, 40 tagués | Trunk |
| 2 | Fujitsu / Debian | 30 non tagué | Access / 30 |
| 3 | PC personnel | 20 non tagué | Access / 20 |
| 4 | Xbox Series S | 20 non tagué | Access / 20 |
| 5 | Apple TV | 20 non tagué | Access / 20 |
| 6 à 8 | Libres | Aucun VLAN utilisateur | Désactivés ou quarantaine |

Le port 2 ne transporte que le VLAN 30 non tagué. Debian configure directement
son interface Ethernet physique : aucune sous-interface 802.1Q n'est requise.
Le PVID 30 classe les trames non taguées entrantes dans le VLAN SERVEURS.
Ne pas configurer un PVID de quarantaine sans créer le VLAN correspondant
et vérifier le comportement du VLAN 1. Vérifier la révision matérielle exacte
du switch et son firmware.

## Sophos SG135 Rev.3 et OPNsense

Plan physique prévu : port LAN du Sophos vers le port 1 du switch (trunk
VLAN 10/20/30/40), port WAN vers la Livebox (DHCP IPv4 au départ), ports
restants en réserve. Les noms exacts des interfaces doivent être confirmés
dans la console OPNsense ; ne pas supposer que l'ordre logique correspond
aux prises physiques.

Créer les VLAN 10, 20, 30 et 40 sur l'interface LAN identifiée, puis les
assigner avec les adresses suivantes :

- ADMIN : 10.0.10.1/24
- PERSONNEL : 10.0.20.1/24
- SERVEURS : 10.0.30.1/24
- INVITÉS : 10.0.40.1/24

Ne pas attribuer d'adresse IP au parent LAN ; les IP sont portées par les
interfaces VLAN. Pas de passerelle configurée sur les interfaces LAN.

## DHCP et DNS Unbound

Activer DHCP sur les VLAN selon les plages retenues. Activer Unbound,
l'écouter uniquement sur les interfaces internes nécessaires et distribuer
l'adresse de la passerelle du VLAN comme DNS via DHCP. Vérifier les
réservations et les adresses réellement disponibles.

## Politique firewall de départ

- VLAN 10 ADMIN : accès aux équipements d'administration et aux serveurs sur
  les ports explicitement requis ; Internet pour les mises à jour.
- VLAN 20 PERSONNEL : DNS/DHCP et Internet ; pas d'accès général aux VLAN 10
  et 30. Exceptions d'administration limitées à 10.0.20.10.
- VLAN 30 SERVEURS : DNS/DHCP et sorties Internet nécessaires ; accès entrant
  depuis 10.0.20.10 pour SSH/Ansible et MonoOps ; pas d'initiation générale
  vers ADMIN ou PERSONNEL.
- VLAN 40 INVITÉS : DNS/DHCP et Internet ; blocage des réseaux internes.

Depuis le PC 10.0.20.10, autoriser uniquement les flux requis :

- 10.0.10.1 TCP/443 : interface web OPNsense ;
- 10.0.10.2 : ports de gestion réellement activés sur le switch ;
- 10.0.30.10 TCP/22 : Ansible/SSH ;
- 10.0.30.10 TCP/9090 : MonoOps si nécessaire.

Ne pas créer de règle vers 10.0.10.10 : cette ancienne IP Proxmox n'est
plus utilisée. Les exceptions doivent précéder le blocage général des
réseaux internes. Ne jamais autoriser tout le VLAN 20 à administrer les
équipements.

## Suricata

Commencer en IDS, avec une interface et un jeu de règles maintenu comme
ET Open. Observer les alertes et corriger les faux positifs. N'envisager
l'IPS qu'après validation du pilote, du mode de capture et de la
compatibilité Netmap de la version OPNsense et des interfaces du SG135.
Suricata ne remplace pas le firewall ni la sécurité locale Debian.

## Contrôles avant mise en service

- [ ] Réseau LAN Livebox distinct des réseaux 10.0.10.0/24 à 10.0.40.0/24.
- [ ] Interfaces WAN/LAN physiques du Sophos identifiées.
- [ ] VLAN 10/20/30/40 créés et assignés dans OPNsense.
- [ ] Port 1 switch : VLAN 10/20/30/40 tagués.
- [ ] Port 2 switch : VLAN 30 non tagué, PVID 30.
- [ ] PC, Xbox et Apple TV reçoivent une adresse 10.0.20.x.
- [ ] Switch joignable sur 10.0.10.2 depuis le PC d'administration via règle OPNsense.
- [ ] Fujitsu Debian joignable sur 10.0.30.10 depuis le PC d'administration.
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
