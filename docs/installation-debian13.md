# Installation de Debian 13 sur le Fujitsu TX2540 M1

Cette procédure installe Debian 13 (Trixie) directement sur le **Fujitsu
PRIMERGY TX2540 M1**, sans Proxmox ni virtualisation. Le réseau de référence
est défini dans le [guide réseau](network-guide.md).

Ansible ne configure pas OPNsense ni le TL-SG108E. Le réseau doit être
opérationnel avant le premier provisionnement.

## 0. Prérequis matériels et réseau

Matériel connu :

- Fujitsu PRIMERGY TX2540 M1 ;
- Xeon E5-2420 v2 et 32 Go de mémoire ECC ;
- trois disques SAS de 300 Go ;
- un SSD de 256 Go ;
- contrôleur RAID SAS 6G avec cache de 1 Go.

**Le disque système, le niveau RAID et le partitionnement ne sont pas
définis par ce guide.** Identifier précisément les disques physiques et le
volume logique présenté par le contrôleur avant l'installation. Ne pas
initialiser, formater ou écraser les disques contenant des données. Si leur
contenu n'est pas connu, arrêter l'installation et faire un inventaire.

Prérequis réseau :

- OPNsense sur le Sophos SG135 Rev.3 possède les VLAN 10, 20, 30 et 40 ;
- le port 2 du TL-SG108E est en access VLAN 30, non tagué, PVID 30 ;
- le port 1 du switch transporte les VLAN 10, 20, 30 et 40 tagués ;
- le PC d'administration utilise la réservation 10.0.20.10 dans le VLAN 20 ;
- OPNsense autorise 10.0.20.10 vers 10.0.30.10 en TCP/22 ;
- la passerelle et le DNS Unbound du VLAN 30 sont disponibles.

Ne pas modifier les VLAN à distance sans accès console de secours. Vérifier
que le LAN de la Livebox ne chevauche pas les réseaux 10.0.10.0/24 à
10.0.40.0/24.

## 1. Préparer le support d'installation

1. Télécharger l'image netinst Debian 13 amd64 depuis
   https://www.debian.org/CD/netinst/.
2. Vérifier l'empreinte et la signature selon la documentation Debian.
3. Préparer une clé USB d'installation.
4. Brancher écran et clavier ou prévoir un accès console distant fiable.
5. Démarrer le Fujitsu sur la clé USB.

## 2. Installer Debian 13

Pendant l'installation :

1. Choisir la langue française, le clavier français et le fuseau
   Europe/Paris.
2. Définir le nom d'hôte, par exemple debian.
3. Configurer le réseau en DHCP temporaire ou statiquement selon l'état
   d'OPNsense ; l'adresse finale sera 10.0.30.10/24.
4. Créer l'utilisateur alex avec un mot de passe solide.
5. Définir un mot de passe root pour le bootstrap initial.
6. Sélectionner uniquement les composants minimaux et Serveur SSH ;
   ne pas installer d'environnement de bureau.
7. À l'étape du partitionnement, sélectionner uniquement le volume système
   préalablement identifié. Ne pas accepter une proposition qui effacerait
   un disque de données ou un volume RAID non vérifié.
8. Terminer l'installation, retirer le support et redémarrer.

Si le contrôleur RAID présente un volume logique, vérifier sa composition
depuis l'outil du contrôleur avant de choisir ce volume comme cible. Ne pas
changer le mode du contrôleur ni créer/supprimer un volume RAID sans avoir
défini et validé le plan de stockage.

## 3. Configurer le réseau Debian

Le port 2 du switch présente le VLAN 30 non tagué. Debian n'a donc pas
besoin de créer une interface VLAN 802.1Q : configurer directement
l'interface Ethernet physique.

| Paramètre | Valeur |
| --- | --- |
| Adresse | 10.0.30.10/24 |
| Passerelle | 10.0.30.1 |
| DNS | 10.0.30.1 (Unbound sur OPNsense) |
| VLAN | 30 — SERVEURS, non tagué sur le port 2 |

Identifier le vrai nom de l'interface avant de modifier sa configuration :

