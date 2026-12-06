# Tests avant déploiement et tests de sécurité non agressifs

Règle : **tout changement est validé sur une machine de test avant le Dell**,
et aucun test agressif (scan massif, force brute réelle, blocage
automatique) n’est lancé sur le réseau domestique.

## 1. Banc VirtualBox (avant le Dell)

### 1.1 Machine virtuelle

- Debian 13 netinst amd64, 2 vCPU, 4 Gio de RAM (8 si le build DeployOps
  est testé), disque 40 Gio, installation identique à
  [`installation-debian13.md`](installation-debian13.md) (« serveur SSH »
  seulement, mot de passe root, compte `alex`).
- Carte réseau en **accès par pont** (adresse sur le LAN) ou en NAT avec
  redirection du port 22 : adapter `ansible_host` et `admin_cidr`.
- Prendre un **instantané** « Debian fraîche » avant le premier
  provisionnement : chaque essai repart de cet état.

### 1.2 Inventaire de test

Ne pas modifier l’inventaire de production : copier `inventory/` dans un
répertoire hors du dépôt, y mettre l’adresse de la VM, un `vault.yml` de
test (jetons factices, autres secrets générés) et lancer les playbooks avec
`-i <copie>/hosts.yml`. Un jeton de tunnel factice fait redémarrer le
conteneur `cloudflared` en boucle : c’est attendu, et le rôle `verify` le
signale. Pour tester aussi le tunnel, créer un tunnel Cloudflare de test
distinct.

### 1.3 Contrôles à dérouler

| # | Contrôle | Commande / méthode | Attendu |
| --- | --- | --- | --- |
| 1 | Contrôles statiques | `./scripts/static-checks.sh` | OK |
| 2 | Premier provisionnement d’une Debian minimale | `./scripts/first-run.sh -i <copie>/hosts.yml` | une saisie du Vault ; `python3`, `sudo` installés ; aucun échec, rôle `verify` validé |
| 3 | Arrêt avant modification | `first-run.sh` avec `deployops_public_url` d’exemple ou un secret `REMPLACER` | arrêt au préflight, aucun rôle appliqué |
| 4 | Relance après un arrêt | `first-run.sh` à nouveau | reprise sans erreur |
| 5 | Idempotence | second `site.yml` | `changed=0` |
| 6 | Prévisualisation sur hôte provisionné | `site.yml --check` | `changed=0` |
| 7 | SSH par clé après durcissement | nouvelle session `ssh -o PasswordAuthentication=no` | connexion ; mot de passe refusé |
| 8 | Garde anti-coupure UFW | `--tags firewall -e admin_cidr=10.99.0.0/16` | arrêt avant toute modification d’UFW |
| 9 | Exposition | `ss -ltnp`, `docker ps`, `ufw status`, `iptables -S DOCKER-USER` | seuls 22 et 9090 hors boucle locale |
| 10 | DeployOps | `docker compose ps`, `curl 127.0.0.1:8080/ready` | services sains, `200` |
| 11 | Sauvegarde / restauration DeployOps | `systemctl start deployops-backup.service`, `backup.sh restore` | archive créée, restauration terminée, API `200` |
| 12 | CrowdSec : SSH | échec de connexion avec l’utilisateur de test (2.1) | ligne analysée, alerte `ssh-generic-test` (ou mise en liste blanche si la source y est) |
| 13 | CrowdSec : HTTP derrière tunnel | requête de test (2.2) | alerte `http-generic-test` sur l’IP de `Cf-Connecting-Ip`, aucune décision |
| 14 | `DOCKER-USER` après redémarrage de Docker | `systemctl restart docker` | saut vers `HOMELAB-DOCKER-USER` présent |
| 15 | Redémarrage complet | `reboot` puis `verify.yml` | SSH, Docker, filtre, DeployOps, MonoOps, CrowdSec, Fail2ban actifs |
| 16 | Conteneurs vers le LAN | `sudo docker run --rm busybox:1.37 sh -c 'nslookup deb.debian.org && wget -q -T5 -O /dev/null http://deb.debian.org && echo INTERNET_OK; wget -q -T5 -O /dev/null http://<IP OPNsense> \|\| echo LAN_REFUSE'` | `INTERNET_OK` puis `LAN_REFUSE` ; ligne `HOMELAB-DOCKER-LAN` dans `journalctl -k` ; scan Grype/Trivy de DeployOps toujours fonctionnel |
| 17 | Mises à jour automatiques des dépôts tiers | `sudo unattended-upgrade --dry-run --debug 2>&1 \| grep -E 'Allowed origins\|will be upgraded'` ; `apt-cache policy docker-ce` | `site=download.docker.com` dans les origines ; candidat Docker dans la version majeure installée (priorité 990) |

