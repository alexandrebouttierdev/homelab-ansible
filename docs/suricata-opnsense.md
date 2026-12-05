# Suricata sur OPNsense (manuel, hors Ansible)

Suricata tourne **uniquement sur OPNsense** (Sophos SG 135 Rev.3), jamais sur
le Dell. Ce dépôt ne le configure pas : ce document décrit les réglages
manuels. Référence : documentation OPNsense « Intrusion Prevention System »
(`https://docs.opnsense.org/manual/ips.html`) ; les noms de menus peuvent
varier selon la version d’OPNsense.

## 1. Ce que Suricata voit, et ne voit pas

| Voit | Ne voit pas |
| --- | --- |
| scans et connexions vers le WAN, trafic sortant du LAN | le contenu du tunnel Cloudflare (chiffré, sortant vers Cloudflare) |
| DNS en clair (si le LAN n’utilise pas DoH), SNI TLS, empreintes JA3/JA4 | les requêtes HTTP des visiteurs de DeployOps (terminées chez Cloudflare) |
| trafic d’un appareil compromis du LAN vers une infrastructure malveillante connue | le trafic entre conteneurs du Dell (ne sort pas du serveur) |

Conséquence : la détection applicative des visiteurs est assurée par
CrowdSec sur le Dell (journal de Traefik) ; Suricata surveille le réseau.
Les deux sont complémentaires, sans doublon.

## 2. Mise en place en mode détection (IDS)

Services → Intrusion Detection → Administration :

1. **Settings**
   - *Enabled* : coché.
   - *IPS mode* : **décoché** au départ (mode IDS, « PCAP live », alertes
     seulement). Aucun blocage tant que les faux positifs ne sont pas connus.
   - *Promiscuous mode* : décoché (sauf VLAN à surveiller sur une interface
     parente).
   - *Pattern matcher* : *Hyperscan* (fourni par Vectorscan dans les
     versions récentes) si le processeur le gère, sinon la valeur par défaut.
   - *Interfaces* : **WAN** (menaces entrantes et sortantes) ; ajouter le
     LAN seulement si la mémoire le permet, pour voir les adresses internes.
   - *Home networks* : le sous-réseau LAN (par exemple `192.168.10.0/24`).
   - *Log level* : par défaut ; activer *eve syslog output* si les alertes
     doivent être exportées.
2. **Download** : activer un nombre limité de jeux de règles gratuits et
   maintenus, par exemple ET open (`emerging-*` pertinents : `scan`,
   `exploit`, `malware`, `trojan`, `dns`, `policy` avec prudence) et les
   listes abuse.ch (SSL Blacklist, Feodo Tracker). Cliquer *Download &
   Update Rules*.
3. **Schedule** : mise à jour quotidienne des règles (tâche cron proposée par
   l’interface), à une heure creuse.
4. *Apply*. Vérifier dans **Alerts** l’arrivée d’alertes, et dans
   System → Log Files que Suricata tourne.

Ressources : surveiller CPU et mémoire du SG 135 (System → Activity) après
activation ; retirer des catégories de règles plutôt que d’ajouter du
matériel.

## 3. Période d’observation

2 à 4 semaines en IDS. Pour chaque alerte récurrente :

- identifier la source (Dell, poste, objet connecté) et la règle (SID) ;
- si légitime, désactiver **la règle** (onglet *Rules*, ou *User defined*
  pour une exception ciblée) plutôt qu’une catégorie entière ;
- noter les exceptions et leur justification.

## 4. Passage éventuel en IPS (blocage)

Seulement après la période d’observation, avec un accès console à OPNsense :

1. Interfaces → Settings : désactiver les déchargements matériels (CRC,
   TSO, LRO), puis **redémarrer OPNsense** (sinon le mode IPS peut ne pas
   fonctionner).
2. Intrusion Detection : cocher *IPS mode* (capture Netmap), puis passer les
   règles voulues de *Alert* à *Drop*, par politique (*Policy*) plutôt qu’en
   bloc.
3. Tester l’accès Internet du LAN, le tunnel Cloudflare du Dell (`docker
   compose logs cloudflared` : connexions maintenues) et l’accès SSH.

Retour arrière : décocher *IPS mode* et *Apply* (retour en IDS), ou
désactiver Suricata. Le trafic n’est alors plus filtré par Suricata, le
pare-feu OPNsense reste actif.

## 5. Ce qu’il ne faut pas faire

- Ne pas installer Suricata sur le Dell.
- Ne pas ouvrir de port entrant vers le Dell pour « faire voir » le trafic
  applicatif à Suricata : la publication passe par Cloudflare Tunnel.
- Ne pas lancer de tests d’intrusion agressifs depuis Internet vers sa propre
  adresse publique ([`security-testing.md`](security-testing.md)).
