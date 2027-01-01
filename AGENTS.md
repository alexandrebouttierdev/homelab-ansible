# Instructions pour les assistants IA

## Présentation du projet

Ce dépôt provisionne un serveur Debian 13 avec Ansible. Consultez
`README.md` pour les commandes, `docs/architecture.md` pour les frontières
de responsabilité, et `docs/SECURITY.md` pour les règles de sécurité.

Ansible gère l’hôte Debian, SSH, le firewall, AppArmor, Fail2ban, Docker
Engine et son filtre `DOCKER-USER`, l’installation et la mise à jour de
DeployOps (dernière release GitHub) et de sa sauvegarde, CrowdSec (détection seule),
MonoOps et, lorsqu’il est activé, le cloudflared natif. DeployOps gère les
déploiements applicatifs, leurs conteneurs, leurs bases PostgreSQL et leurs
domaines. Ne faites pas gérer ces applications ou leurs données par Ansible.
OPNsense (Suricata, Unbound) est configuré à la main ; Coolify n’est plus
utilisé et ne doit pas être réinstallé à côté de DeployOps.

## Règles impératives

- Répondez en français, sauf demande contraire. Conservez en anglais les
  noms de fichiers, variables et identifiants techniques.
- Examinez l’état réel et les fichiers concernés avant de proposer ou
  modifier une configuration. Ne déduisez pas l’état du serveur à partir
  de la documentation seule.
- Le serveur de production cible est un Fujitsu PRIMERGY TX2540 M1 avec Debian 13
  installée directement sur le matériel, en VLAN 30 (10.0.30.10). Proxmox
  n'est pas utilisé. Le Dell OptiPlex 3060 est le PC personnel et poste
  d'administration, en VLAN 20 (10.0.20.10). Le VLAN 10 reste dédié à
  l'administration des équipements réseau ; le serveur n'y possède pas
  d'adresse. Le guide réseau (`docs/network-guide.md`) est la référence.
- Ne divulguez jamais de secrets. Ne lisez ni n’imprimez le contenu du
  Vault ; utilisez `no_log: true` pour les tâches manipulant des secrets.
- Ne déployez pas de changement sur le serveur, ne redémarrez pas de
  service et ne modifiez pas SSH, UFW ou les règles Docker sans demande
  explicite de l’utilisateur.
- Avant un changement sensible, expliquez son effet, les risques de
  coupure et le retour arrière. Préservez une session SSH de secours ;
  n’activez pas le durcissement SSH sans vérification indépendante de la
  connexion par clé.
- Ne formatez pas de disque, ne déplacez pas de données et ne modifiez
  pas les chemins persistants sans vérification des dépendances et accord.
- N'ouvrez pas de ports entrants pour remplacer Cloudflare Tunnel. Seule
  exception : le mode DeployOps `lan`, explicitement choisi dans l'inventaire,
  publie HTTP/80 sur l'IPv4 LAN et limite l'accès à `admin_cidr` ; jamais de NAT
  ou de redirection depuis Internet.
- Ne touchez pas aux conteneurs applicatifs, à leurs bases PostgreSQL ou à
  leurs volumes. La seule procédure de suppression autorisée est la
  réinitialisation DeployOps explicitement confirmée, après sauvegarde
  vérifiée et validation stricte du projet et de ses volumes ; elle ne doit
  jamais utiliser `docker volume prune` ou `docker system prune`.
- N’activez pas le blocage CrowdSec (`crowdsec_firewall_bouncer_enabled`,
  `crowdsec_simulation: false`) sans demande explicite.
- N’inventez pas de variable, chemin ou commande de DeployOps : vérifiez-les
  dans son dépôt, sur la dernière release.
- Préférez les modules Ansible natifs aux commandes shell. Toute commande
  `command`/`shell` doit être en lecture seule ou clairement idempotente,
  avec `changed_when` adapté.
- Ne videz jamais une chaîne firewall partagée et ne remplacez pas les
  règles Docker/UFW existantes sans analyse de leur effet.
- Gardez la solution proportionnée à un serveur personnel ; n’ajoutez
  pas de services, dépendances ou abstractions sans bénéfice concret.

## Modifications et validation

- Respectez l’organisation existante : `playbooks/`, `roles/`,
  `inventory/`, `docs/`.
- Les valeurs propres à l’hôte vont dans `inventory/group_vars/all/main.yml`;
  les secrets vont dans Ansible Vault, jamais dans un fichier versionné
  en clair.
- Documentez en français les décisions importantes dans `docs/`.
- Après une modification, exécutez au minimum :

  ```bash
  ./scripts/static-checks.sh
  ```

- Pour une modification de privilèges, SSH, firewall ou Docker, ajoutez
  les validations ciblées nécessaires. Le mode `--check` n’est pas une
  preuve suffisante du bon fonctionnement sur l’hôte.
- Le premier provisionnement s'exécute en une commande avec
  `scripts/first-run.sh` : mot de passe du Vault (une fois), bootstrap avec le
  mot de passe root, puis `site.yml` (préflight, rôles, `verify`) avec le mot
  de passe sudo de `alex`.