## 2. Tests de détection CrowdSec sans risque

CrowdSec fournit des scénarios de test qui déclenchent une alerte sur **une
seule** requête, sans force brute réelle. En mode simulation, aucune
décision n’est appliquée.

### 2.1 SSH

```bash
ssh crowdsec-test-NtktlJHV4TfBSK3wvlhiOBnl@IP_DU_SERVEUR   # échouer une fois
sudo cscli alerts list        # crowdsecurity/ssh-generic-test
```

Attention : Fail2ban bannit après 3 échecs en 10 minutes. Ne pas répéter
depuis le poste d’administration (ou l’ajouter à `fail2ban_ignoreip`).
Débannir : `sudo fail2ban-client set sshd unbanip <IP>`.

Depuis une source en liste blanche (`127.0.0.0/8`, réseaux Docker,
`crowdsec_allowlist_cidrs`), l’alerte est écartée :
`cscli metrics show acquisition` compte alors la ligne en *whitelisted*.

### 2.2 HTTP via Cloudflare

Une fois le tunnel en place, depuis n’importe quel navigateur :
`https://deploy.<domaine>/crowdsec-test-NtktlJHV4TfBSK3wvlhiOBnl`, puis
`sudo cscli alerts list` : alerte `crowdsecurity/http-generic-test` avec
**l’adresse publique du navigateur** (preuve que `Cf-Connecting-Ip` est
bien utilisé).

### 2.3 Analyse d’une ligne

```bash
sudo cscli explain --type syslog --log "Dec  5 17:07:46 optiplex sshd-session[4156]: Failed password for invalid user admin from 192.168.10.50 port 60466 ssh2"
```

Montre parseurs et scénarios concernés, sans rien injecter dans le moteur.

## 3. Ce qu’il ne faut pas faire

- Pas de `nmap` agressif, `hydra`, `nikto` ou équivalent contre le Dell, la
  box ou l’adresse publique.
- Pas d’activation du bouncer CrowdSec ni du mode IPS de Suricata pendant les
  tests.
- Pas de test depuis Internet vers l’adresse publique : rien n’y est publié.

## 4. Résultats de la migration (banc de test du dépôt)

La validation de cette migration a été faite dans un **conteneur systemd
Debian 13.8 minimal** (pas de `python3`, pas de `sudo`), faute de
VirtualBox dans l’environnement de développement. Écarts propres à ce banc,
appliqués à une copie du dépôt et non versionnés :

- `/` en overlay, absent des montages vus par Ansible : contrôle d’espace
  disque du préflight contourné ;
- Docker imbriqué : pilote de stockage `vfs` (overlayfs refusé) ;
- AppArmor et swap désactivés (non disponibles dans un conteneur) ;
- `cloudflared` de DeployOps avec un jeton factice, retiré de la liste
  contrôlée par `verify` ;
- image DeployOps construite à l’extérieur du banc (proxy TLS de
  l’environnement) puis chargée ; les journaux `LOG` de netfilter ne sortent
  pas d’un espace de noms réseau de conteneur (parseur UFW testé par
  `cscli explain`).

Résultats : contrôles 1 à 15 passés, avec ces adaptations (contrôles 2 à 4
sous leur forme d’alors : `first-run.sh` limité au bootstrap et au préflight,
puis `site.yml`). Ils doivent être
rejoués sur VirtualBox (AppArmor, swap, overlayfs, journaux UFW réels), puis
sur le Dell.
