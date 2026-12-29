# Guide réseau — OPNsense, TL-SG108E et Proxmox

> Référence réseau du Homelab — version 4, 29 décembre 2026. Ce document remplace les anciens schémas réseau du dépôt lorsqu'ils décrivent une architecture différente.

## 1. Architecture cible

Le pare-feu **Sophos SG135 Rev.3** exécute OPNsense sur matériel dédié. Il assure le routage inter-VLAN, le filtrage, le DHCP, le DNS Unbound et Suricata en IDS. Le **TP-Link TL-SG108E** distribue les VLAN. Le **Fujitsu PRIMERGY TX2540 M1** héberge Proxmox VE et les machines virtuelles.

Chemin réseau :

`Internet / fibre Sosh → Livebox (routeur) → WAN Sophos/OPNsense → LAN trunk 802.1Q → TL-SG108E`

Le trunk du switch vers le Fujitsu transporte uniquement les VLAN 10 et 30. Le PC personnel, la Xbox Series S et l'Apple TV restent dans le VLAN 20, ce qui facilite la découverte locale AirPlay/Bonjour.

### Points à vérifier avant câblage

- Relever les noms exacts des interfaces WAN et LAN du Sophos depuis la console OPNsense. Ne pas déduire leur correspondance de la position physique des ports.
- Vérifier la révision matérielle et le firmware exacts du TL-SG108E.
- Relever le sous-réseau LAN de la Livebox : il doit être distinct de tous les réseaux 10.0.10.0/24 à 10.0.40.0/24.
- Si la Livebox reste en mode routeur et fournit une IP DHCP au WAN OPNsense, un double NAT est probable. Ne pas activer un hypothétique mode bridge sans vérifier sa disponibilité sur le modèle et l'offre Sosh.
- Garder un accès console/local pendant la configuration des VLAN et PVID. Une erreur peut couper l'accès au pare-feu ou au switch.

## 2. Câblage et ports

### Sophos SG135 Rev.3

Plan physique prévu :
- Port RJ45 1 : LAN vers port 1 du TL-SG108E (trunk VLAN 10, 20, 30, 40).
- Port RJ45 2 : WAN vers Livebox (DHCP IPv4 au départ).
- Ports 3 à 8 : réservés.
- Les ports combo SFP 7/8, la baie FleXi Port, MGMT et Console ne sont pas utilisés dans le câblage cible décrit ici.

Les numéros de ports du châssis sont indicatifs du plan de câblage. Les interfaces logiques OPNsense (par exemple igb0 ou em0) doivent être identifiées sur la machine.

### TP-Link TL-SG108E

| Port | Équipement | VLAN transportés | Mode / PVID |
| --- | --- | --- | --- |
| 1 | Sophos — LAN | 10, 20, 30, 40 tagués | Trunk / 4094 |
| 2 | Fujitsu — Proxmox | 10 et 30 tagués | Trunk limité / 4094 |
| 3 | PC personnel | 20 non tagué | Access / 20 |
| 4 | Xbox Series S | 20 non tagué | Access / 20 |
| 5 | Apple TV | 20 non tagué | Access / 20 |
| 6 à 8 | Réserve | Aucun VLAN utilisateur | Désactivés si possible, sinon quarantaine |

Pour les VLAN 802.1Q : ports 1 et 2 en Tagged selon le tableau ci-dessous ; ports 3 à 5 en Untagged uniquement dans le VLAN 20.

| VLAN | P1 Sophos | P2 Fujitsu | P3 PC | P4 Xbox | P5 Apple TV |
| --- | --- | --- | --- | --- | --- |
| 10 ADMIN | Tagged | Tagged | — | — | — |
| 20 PERSONNEL | Tagged | — | Untagged | Untagged | Untagged |
| 30 SERVEURS | Tagged | Tagged | — | — | — |
| 40 INVITÉS | Tagged | — | — | — | — |

**PVID 4094 :** ne pas l'appliquer aveuglément. Si cette valeur est utilisée, créer le VLAN 4094 et l'affecter en non tagué aux ports concernés, selon les possibilités du firmware. Si le switch ne permet pas cette combinaison, garder une configuration cohérente sans VLAN natif utilisateur et vérifier le comportement du VLAN 1. Le TL-SG108E est un switch Easy Smart : ne pas supposer qu'il offre toutes les fonctions d'un switch L2 d'entreprise.

## 3. VLAN et adressage IPv4

| VLAN | Nom | Réseau | Passerelle OPNsense | Usage |
| --- | --- | --- | --- | --- |
| 10 | ADMIN | 10.0.10.0/24 | 10.0.10.1 | Administration réseau et hyperviseur |
| 20 | PERSONNEL | 10.0.20.0/24 | 10.0.20.1 | PC, Xbox, Apple TV |
| 30 | SERVEURS | 10.0.30.0/24 | 10.0.30.1 | VM Debian et services |
| 40 | INVITÉS | 10.0.40.0/24 | 10.0.40.1 | Réservé à un futur réseau invité |