```bash
ip -br link
ip -br address
ip route
```

Si l'adresse est fournie par DHCP, créer une réservation OPNsense pour
10.0.30.10. Si elle est statique, utiliser le gestionnaire réseau
effectivement installé et conserver une seule route par défaut via
10.0.30.1.

Contrôles depuis la console :

```bash
ip -br address
ip route
ping -c 3 10.0.30.1
ping -c 3 1.1.1.1
getent hosts deb.debian.org
```

Ne pas poursuivre tant que la passerelle et la résolution DNS ne fonctionnent
pas. Vérifier le PVID du port 2, le DHCP et les règles OPNsense en cas d'échec.

## 4. Préparer SSH

Depuis le PC d'administration (10.0.20.10) :

```bash
ssh-keygen -t ed25519 -a 64 -f ~/.ssh/homelab_ed25519
ssh-copy-id -i ~/.ssh/homelab_ed25519.pub alex@10.0.30.10
ssh -i ~/.ssh/homelab_ed25519 -o PasswordAuthentication=no alex@10.0.30.10 'echo OK clé'
```

Ne recrée pas une clé déjà existante. La dernière commande doit afficher
OK clé dans une nouvelle session. Garder un accès console local pendant
le premier provisionnement et les changements SSH/firewall.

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

## 6. Vérifier l'inventaire et les variables

L'inventaire versionné doit cibler le serveur Debian natif :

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

Valeurs réseau de référence :

| Variable | Valeur | Usage |
| --- | --- | --- |
| admin_cidr | 10.0.20.10/32 | PC d'administration uniquement |
| fail2ban_ignoreip | 127.0.0.1/8 ::1 10.0.20.10 | Ne pas bannir le poste admin |
| crowdsec_allowlist_cidrs | ["10.0.20.10/32"] | Allowlist avant éventuel blocage |
| deployops_public_url | URL publique réelle | À renseigner avant le préflight |
| deployops_lan_bind_addr | vide par défaut | À renseigner seulement en mode LAN |

Ne pas élargir admin_cidr à tout le VLAN 20 : Xbox et Apple TV partagent
ce réseau. Le serveur Debian n'a pas d'adresse dans le VLAN 10.

Créer le Vault sans commiter de secrets :

```bash
cp inventory/group_vars/all/vault.yml.example inventory/group_vars/all/vault.yml
ansible-vault encrypt inventory/group_vars/all/vault.yml
ansible-vault edit inventory/group_vars/all/vault.yml
```

## 7. Premier provisionnement

Depuis le PC d'administration :

```bash
ansible homelab -m ping
./scripts/first-run.sh
ansible-playbook playbooks/verify.yml --ask-become-pass --ask-vault-pass
```

Le script demande le mot de passe du Vault puis enchaîne le bootstrap
(installation de Python/sudo et préparation du compte) et le playbook
principal (préflight, rôles, vérifications). Il peut demander le mot de passe
root puis celui de sudo de alex.

Après le durcissement SSH, ouvrir une deuxième session depuis le PC
d'administration avant de fermer la session initiale. Vérifier les services,
le filtre Docker, DeployOps, MonoOps et CrowdSec. Un second passage du
playbook principal doit être idempotent.

## 8. Précautions d'exploitation

- Garder un accès console local pendant les changements de réseau, SSH et
  firewall.
- Ne pas attribuer 10.0.10.10 au serveur : cette adresse était réservée
  à l'ancien hôte Proxmox.
- Le serveur utilise uniquement 10.0.30.10/24 dans le VLAN 30.
- CrowdSec reste en simulation/détection seule par défaut ; ne pas activer
  le bouncer sans validation et demande explicite.
- Suricata est configuré séparément sur OPNsense et doit commencer en IDS.
- Ne pas supprimer de volumes Docker, de bases PostgreSQL ou de données
  DeployOps/MonoOps pour résoudre un problème de provisionnement.
- Ansible ne partitionne, ne formate et ne déplace aucun disque du Fujitsu.
- Prévoir des sauvegardes hors serveur et tester régulièrement leur restauration.
