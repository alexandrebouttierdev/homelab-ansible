# Architecture de sécurité (défense en profondeur)

Ce document décrit **où** chaque contrôle s’applique et **ce qu’il voit**.
Les règles d’exploitation (secrets, SSH, sudo) sont dans
[`SECURITY.md`](SECURITY.md).

## 1. Couches, de l’extérieur vers l’intérieur

| # | Couche | Où | Voit | Ne voit pas / limite |
| --- | --- | --- | --- | --- |
| 1 | Cloudflare (DNS, WAF, Bot Fight, Access) | Cloudflare | requêtes HTTP en clair (termine HTTPS) | trafic non publié par le tunnel |
| 2 | Livebox Sosh | Routeur WAN | Fournit l'accès FTTH et une adresse DHCP au WAN OPNsense | Double NAT possible ; pas de bridge présumé |
| 3 | OPNsense : pare-feu, NAT | Sophos SG 135 | tout le trafic WAN↔LAN | contenu chiffré |
| 4 | Suricata (IDS) | OPNsense, interface WAN | entêtes, DNS, TLS SNI, trafic en clair | contenu du tunnel Cloudflare (chiffré) |
| 5 | Unbound (DNS résolveur) | OPNsense | requêtes DNS du LAN | — |
| 6 | UFW | Debian 13 sur le Fujitsu, chaîne `INPUT` | trafic destiné à l’hôte | ports publiés par Docker (chaîne `FORWARD`) |
| 7 | Filtre `DOCKER-USER` | Debian 13 sur le Fujitsu, chaîne `FORWARD` | trafic vers les ports publiés par Docker | ports liés à `127.0.0.1` (déjà fermés) |
| 8 | Fail2ban | Debian 13 sur le Fujitsu, journal `ssh.service` | échecs SSH | HTTP |
| 9 | CrowdSec (détection) | Debian 13 sur le Fujitsu | SSH (journald), noyau/UFW, journal d’accès Traefik | décisions **simulées** tant que le blocage n’est pas validé |
| 10 | AppArmor | Debian 13 sur le Fujitsu | confinement des processus profilés | processus non profilés |
| 11 | Applications | DeployOps | authentification applicative, sessions | — |

Aucun port entrant n’est ouvert sur OPNsense pour les applications : tout
passe par Cloudflare Tunnel. Ne jamais publier de port pour remplacer le
tunnel.

## 2. Exposition réelle du serveur Debian

- **LAN (`admin_cidr`)** : SSH `22`, MonoOps `9090`. Rien d’autre.
- **Hôte seulement (`127.0.0.1`)** : Traefik `80/443`, API DeployOps `8080`,
  API locale CrowdSec `8095`, métriques CrowdSec `6060`.
- **Internet** : rien en entrée. `cloudflared` établit une connexion sortante.
- PostgreSQL et Redis de DeployOps sont sur le réseau Docker `internal`
  (sans accès Internet, sans port publié).

Vérification : `sudo ss -ltnp`, `sudo docker ps --format '{{.Names}} {{.Ports}}'`,
`sudo ufw status verbose`, `sudo iptables -S DOCKER-USER`.

## 3. Docker et le pare-feu

Docker publie ses ports par DNAT puis la chaîne `FORWARD` : UFW (chaîne
`INPUT`) ne les filtre pas. Le rôle `docker` installe donc
`docker-user-filter.service`, qui (re)crée à chaque démarrage de Docker une
chaîne dédiée `HOMELAB-DOCKER-USER`, appelée en tête de `DOCKER-USER` :

1. connexions établies : acceptées (retour) ;
2. sources `127.0.0.1` et `admin_cidr` : acceptées ;
3. connexions des conteneurs vers le LAN (`10.0.0.0/8`, `192.168.0.0/16`) :
   refusées et journalisées, sauf DNS et `docker_lan_egress_allowed_cidrs`
   (limite le mouvement latéral d’un conteneur compromis) ;
4. autre trafic des réseaux Docker `172.16.0.0/12` (Internet, conteneurs) :
   accepté ;
5. tout le reste : rejeté.

La chaîne `DOCKER-USER` elle-même n’est jamais vidée : seul le saut vers
la chaîne dédiée est ajouté. Détails et retour arrière : [`docker.md`](docker.md).

## 4. Adresse réelle des visiteurs

Derrière le tunnel, Traefik voit l’adresse de `cloudflared`
(`172.31.250.20`) comme client. Pour que CrowdSec juge le vrai visiteur :

- le rôle `deployops` ajoute à la configuration Traefik de DeployOps la
  conservation de l’en-tête `Cf-Connecting-Ip` dans le journal d’accès ;
- le parseur local `homelab/traefik-cloudflare-real-ip` remplace l’adresse
  source par cet en-tête **uniquement** si la requête vient de l’adresse fixe
  de `cloudflared` et si la valeur est une IP valide. Un en-tête forgé par un
  autre client est ignoré (testé : voir [`security-testing.md`](security-testing.md)).

## 5. Listes blanches et risque de blocage

- La liste blanche officielle `crowdsecurity/whitelists` (tous les réseaux
  privés) est **retirée** : elle masquerait une attaque SSH depuis le LAN.
- La liste blanche locale `homelab/allowlist` (post-overflow) ne couvre que
  `127.0.0.0/8`, `::1`, les réseaux Docker `172.16.0.0/12` et
  `crowdsec_allowlist_cidrs` (poste d’administration).
- Fail2ban ignore `fail2ban_ignoreip` (par défaut `127.0.0.1/8 ::1`) : trois
  échecs SSH depuis le poste d’administration le bannissent une heure.
  Débannir : `sudo fail2ban-client set sshd unbanip <IP>`.

## 6. Comptes et privilèges

- `alex` : groupe `sudo` avec mot de passe, **pas** dans le groupe `docker`.
- Le Worker DeployOps monte le socket Docker : équivalent root sur l’hôte
  (choix documenté de DeployOps). Le reste de DeployOps tourne en UID 10001,
  système de fichiers en lecture seule, sans capacités.
- `monoops` n’est pas membre de `docker` ; seul `monoops-docker-proxy` y
  accède, en lecture.
- Les secrets (jetons Cloudflare, mots de passe, clé de chiffrement
  DeployOps) sont dans Ansible Vault ; sur le serveur, `/opt/deployops/.env`
  est en `0600 root`.

## 7. Passage de CrowdSec en blocage

Décidé seulement après une période d’observation : procédure, garde-fous et
retour arrière dans [`crowdsec.md`](crowdsec.md#6-passer-en-blocage).