### Adresses prévues

| Équipement | Adresse | VLAN |
| --- | --- | --- |
| OPNsense — ADMIN | 10.0.10.1 | 10 |
| TL-SG108E — gestion | 10.0.10.2/24 | 10 |
| Proxmox — gestion | 10.0.10.10/24 | 10 |
| PC personnel — réservation suggérée | 10.0.20.10 | 20 |
| Debian production — VM | 10.0.30.10/24 | 30 |
| VM laboratoire — exemple | 10.0.30.20/24 | 30 |
| Xbox / Apple TV | DHCP 10.0.20.x | 20 |

L'Archer C6 n'est pas installé et ne fait pas partie du câblage actuel. Les adresses proposées doivent être vérifiées avant attribution.

Plages DHCP suggérées : .100 à .199 dans chaque réseau (10.0.10.100–199, 10.0.20.100–199, 10.0.30.100–199 et 10.0.40.100–199). Réserver les adresses d'infrastructure en dehors de ces plages.

## 4. Configuration OPNsense

1. Affecter au WAN l'interface reliée à la Livebox et configurer DHCP IPv4 au départ.
2. Affecter au parent LAN/trunk l'interface reliée au port 1 du switch. Ne pas mettre d'adresse IP sur le parent physique.
3. Créer sur ce parent les VLAN 10, 20, 30 et 40.
4. Assigner et activer les interfaces VLAN, avec les adresses de passerelle indiquées dans le tableau.
5. Ne configurer aucune passerelle sur les interfaces LAN : la route par défaut est côté WAN.
6. Domaine local : `home.arpa`. Fuseau : `Europe/Paris`. Définir un mot de passe administrateur robuste.
7. Restreindre l'interface web d'OPNsense au VLAN 10 et aux sources d'administration explicitement autorisées. Ne jamais l'exposer sur le WAN.

Les intitulés des menus peuvent varier avec la version OPNsense. Sauvegarder la configuration avant modification.

## 5. Configuration du switch

1. Activer le mode VLAN 802.1Q.
2. Créer les VLAN 10, 20, 30 et 40.
3. Appliquer les memberships Tagged/Untagged du tableau de ports.
4. Configurer les PVID conformément au tableau de ports et à la note sur le VLAN 4094.
5. Configurer l'adresse de gestion 10.0.10.2/24, passerelle 10.0.10.1 et VLAN de gestion 10 si la révision le prend en charge.
6. Changer le mot de passe administrateur, désactiver les services de gestion inutiles et retirer VLAN 1 des ports si le firmware le permet sans couper la gestion.

Ne pas modifier trunk et PVID à distance sans accès de secours. Vérifier les fonctions réellement disponibles sur la révision du switch.

## 6. Réseau Proxmox sur le Fujitsu

Le port 2 du switch transporte seulement les VLAN 10 et 30.

- Utiliser un bridge Linux VLAN-aware (par exemple `vmbr0`) lié à la carte réseau physique.
- Ne pas attribuer l'adresse de gestion au bridge parent non tagué.
- Placer la gestion Proxmox sur le VLAN 10, par exemple `vmbr0.10` avec `10.0.10.10/24` et passerelle `10.0.10.1`.
- Configurer la carte réseau de la VM Debian avec le tag VLAN 30 ; la VM utilise `10.0.30.10/24`.
- Les futures VM de laboratoire peuvent utiliser le VLAN 30 (exemple : `10.0.30.20`).
- Ne jamais configurer la même adresse IP simultanément sur le bridge parent et son interface VLAN.

Préparer le trunk VLAN 10 avant de déplacer l'interface de gestion Proxmox. Garder un accès console local au serveur pendant le changement. Les ports habituels sont TCP 8006 pour l'interface web Proxmox et TCP 22 pour SSH.

## 7. DHCP et DNS Unbound

- Activer un serveur DHCP par VLAN dans le service disponible sur la version OPNsense installée.
- Distribuer l'adresse de passerelle du VLAN comme serveur DNS.
- Activer Unbound DNS, lier l'écoute aux interfaces internes nécessaires et ne pas l'exposer sur le WAN.
- Autoriser les réseaux internes à interroger Unbound en UDP et TCP 53.
- Activer DNSSEC si la résolution amont le permet.
- Ajouter les noms locaux utiles, par exemple `proxmox.home.arpa` et `debian.home.arpa`.

Ne pas activer de redirection DNS forcée avant d'avoir validé DHCP, Unbound et les règles firewall.

## 8. Politique firewall inter-VLAN

OPNsense filtre le trafic entrant sur chaque interface. Construire les règles dans l'ordre : autorisations DNS/DHCP et exceptions ciblées avant les blocages, puis autorisation Internet selon la politique retenue.

