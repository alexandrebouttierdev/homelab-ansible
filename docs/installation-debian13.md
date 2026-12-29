# Installation de Debian 13 dans la VM Proxmox et premier provisionnement

Cette procédure concerne la **VM Debian 13 de production** hébergée sur le
Fujitsu PRIMERGY TX2540 M1 sous Proxmox VE. Le pare-feu OPNsense reste sur le
Sophos SG135 Rev.3 dédié.

La topologie et la configuration VLAN de référence sont décrites dans le
[Guide réseau OPNsense & TL-SG108E v4](network-architecture.md).

## 1. Prérequis réseau

Avant de créer ou démarrer la VM :

- le VLAN 30 SERVEURS existe dans OPNsense ;
- le port 2 du TL-SG108E transporte les VLAN 10 et 30 tagués ;
- le bridge Proxmox est VLAN-aware ;
- l'interface de la VM est configurée avec le tag VLAN 30 ;
- la passerelle du VLAN 30 est `10.0.30.1/24` ;
- l'adresse prévue pour Debian est `10.0.30.10/24` ;
- le PC d'administration utilise une réservation `10.0.20.10` dans le VLAN 20.

Vérifier que ces adresses ne sont pas déjà utilisées. Les règles OPNsense
doivent autoriser le poste d'administration vers la VM en TCP 22, ainsi que
les flux DNS/DHCP nécessaires.

## 2. Créer la VM Debian dans Proxmox

Créer une VM dédiée à la production, avec les ressources définies dans le
plan de capacité du serveur. Le dimensionnement RAM/CPU peut être ajusté
ultérieurement dans Proxmox selon la charge observée.

- ISO : Debian 13 (Trixie) amd64, téléchargée depuis
  `https://www.debian.org/CD/netinst/`.
- Vérifier l'empreinte et la signature de l'image avant utilisation.
- Carte réseau : bridge VLAN-aware de Proxmox, modèle VirtIO, VLAN Tag 30.
- Disque système : stockage SSD Proxmox.
- Ne pas connecter la VM au VLAN 10 de gestion.
- Ne pas formater ni réutiliser les disques de données du serveur dans le
  cadre de cette procédure.

## 3. Installer Debian 13

Installation minimale recommandée :

1. Langue française, clavier français, fuseau Europe/Paris.
2. Nom d'hôte au choix (par exemple `debian-prod`), domaine local
   `home.arpa` si souhaité.
3. Créer l'utilisateur `alex` avec un mot de passe solide.
4. Le mot de passe root peut être défini pour le bootstrap initial.
5. Installer les composants minimaux et **Serveur SSH** ; ne pas installer
   d'environnement de bureau.
6. Utiliser le disque virtuel système de la VM. Ne pas sélectionner un disque
   physique du Fujitsu par erreur.

## 4. Réseau de la VM

Configurer l'adresse de la VM dans le VLAN 30 :

| Paramètre | Valeur |
| --- | --- |
| Adresse | `10.0.30.10/24` |
| Passerelle | `10.0.30.1` |
| DNS | `10.0.30.1` (Unbound sur OPNsense) |
| VLAN | 30 — SERVEURS |

Une réservation DHCP ou une adresse statique hors plage DHCP peut être
utilisée. Si l'adresse est statique, relever le vrai nom de l'interface avec
`ip -br link` avant de modifier la configuration réseau.

Contrôles depuis la console de la VM :

```bash
ip -br address
ip route
ping -c 3 10.0.30.1
ping -c 3 1.1.1.1
getent hosts deb.debian.org
```

Ne pas poursuivre tant que la passerelle et la résolution DNS ne fonctionnent
pas. En cas d'échec, vérifier le tag VLAN de la VM, le trunk du port 2, le
DHCP et les règles OPNsense.

## 5. Préparer SSH

Depuis le poste d'administration :

