# Installation de Debian 13 minimale et premier provisionnement

Procédure complète pour réinstaller le Dell OptiPlex 3060, de la clé USB au
serveur validé. Les étapes 1 à 4 sont **manuelles** : Ansible ne peut ni
installer Debian, ni configurer le premier accès réseau, ni créer le premier
compte joignable.

Avant de commencer : sauvegardes de l’ancien système faites **et vérifiées**
([`backup-restore.md`](backup-restore.md), section 1), et banc de test
VirtualBox validé ([`security-testing.md`](security-testing.md)).

---

## 0. Réseau : OPNsense d’abord

1. OPNsense (Sophos SG 135) en place, WAN derrière la Livebox (DMZ de la
   Livebox vers l’adresse WAN d’OPNsense).
2. LAN d’OPNsense sur un sous-réseau **différent** de `192.168.1.0/24`
   (réseau de la Livebox), par exemple `192.168.10.0/24`.
3. Unbound actif ([`unbound-opnsense.md`](unbound-opnsense.md)) ; Suricata en
   mode IDS ([`suricata-opnsense.md`](suricata-opnsense.md)).
4. Choisir l’adresse fixe du Dell, par exemple `192.168.10.17`, et noter
   l’adresse du poste d’administration.

## 1. BIOS du Dell

- **SATA Operation : AHCI** (le mode « RAID On » peut masquer le SSD NVMe à
  l’installateur Linux).
- Secure Boot : peut rester actif (Debian démarre avec `shim` signé).
- **AC Recovery : Power On** (redémarrage après coupure de courant), Deep
  Sleep et Wake-on-LAN selon le besoin ; pas de mise en veille.
- Démarrage USB autorisé pour l’installation.

## 2. Installation de Debian 13

1. Télécharger l’image `debian-13.x.y-amd64-netinst.iso` depuis
   `https://www.debian.org/CD/netinst/`, vérifier `SHA512SUMS` et sa signature,
   puis l’écrire sur une clé USB.
2. Installation classique (pas graphique obligatoire) :
   - langue français, clavier français, fuseau Europe/Paris ;
   - nom d’hôte au choix (exemple `optiplex`), domaine vide ou local ;
   - **mot de passe root défini** (utilisé une seule fois par le bootstrap
     Ansible, via `su`) ;
   - utilisateur **`alex`** avec un mot de passe solide (mot de passe sudo
     ensuite) ;
   - partitionnement : « assisté, utiliser **le disque NVMe entier** »
     (avec ou sans LVM). **Ne pas toucher au HDD 1 To** : Ansible ne formate
     aucun disque et le HDD se prépare à la main plus tard.
3. Sélection des logiciels : décocher l’environnement de bureau et
   « utilitaires usuels du système » ; cocher **uniquement « serveur SSH »**.
   Une Debian minimale sans `python3` ni `sudo` est le cas prévu : le
   bootstrap les installe.
4. Redémarrer sur le disque.

## 3. Réseau du Dell

Deux options ; la première évite de toucher au fichier réseau du serveur.

**Option A (recommandée) — bail DHCP statique dans OPNsense** : Services →
DHCPv4 → LAN → ajouter un mappage statique pour l’adresse MAC du Dell
(`ip -br link` sur la console) vers `192.168.10.17`. Puis sur le Dell :
`systemctl restart networking` ou redémarrer.

**Option B — adresse statique sur Debian** (`/etc/network/interfaces`,
ifupdown, utilisé par l’installateur) :

```text
auto enp1s0
iface enp1s0 inet static
    address 192.168.10.17/24
    gateway 192.168.10.1
    dns-nameservers 192.168.10.1
```

(nom d’interface à relever avec `ip -br link` ; `dns-nameservers` nécessite
`resolvconf`, sinon écrire `nameserver 192.168.10.1` dans
`/etc/resolv.conf`). Appliquer **depuis la console physique**, pas en SSH.

Contrôles sur la console : `ip -br address`, `ip route`, `ping -c3 deb.debian.org`.

## 4. SSH et clé de l’administrateur

Depuis le poste d’administration :

```bash
ssh-keygen -t ed25519 -a 64 -f ~/.ssh/homelab_ed25519      # si la clé n'existe pas
ssh-keygen -R 192.168.10.17                                # ancienne empreinte du serveur
ssh-copy-id -i ~/.ssh/homelab_ed25519.pub alex@192.168.10.17
ssh -i ~/.ssh/homelab_ed25519 -o PasswordAuthentication=no alex@192.168.10.17 'echo OK clé'
```

