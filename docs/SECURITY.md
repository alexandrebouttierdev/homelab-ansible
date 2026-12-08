# Sécurité

## Périmètre

Ansible gère SSH, AppArmor, UFW, Fail2ban, Docker et son filtre
`DOCKER-USER`, l'installation et la mise à jour de DeployOps (dernière
release GitHub) et de sa sauvegarde planifiée, CrowdSec (détection), MonoOps et,
s'il est activé, le cloudflared natif. DeployOps reste responsable des
applications, de leurs conteneurs et de leurs bases. OPNsense (pare-feu,
Suricata, Unbound) est configuré à la main.

Vue d'ensemble des couches : [`security-architecture.md`](security-architecture.md).

## SSH

- utiliser une clé Ed25519 dédiée ;
- conserver une session SSH existante pendant toute modification ;
- valider l’accès depuis une seconde session avant de désactiver
  l’authentification par mot de passe ;
- vérifier les clés hôte avec `sudo sshd -t` ;
- limiter les connexions avec `AllowUsers`.

Ne pas désactiver PasswordAuthentication tant qu’une connexion par clé
n’a pas été validée indépendamment.

## Pare-feu

UFW doit rester la couche hôte. Les ports publiés par Docker peuvent
contourner UFW ; la chaîne `HOMELAB-DOCKER-USER` (unité
`docker-user-filter.service`, rejouée à chaque démarrage de Docker) limite
les publications à `admin_cidr` et refuse les connexions des conteneurs vers
le LAN, DNS excepté. Vérifier cette politique avec `docker ps`,
`docker network inspect` et `iptables -S HOMELAB-DOCKER-USER`.

Avant d'activer UFW, le rôle `firewall` vérifie que la session SSH
d'Ansible provient de `admin_cidr` et s'arrête sinon.

Ne pas publier PostgreSQL ou Redis sur Internet ou sur le LAN. Traefik et
l'API DeployOps sont liés à `127.0.0.1` ; MonoOps est accessible uniquement
depuis `admin_cidr`. Ne pas publier de port entrant pour remplacer
Cloudflare Tunnel.

## Docker

- désactiver l’accès du démon en TCP ;
- ne pas ajouter `alex` au groupe docker ;
- considérer le groupe docker comme un accès pratiquement équivalent
  à root ;
- limiter les journaux des conteneurs ;
- conserver `live-restore` (validé avec DeployOps : les conteneurs
  survivent à un redémarrage du démon) ;
- le Worker DeployOps monte le socket Docker : le traiter comme un accès
  root (comptes de la console DeployOps à réserver).

## AppArmor et Fail2ban

AppArmor doit rester actif sauf erreur démontrée. Les profils par défaut
doivent être contrôlés en mode enforce ou complain avant toute hypothèse
sur leur efficacité.

Fail2ban est limité au journal SSH avec des seuils raisonnables (3 échecs
en 10 minutes, bannissement d'une heure). L'adresse du poste
d'administration peut être ajoutée à `fail2ban_ignoreip` ; sinon, débannir
avec `sudo fail2ban-client set sshd unbanip <IP>`.

## CrowdSec

CrowdSec fonctionne en **détection seule** (`crowdsec_simulation: true`,
aucun bouncer). Ne pas activer `crowdsec_firewall_bouncer_enabled` sans
la validation décrite dans [`crowdsec.md`](crowdsec.md).

## Secrets

Les secrets sont conservés dans `inventory/group_vars/all/vault.yml`,
chiffré avec Ansible Vault et exclu de Git : jetons Cloudflare (tunnel
DeployOps et tunnel natif, toujours distincts), mots de passe PostgreSQL et
Redis de DeployOps, clé de chiffrement DeployOps. Cette clé est
irremplaçable : la conserver aussi hors du serveur et hors du Vault (gestionnaire
de mots de passe). `scripts/static-checks.sh` refuse un dépôt qui en
contiendrait une en clair.

Ne jamais afficher les secrets dans les sorties, les journaux, les
captures d’écran ou la documentation.

## Élévation de privilèges

Le compte `alex` appartient au groupe `sudo`. La règle du projet exige une
authentification par mot de passe ; ne pas ajouter de règle `NOPASSWD`.
Ansible demande le mot de passe au lancement avec `--ask-become-pass`.

Au premier provisionnement, `scripts/first-run.sh` lance
`playbooks/bootstrap.yml`, qui se connecte comme `alex`, utilise temporairement
`su` avec le mot de passe root saisi à l’exécution, installe `sudo` et ajoute
`alex` au groupe correspondant. Le script réinitialise la connexion SSH puis
lance `playbooks/site.yml`, qui demande le mot de passe sudo d’`alex`. Le
mot de passe du Vault, saisi une fois, passe aux deux playbooks par une
variable d’environnement (`scripts/vault-password-env.sh`), jamais par un
fichier. Une session SSH initiale et le mot de passe root restent nécessaires.

## MonoOps

- Le Manager tourne sous le compte `monoops`, jamais en root, et n'est
  pas membre du groupe `docker` : il passe par `monoops-docker-proxy`, en
  lecture seule (`HOMELAB_DOCKER_PROXY_CONTAINER_ACTIONS=false`,
  `docker_actions_enabled: false`).
- Les actions privilégiées passent par des règles polkit dédiées
  (`/etc/polkit-1/rules.d/50-monoops-*.rules`) : sauvegardes,
  scan de vulnérabilités, nettoyage du journal, redémarrage et extinction.
  Un administrateur du Manager peut redémarrer ou éteindre la machine et
  sauvegarder n'importe quel fichier vers le dépôt choisi : réserver ce rôle.
- L'interface est en HTTP sur le LAN d'administration. Changer le mot de passe
  `admin` dès la première connexion et activer la double authentification.
  Ne l'exposer via Cloudflare Tunnel qu'avec Cloudflare Access ; les passkeys
  exigent un nom de domaine et HTTPS.
- La clé du coffre (`/etc/credstore.encrypted/monoops-secrets-key`)
  est liée à la machine (TPM ou clé de l'hôte) : la perdre rend illisibles les
  secrets TOTP, jetons des canaux et mots de passe des dépôts restic.
- Les archives MonoOps et le paquet Grype sont vérifiés par SHA-256
  (empreintes épinglées dans `main.yml`). La signature cosign des sommes Grype
  n'est pas vérifiée par Ansible : la vérifier lors d'un changement de version.