```bash
ssh-keygen -t ed25519 -a 64 -f ~/.ssh/homelab_ed25519
ssh-copy-id -i ~/.ssh/homelab_ed25519.pub alex@10.0.30.10
ssh -i ~/.ssh/homelab_ed25519 -o PasswordAuthentication=no alex@10.0.30.10 'echo OK clé'
```

Ne recrée pas une clé déjà existante. La dernière commande doit afficher
`OK clé`. Garder une session SSH de secours pendant le premier
provisionnement.

## 6. Préparer le poste de contrôle Ansible

Sur Ubuntu ou une autre distribution Linux avec Python 3 :

```bash
python3 -m venv ~/.venvs/homelab-ansible
source ~/.venvs/homelab-ansible/bin/activate
python -m pip install --upgrade pip
python -m pip install ansible-core ansible-lint yamllint

cd /chemin/vers/homelab-ansible
ansible-galaxy collection install -r requirements.yml
./scripts/static-checks.sh
```

Si Ansible Galaxy renvoie temporairement HTTP 503, relancer la commande
ultérieurement. Le workflow GitHub Actions réessaie désormais l'installation
des collections avant d'échouer.

## 7. Inventaire et variables

L'inventaire par défaut doit cibler la VM Debian de production :

```yaml
all:
  children:
    homelab:
      hosts:
        serveur:
          ansible_host: "10.0.30.10"
          ansible_user: "alex"
          ansible_ssh_private_key_file: "~/.ssh/homelab_ed25519"
```

Dans `inventory/group_vars/all/main.yml`, vérifier notamment :

| Variable | Valeur de référence |
| --- | --- |
| `admin_cidr` | `10.0.20.10/32` |
| `ssh_port` | `22` |
| `deployops_public_url` | URL publique réelle de DeployOps |
| `deployops_exposure` | `cloudflare-tunnel` par défaut |

`10.0.20.10/32` suppose que le PC possède effectivement cette réservation.
Si l'adresse change, adapter `admin_cidr`, `fail2ban_ignoreip` et les
règles OPNsense avant de lancer le rôle firewall. Ne pas autoriser tout le
VLAN 20 : le PC, la Xbox et l'Apple TV partagent ce VLAN.

## 8. Créer le Vault

```bash
cp inventory/group_vars/all/vault.yml.example inventory/group_vars/all/vault.yml
ansible-vault encrypt inventory/group_vars/all/vault.yml
ansible-vault edit inventory/group_vars/all/vault.yml
```

Renseigner les secrets requis par les rôles, notamment les mots de passe
PostgreSQL/Redis, la clé de chiffrement DeployOps et le token Cloudflare
Tunnel. Ne jamais commiter le Vault ni des secrets en clair.

## 9. Premier provisionnement

```bash
ansible homelab -m ping
./scripts/first-run.sh
```

Le script enchaîne le bootstrap (installation de Python/sudo et préparation
du compte) puis le playbook principal. Il peut demander le mot de passe root
puis celui de sudo et le mot de passe du Vault.

Après le provisionnement :

```bash
ansible-playbook playbooks/verify.yml --ask-become-pass --ask-vault-pass
```

Vérifier les services, le filtre Docker, DeployOps, MonoOps et CrowdSec. Un
second passage de `playbooks/site.yml` doit être idempotent.

## 10. Précautions de production

- Garder une session SSH ouverte pendant les changements de firewall et SSH.
- Vérifier l'accès par clé depuis une deuxième session avant de fermer la
  session initiale.
- CrowdSec est en simulation/détection seule par défaut ; ne pas activer le
  bouncer avant validation de l'allowlist.
- Suricata est configuré séparément sur OPNsense et doit commencer en IDS.
- Ne pas supprimer de volumes Docker, de bases PostgreSQL ou de données
  DeployOps/MonoOps pour résoudre un problème de provisionnement.
- Ansible ne partitionne, ne formate et ne déplace aucun disque du Fujitsu.
