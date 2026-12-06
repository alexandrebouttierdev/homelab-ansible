#!/usr/bin/env bash
# Premier provisionnement d'une Debian 13 neuve, en une commande :
#   1. bootstrap.yml (mot de passe root) : python3, sudo, alex dans « sudo » ;
#   2. site.yml (mot de passe sudo d'alex) : préflight, tous les rôles,
#      vérifications finales (rôle verify).
# Prérequis : inventaire adapté, clé SSH installée et testée, Vault rempli et
# chiffré (docs/installation-debian13.md). Le préflight s'arrête avant toute
# modification si une valeur manque. Relançable après un arrêt.
# Les options sont transmises aux deux playbooks (ex. -i <inventaire de test>).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

export ANSIBLE_CONFIG="$ROOT/ansible.cfg"

# Mot de passe du Vault saisi une seule fois, transmis aux deux playbooks par
# une variable d'environnement : il n'est jamais écrit sur disque.
read -rsp "Mot de passe du Vault : " HOMELAB_VAULT_PASSWORD
echo
export HOMELAB_VAULT_PASSWORD
VAULT_ARGS=(--vault-password-file "$ROOT/scripts/vault-password-env.sh")

echo "==> 1/2 Bootstrap (BECOME password : mot de passe root)"
ansible-playbook playbooks/bootstrap.yml --ask-become-pass "${VAULT_ARGS[@]}" "$@"

echo "==> 2/2 Provisionnement complet (BECOME password : mot de passe sudo d'alex)"
ansible-playbook playbooks/site.yml --ask-become-pass "${VAULT_ARGS[@]}" "$@"

echo "==> Provisionnement terminé. Suite : docs/installation-debian13.md, section 8."
