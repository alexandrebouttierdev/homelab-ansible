# Exploitation courante

## État général

```bash
uptime
free -h
df -h
df -i
sudo systemctl --failed
sudo journalctl -p warning --since "24 hours ago"
```

## SSH

```bash
sudo sshd -t
sudo systemctl status ssh
sudo ss -ltnp | grep ':22 '
```

## Pare-feu

```bash
sudo ufw status verbose
sudo iptables -S DOCKER-USER          # saut vers HOMELAB-DOCKER-USER
sudo iptables -S HOMELAB-DOCKER-USER
sudo fail2ban-client status sshd
sudo ss -ltnp
```

Ne pas conclure que le serveur est fermé sans vérifier les règles
Docker et les filtres extérieurs à Debian.

## Docker

```bash
sudo docker info
sudo docker ps
sudo docker network ls
sudo docker stats --no-stream
```

Les applications sont gérées par DeployOps. Ne pas modifier leurs
conteneurs depuis ce dépôt.

## DeployOps

```bash
sudo docker compose --project-directory /opt/deployops ps
curl -fsS http://127.0.0.1:8080/ready
systemctl list-timers deployops-backup.timer
ls -l /var/backups/deployops
```

Voir [`deployops.md`](deployops.md).

## CrowdSec (détection)

```bash
sudo cscli lapi status
sudo cscli metrics show acquisition
sudo cscli alerts list
sudo cscli decisions list      # vide tant que le blocage n'est pas activé
```

Voir [`crowdsec.md`](crowdsec.md).

## Stockage

Vérifier le NVMe et le HDD séparément :

```bash
lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS
df -hT
sudo du -xh --max-depth=1 /var/lib/docker 2>/dev/null
sudo du -xh --max-depth=1 /srv/homelab-data 2>/dev/null
```

Ne pas monter, partitionner ou déplacer `/srv/homelab-data` avec
Ansible tant que les dépendances réelles n’ont pas été vérifiées.

## Supervision

```bash
sudo systemctl status monoops.service monoops-docker-proxy.socket
journalctl -u monoops -n 20     # version démarrée, clé du coffre chargée
journalctl -u monoops-vulnscan -n 20    # dernier scan Grype
sudo systemctl status cloudflared-homelab.service
```
