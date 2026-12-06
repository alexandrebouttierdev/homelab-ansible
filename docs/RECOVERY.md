# Récupération

## Perte d’accès SSH

1. conserver une seconde session SSH ouverte pendant les modifications ;
2. utiliser l’accès physique ou console disponible ;
3. vérifier `/etc/ssh/sshd_config.d/00-provision-serveur.conf` ;
4. restaurer l’ancien fichier ou retirer le drop-in ;
5. valider avec `sudo sshd -t` ;
6. redémarrer SSH uniquement après validation :

```bash
sudo systemctl restart ssh
```

Ne pas désactiver SSH jusqu’au rétablissement d’un accès confirmé.

## Erreur firewall

1. conserver une session déjà ouverte ;
2. afficher `sudo ufw status verbose` ;
3. vérifier les règles Docker ;
4. désactiver UFW temporairement seulement depuis une console disponible :

```bash
sudo ufw disable
```

Puis restaurer les règles locales depuis une sauvegarde.

## Échec Ansible

1. ne pas relancer immédiatement `site.yml` ;
2. vérifier l’erreur et le dernier handler exécuté ;
3. exécuter le playbook ciblé concerné ;
4. contrôler les fichiers `/etc` modifiés ;
5. restaurer uniquement les fichiers dont l’état a été sauvegardé.

## Service arrêté

```bash
sudo systemctl status <service>
sudo journalctl -u <service> --since "1 hour ago"
sudo systemctl restart <service>
```

Ne pas modifier les applications ni leurs bases PostgreSQL avec ce dépôt :
elles sont gérées par DeployOps.

## DeployOps indisponible

```bash
cd /opt/deployops
sudo docker compose ps
sudo docker compose logs --tail 100 api worker traefik cloudflared migrate
sudo docker compose up -d --wait
```

Restauration : [`backup-restore.md`](backup-restore.md#31-deployops-automatisé).

## Accès bloqué par Fail2ban ou CrowdSec

Depuis une autre adresse ou la console :

```bash
sudo fail2ban-client set sshd unbanip <IP>
sudo cscli decisions delete --ip <IP>              # si le bouncer est actif
sudo systemctl stop crowdsec-firewall-bouncer      # retire ses règles nftables
```

Voir [`crowdsec.md`](crowdsec.md#7-retour-arrière-et-déblocage).

## Problème Docker

```bash
sudo systemctl status docker
sudo journalctl -u docker --since "1 hour ago"
sudo docker info
```

Restaurer `/etc/docker/daemon.json` depuis une sauvegarde, puis redémarrer
Docker. Vérifier ensuite `sudo iptables -S DOCKER-USER` et les conteneurs
DeployOps (`docker compose ps` dans `/opt/deployops`).

Si le filtre `DOCKER-USER` bloque un accès légitime :
`sudo /usr/local/sbin/docker-user-filter remove` (retour arrière immédiat),
puis corriger `admin_cidr` et relancer `playbooks/docker.yml`.

Si une application ne joint plus un service du LAN (refus
`HOMELAB-DOCKER-LAN` dans `sudo journalctl -k`) : ajouter sa destination à
`docker_lan_egress_allowed_cidrs`, ou en urgence passer
`docker_block_lan_egress: false`, puis relancer `playbooks/docker.yml`
([`docker.md`](docker.md#6-filtre-docker-user)).

Si une mise à jour automatique de Docker pose problème : la liste des paquets
mis à jour est dans `/var/log/unattended-upgrades/unattended-upgrades.log`.
Revenir à la version précédente
(`sudo apt install docker-ce=<version> docker-ce-cli=<version>`, versions
listées par `apt-cache policy docker-ce`), puis suspendre les mises à jour
automatiques de Docker ([`docker.md`](docker.md#8-mise-à-jour-de-docker)).

## Problème de stockage

1. vérifier les espaces disponibles et les montages ;
2. identifier l’origine de la croissance ;
3. ne pas supprimer les données applicatives ;
4. restaurer les journaux ou déplacer les données uniquement après
   vérification des chemins réels ;
5. tester DeployOps et MonoOps avant et après tout déplacement.
