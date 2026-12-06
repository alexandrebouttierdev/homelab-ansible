# Maintenance

## Avant toute exécution

1. ouvrir une session SSH déjà authentifiée ;
2. exécuter `playbooks/preflight.yml --ask-become-pass --ask-vault-pass` ;
3. vérifier les changements avec `--check --diff` ;
4. effectuer une sauvegarde de la configuration et des secrets nécessaires ;
5. exécuter seulement le playbook concerné.

## Mise à jour du serveur

Les mises à jour sont gérées par APT et `unattended-upgrades`. Effectuer
d’abord une mise à jour manuelle contrôlée :

```bash
sudo apt update
sudo apt full-upgrade
sudo needrestart
```

Redémarrer uniquement après confirmation de l’interruption possible.

`unattended-upgrades` applique aussi les correctifs des dépôts tiers
listés dans `unattended_upgrades_third_party_sites` : Docker
(`download.docker.com`), CrowdSec (`packagecloud.io`) et cloudflared
(`pkg.cloudflare.com`). Les paquets Docker restent sur leur version majeure
installée : en changer est une opération manuelle
([`docker.md`](docker.md#8-mise-à-jour-de-docker)). Un paquet dont un fichier
de configuration a été modifié localement et que la nouvelle version change
aussi (par exemple `/etc/crowdsec/config.yaml`) n’est pas mis à jour
automatiquement : il reste dans `apt list --upgradable`, à traiter à la main.
Journal : `/var/log/unattended-upgrades/unattended-upgrades.log`.

Après une mise à jour de Docker, vérifier `sudo iptables -S DOCKER-USER`
(filtre rejoué par `docker-user-filter.service`). Après une mise à jour de
CrowdSec :
`sudo cscli lapi status` (port `8095`) et
`ls /etc/crowdsec/acquis.d/` (aucun `setup.*.yaml`).

## Mise à jour de DeployOps et de MonoOps

Versions épinglées dans `inventory/group_vars/all/main.yml` :

- DeployOps : `deployops_version` (commit), procédure et retour arrière dans
  [`deployops.md`](deployops.md#6-mise-à-jour) ; le rôle sauvegarde avant de
  changer de version.
- MonoOps : `monoops_version` et `monoops_sha256`, voir
  [`monoops.md`](monoops.md#4-mise-à-jour-de-version).

## Mise à jour Ansible

- mettre à jour Ansible Core dans le venv du poste d’administration ;
- réinstaller les collections avec `ansible-galaxy collection install -r requirements.yml`;
- exécuter `ansible-lint` et le script de contrôles statiques ;
- tester avec `--check --diff`.

## Diagnostic

```bash
ansible homelab -m ping
ansible-playbook playbooks/preflight.yml --ask-become-pass --ask-vault-pass
ansible-playbook playbooks/verify.yml --ask-become-pass --ask-vault-pass
sudo systemctl --failed
sudo journalctl -p warning --since "1 hour ago"
```

## Idempotence

Une deuxième exécution doit produire peu ou aucune modification réelle.
Le mode check ne remplace pas les validations sur le serveur.

```bash
ansible-playbook playbooks/site.yml --check --diff --ask-become-pass
ansible-playbook playbooks/site.yml --ask-become-pass
ansible-playbook playbooks/site.yml --ask-become-pass
```

## Retour arrière

Sauvegarder les fichiers `/etc/ssh`, `/etc/ufw`, `/etc/docker`,
`/etc/crowdsec`, `/etc/cloudflared`, `/opt/deployops/.env` et les unités
systemd avant une modification sensible.