La dernière commande **doit** afficher `OK clé` : c’est la vérification
indépendante de la connexion par clé, préalable au durcissement SSH
(`ssh_hardening_enabled: true` désactive l’authentification par mot de passe).

## 5. Poste de contrôle Ansible

```bash
python3 -m venv ~/.venvs/homelab-ansible
source ~/.venvs/homelab-ansible/bin/activate
python -m pip install ansible-core ansible-lint yamllint
cd /chemin/vers/homelab-ansible
ansible-galaxy collection install -r requirements.yml
./scripts/static-checks.sh
```

## 6. Inventaire et Vault

`inventory/hosts.yml` : `ansible_host: "192.168.10.17"`.

`inventory/group_vars/all/main.yml` (valeurs à adapter) :

| Variable | Exemple | Pourquoi |
| --- | --- | --- |
| `admin_cidr` | `192.168.10.0/24` | SSH et MonoOps autorisés ; **le rôle firewall refuse d’activer UFW si la session d’Ansible n’en vient pas** |
| `fail2ban_ignoreip` | `127.0.0.1/8 ::1 192.168.10.20` | facultatif : ne jamais bannir le poste d’administration |
| `crowdsec_allowlist_cidrs` | `["192.168.10.20/32"]` | requis avant tout passage de CrowdSec en blocage |
| `deployops_public_url` | `https://deploy.mondomaine.fr` | nom publié dans le tunnel |

Vault :

```bash
cp inventory/group_vars/all/vault.yml.example inventory/group_vars/all/vault.yml
ansible-vault encrypt inventory/group_vars/all/vault.yml
ansible-vault edit inventory/group_vars/all/vault.yml
```

Renseigner `deployops_cloudflare_tunnel_token` (tunnel créé selon
[`deployops.md`](deployops.md#2-préparer-cloudflare-manuel)),
`deployops_postgres_password`, `deployops_redis_password`
(`openssl rand -hex 24`), `deployops_encryption_key`
(`openssl rand -base64 32`, ou la clé d’origine pour restaurer une
sauvegarde DeployOps). Copier la clé dans le gestionnaire de mots de passe.

## 7. Provisionnement

Garder **une session SSH ouverte** sur le Dell pendant toute la suite.

```bash
./scripts/first-run.sh
#   mot de passe du Vault (une seule fois), puis :
#   1. bootstrap (BECOME password : root)  → python3, sudo, alex dans « sudo »
#   2. site.yml (BECOME password : alex)   → préflight, tous les rôles, verify
```

Le préflight s’arrête avant toute modification si `deployops_public_url` ou un
secret du Vault a gardé sa valeur d’exemple. Après un arrêt, corriger puis
relancer le script.

Ordre des rôles : base, compte, AppArmor, SSH, UFW, Fail2ban, sysctl, swap,
Docker (+ filtre `DOCKER-USER`), DeployOps, MonoOps, CrowdSec, cloudflared
natif (désactivé), vérifications. Le premier build de DeployOps prend
plusieurs minutes.

Après le durcissement SSH, ouvrir une **nouvelle** session depuis le poste
d’administration avant de fermer l’ancienne.

## 8. Après le provisionnement

1. Relancer `playbooks/site.yml` : le second passage doit indiquer
   `changed=0`.
2. Créer l’administrateur DeployOps et vérifier le tunnel
   ([`deployops.md`](deployops.md#4-installation)).
3. MonoOps : `http://192.168.10.17:9090`, changer le mot de passe `admin`,
   activer TOTP ([`monoops.md`](monoops.md#2-première-connexion)).
4. Restaurer les applications et leurs données
   ([`backup-restore.md`](backup-restore.md#2-après-la-réinstallation)).
5. Redémarrer le Dell (`sudo systemctl reboot`) puis
   `ansible-playbook playbooks/verify.yml --ask-become-pass --ask-vault-pass` :
   services actifs, filtre `DOCKER-USER`, DeployOps, MonoOps, CrowdSec.
6. Démarrer la période d’observation de CrowdSec ([`crowdsec.md`](crowdsec.md#5-exploitation)).

## 9. En cas de problème

- Perte d’accès SSH : console physique, puis [`RECOVERY.md`](RECOVERY.md).
- Le rôle firewall s’arrête sur « hors de admin_cidr » : corriger
  `admin_cidr`, rien n’a été modifié dans UFW.
- Le préflight refuse les ports : `deployops_api_port`, `monoops_port` et
  `crowdsec_lapi_port` doivent être distincts.