| Source | Autoriser | Bloquer / limiter |
| --- | --- | --- |
| VLAN 10 ADMIN | DNS/DHCP vers OPNsense, administration des équipements et serveurs, Internet pour mises à jour | Accès entrant depuis les VLAN non administratifs |
| VLAN 20 PERSONNEL | DNS/DHCP, Internet, exceptions d'administration depuis le PC réservé | Accès général aux VLAN 10 et 30 |
| VLAN 30 SERVEURS | DNS/DHCP, sorties Internet nécessaires, accès entrant depuis ADMIN pour SSH/HTTPS et services explicitement requis | Initiation vers ADMIN et PERSONNEL sauf exceptions documentées |
| VLAN 40 INVITÉS | DNS/DHCP et Internet | Tous les réseaux internes |

Pour administrer depuis le PC du VLAN 20, réserver idéalement `10.0.20.10` puis créer uniquement les exceptions nécessaires :
- `10.0.20.10 → 10.0.10.1:443/TCP` pour OPNsense ;
- `10.0.20.10 → 10.0.10.2` sur les ports de gestion réellement activés du switch ;
- `10.0.20.10 → 10.0.10.10:8006/TCP` pour Proxmox ;
- SSH TCP 22 uniquement si nécessaire, vers les hôtes concernés.

Ne jamais donner ces droits à tout le VLAN 20. Ne pas placer une règle générale « allow any » avant les blocages inter-VLAN. Vérifier l'ordre des règles, les alias de réseaux internes et les journaux après chaque changement.

## 9. Suricata

Commencer en IDS (détection et alertes), sur l'interface WAN, avec un jeu de règles maintenu tel que ET Open et les catégories utiles. Observer les alertes et ajuster les faux positifs avant d'envisager l'IPS.

Ne pas supposer que Netmap/IPS fonctionne avec toutes les cartes réseau du SG135. Vérifier le pilote et le mode de capture supportés par la version OPNsense installée. Une activation IPS incorrecte peut perturber le trafic ou les performances. Suricata ne remplace ni les règles firewall, ni les mises à jour, ni la protection locale Debian.

## 10. Compatibilité avec homelab-ansible

Pour la VM Debian de production, l'inventaire Ansible doit cibler `10.0.30.10`. Ne pas utiliser l'ancienne adresse de VM de test `192.168.1.14`. Si Ansible est lancé depuis le PC personnel, les règles OPNsense doivent autoriser explicitement `10.0.20.10 → 10.0.30.10:22/TCP`.

Vérifier et adapter :
- `inventory/hosts.yml` : cible Debian `10.0.30.10` ;
- `inventory/group_vars/all/main.yml` : `admin_cidr` limité à l'IP réservée du PC, par exemple `10.0.20.10/32` après confirmation de l'adresse réellement utilisée ;
- les règles UFW/SSH et les accès de supervision selon les flux requis ;
- les enregistrements DNS internes `home.arpa` utiles.

Ne pas autoriser toute la plage VLAN 20 pour l'administration : Xbox et Apple TV partagent ce VLAN.

## 11. Checklist de mise en service

- [ ] Le WAN OPNsense reçoit une adresse de la Livebox et accède à Internet.
- [ ] Les interfaces physiques WAN et LAN du Sophos sont identifiées sans ambiguïté.
- [ ] Les VLAN 10, 20, 30 et 40 sont créés et assignés dans OPNsense.
- [ ] Le port 1 du switch transporte les VLAN 10, 20, 30 et 40 tagués.
- [ ] Le port 2 transporte les VLAN 10 et 30 tagués.
- [ ] Le PC, la Xbox et l'Apple TV obtiennent une adresse en 10.0.20.0/24.
- [ ] Le switch est joignable sur 10.0.10.2 depuis ADMIN.
- [ ] Proxmox est joignable sur 10.0.10.10 depuis ADMIN.
- [ ] La VM Debian est joignable sur 10.0.30.10.
- [ ] Les clients utilisent Unbound et la résolution DNS fonctionne.
- [ ] Le VLAN 20 ne peut pas accéder librement au VLAN 10.
- [ ] Le VLAN 30 ne peut pas initier de connexions vers ADMIN sans exception.
- [ ] Le VLAN 40 est isolé des réseaux internes lorsqu'il sera utilisé.
- [ ] Les configurations OPNsense et switch sont sauvegardées.
- [ ] Suricata fonctionne en IDS et ses alertes ont été vérifiées.

## 12. Références et limites

Consulter les documentations officielles OPNsense (interfaces, VLAN, Unbound, IDS/IPS), TP-Link (support, notices et firmware de la révision exacte) et Proxmox VE.

Ce guide est un document de conception basé sur le matériel et les usages communiqués. Les menus, options de VLAN de gestion et capacités IPS dépendent des versions exactes. Confirmer la révision du TL-SG108E, les interfaces du Sophos et le plan IP de la Livebox avant d'appliquer la configuration finale.
