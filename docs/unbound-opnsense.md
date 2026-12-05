# Unbound sur OPNsense (manuel, hors Ansible)

Unbound est le résolveur DNS du LAN, **sur OPNsense uniquement**. Pas
d’AdGuard Home, ni sur Debian ni sur OPNsense. Référence : documentation
OPNsense « Unbound DNS » (`https://docs.opnsense.org/manual/unbound.html`) ;
les noms de menus peuvent varier selon la version.

## 1. Réglages de base

Services → Unbound DNS → General :

- *Enable Unbound* : coché ; *Listen port* 53 ; interfaces d’écoute : LAN
  (et localhost).
- *Enable DNSSEC Support* : coché (protège contre l’empoisonnement du cache).
- *Register DHCP leases / static mappings* : coché si l’on veut résoudre les
  noms locaux (`optiplex.lan` → adresse du Dell).

Services → DHCPv4 → LAN : le serveur DNS distribué est l’adresse LAN
d’OPNsense. Le Dell utilise ce DNS (bail DHCP statique, ou
`dns-nameservers` / `resolv.conf` en adresse statique,
voir [`installation-debian13.md`](installation-debian13.md#3-réseau-du-dell)).

## 2. Résolution récursive ou transfert

Deux choix, à faire une fois :

- **Récursif (défaut)** : Unbound interroge directement les serveurs
  racine ; aucune dépendance à un fournisseur, DNSSEC validé localement.
- **Transfert chiffré (DNS over TLS)** : Unbound → DNS over TLS, serveurs sur
  le port **853** avec le nom à vérifier (*Verify CN*), par exemple ceux
  de Cloudflare ou Quad9. Masque les requêtes au FAI. La documentation
  OPNsense signale qu’un transfert global peut échouer si le serveur amont
  ne gère pas DNSSEC : choisir un amont qui le valide.

Pour empêcher un appareil du LAN de contourner Unbound : règle pare-feu LAN
bloquant le port 53 sortant vers Internet (et redirection NAT vers
`127.0.0.1:53` si souhaité), comme le décrit la documentation OPNsense.

## 3. Listes de blocage (optionnel)

Services → Unbound DNS → Blocklist : sources prédéfinies ou URL, liste
d’autorisations, réponse NXDOMAIN ou adresse fixe ; tâche cron pour les
mises à jour. Commencer par une seule liste modérée et vérifier que les
domaines utiles (Cloudflare, GitHub, registres Docker et npm utilisés par les
builds DeployOps, `packagecloud.io` pour CrowdSec, `download.docker.com`,
`deb.debian.org`) ne sont pas bloqués.

## 4. Interactions avec le Dell

- Les builds DeployOps, Docker, CrowdSec (hub, CAPI) et MonoOps (releases,
  base Grype) passent tous par ce DNS : une panne d’Unbound casse les mises à
  jour et les builds, pas les services déjà démarrés.
- `cloudflared` résout les adresses de Cloudflare au démarrage du tunnel : un
  blocage DNS de `*.argotunnel.com` / `*.cloudflare.com` empêche le tunnel de
  se connecter.
- Docker transmet aux conteneurs le résolveur de l’hôte (via son DNS
  embarqué) : aucun réglage Docker spécifique n’est nécessaire.

## 5. Vérifications

Depuis le Dell :

```bash
resolvectl status 2>/dev/null || cat /etc/resolv.conf   # serveur = OPNsense
getent hosts deb.debian.org
getent hosts region1.v2.argotunnel.com
```

Sur OPNsense : Reporting → Unbound DNS (requêtes, blocages, statut DNSSEC).
