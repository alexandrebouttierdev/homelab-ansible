# Installation de Debian 13 dans la VM de production Proxmox

Cette procédure installe Debian 13 (Trixie) dans la VM de production
hébergée sur le Fujitsu PRIMERGY TX2540 M1. Le réseau de référence est
défini dans le [guide réseau v4](network-guide.md).

Ansible ne configure pas Proxmox, OPNsense ni le TL-SG108E. Ces éléments
doivent être opérationnels avant le provisionnement de Debian.

## 0. Prérequis réseau

- OPNsense sur le Sophos SG135 Rev.3 est configuré avec les VLAN 10, 20, 30 et 40.
- Le port 2 du TL-SG108E est un trunk limité aux VLAN 10 et 30 tagués.
- Le bridge Proxmox est VLAN-aware.
- La VM Debian est connectée au VLAN 30.
- Le PC d'administration dispose de la réservation DHCP 10.0.20.10.
- OPNsense autorise 10.0.20.10 vers 10.0.30.10 en TCP/22.
- La résolution DNS Unbound fonctionne depuis les VLAN concernés.

Ne pas appliquer les changements de VLAN à distance sans accès console de
secours. Vérifier que le WAN Livebox ne chevauche pas les réseaux
10.0.10.0/24 à 10.0.40.0/24.

## 1. Créer la VM Debian dans Proxmox

Créer une VM dédiée à la production sur le Fujitsu TX2540 M1.

- OS : Debian 13 (Trixie), installation minimale.
- Réseau : bridge VLAN-aware, tag VLAN 30.
- Adresse IP : 10.0.30.10/24.
- Passerelle : 10.0.30.1.
- DNS : 10.0.30.1 (Unbound sur OPNsense).
- Nom d'hôte conseillé : debian.
- Compte administrateur : alex.
- Activer le serveur SSH ; ne pas installer d'environnement de bureau.

Les ressources CPU, RAM et stockage sont définies dans Proxmox. Le choix
initial de RAM et de vCPU doit être validé par la charge réelle des services.
Ne pas confondre l'adresse Proxmox 10.0.10.10 (VLAN 10) avec l'adresse
Debian 10.0.30.10 (VLAN 30).

## 2. Installer Debian 13

1. Télécharger l'image netinst Debian 13 depuis https://www.debian.org/CD/netinst/ et vérifier son empreinte et sa signature.
2. Démarrer la VM sur l'ISO.
3. Partitionner le disque virtuel prévu pour Debian.
4. Définir un mot de passe root temporaire pour le bootstrap initial.
5. Créer l'utilisateur alex avec un mot de passe solide.
6. Sélectionner uniquement le serveur SSH et les utilitaires nécessaires.
7. Terminer l'installation et redémarrer sur le disque virtuel.

## 3. Vérifier le réseau depuis la console de la VM

```bash
ip -br address
ip route
resolvectl status
ping -c 3 10.0.30.1
ping -c 3 deb.debian.org
```

La VM doit avoir 10.0.30.10/24, une route par défaut via 10.0.30.1 et
utiliser Unbound sur OPNsense. Si l'adresse est configurée en DHCP, créer
une réservation dans OPNsense ; sinon configurer une adresse statique selon
le gestionnaire réseau effectivement installé.

## 4. Installer et tester la clé SSH

Depuis le PC d'administration (10.0.20.10) :

```bash
ssh-keygen -t ed25519 -a 64 -f ~/.ssh/homelab_ed25519
ssh-copy-id -i ~/.ssh/homelab_ed25519.pub alex@10.0.30.10
ssh -i ~/.ssh/homelab_ed25519 -o PasswordAuthentication=no alex@10.0.30.10 'echo OK clé'
```

La dernière commande doit réussir dans une nouvelle session avant d'activer
le durcissement SSH. Garder un accès console Proxmox en secours.

## 5. Préparer le poste de contrôle Ansible

Sur le poste d'administration Ubuntu :

```bash
sudo apt update
sudo apt install -y python3-full python3-venv python3-pip
mkdir -p ~/.venvs
python3 -m venv ~/.venvs/homelab-ansible
source ~/.venvs/homelab-ansible/bin/activate
python -m pip install --upgrade pip
python -m pip install ansible-core ansible-lint yamllint
cd /chemin/vers/homelab-ansible
ansible-galaxy collection install -r requirements.yml
./scripts/static-checks.sh
```

## 6. Inventaire et variables

L'inventaire versionné cible la VM Debian : `10.0.30.10`.

| Variable | Valeur de référence | Usage |
| --- | --- | --- |
| `admin_cidr` | `10.0.20.10/32` | Autoriser uniquement le PC d'administration |
| `fail2ban_ignoreip` | `127.0.0.1/8 ::1 10.0.20.10` | Ne pas bannir le poste d'administration |
| `crowdsec_allowlist_cidrs` | `["10.0.20.10/32"]` | Protéger l'administration avant le passage en blocage |
| `deployops_public_url` | URL publique réelle | À renseigner avant le préflight |
| `deployops_lan_bind_addr` | vide par défaut | Renseigner seulement en mode LAN |

Ne pas élargir `admin_cidr` à tout le VLAN 20 : Xbox et Apple TV partagent
ce réseau avec le PC. Les règles OPNsense doivent autoriser les flux
nécessaires depuis 10.0.20.10 vers 10.0.30.10.

Créer le Vault sans commiter de secrets :

```bash
cp inventory/group_vars/all/vault.yml.example inventory/group_vars/all/vault.yml
ansible-vault encrypt inventory/group_vars/all/vault.yml
ansible-vault edit inventory/group_vars/all/vault.yml
```

Renseigner les secrets DeployOps requis et conserver la clé de chiffrement
hors du serveur dans un gestionnaire de mots de passe.

## 7. Premier provisionnement

Depuis le poste d'administration, vérifier d'abord l'accès SSH :

```bash
ansible homelab -m ping
./scripts/first-run.sh
ansible-playbook playbooks/verify.yml --ask-become-pass --ask-vault-pass
```

Le préflight doit confirmer Debian 13, l'accès root, les ports distincts,
l'espace disque et les paramètres requis. Conserver une session SSH et la
console Proxmox disponibles pendant les changements de sécurité.

## 8. Après le provisionnement

- Vérifier SSH, UFW, Fail2ban, AppArmor, Docker, DeployOps, MonoOps et CrowdSec.
- Vérifier que SSH et MonoOps ne sont accessibles que depuis 10.0.20.10.
- Vérifier que Traefik et l'API restent liés à loopback en mode tunnel.
- Vérifier que PostgreSQL et Redis ne sont pas publiés.
- Vérifier les sauvegardes DeployOps et les sauvegardes hôte.
- Garder CrowdSec en simulation pendant la période d'observation.
- Vérifier séparément les sauvegardes Proxmox de la VM.

## 9. Récupération

En cas de perte d'accès réseau, utiliser la console Proxmox pour inspecter
l'adresse, la route, SSH et UFW. Ne pas désactiver durablement le pare-feu
sans comprendre la règle fautive. Voir aussi [RECOVERY.md](RECOVERY.md).