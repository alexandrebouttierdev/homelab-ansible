#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

export ANSIBLE_CONFIG="$ROOT/ansible.cfg"

# Un Vault chiffré est lu avec les variables de l'hôte : sans son mot de
# passe, chaque playbook échouerait.
VAULT_ARGS=()
VAULT_FILE="inventory/group_vars/all/vault.yml"
if [[ -f "$VAULT_FILE" ]] && head -n 1 "$VAULT_FILE" | grep -q '^\$ANSIBLE_VAULT'; then
  VAULT_ARGS=(--ask-vault-pass)
fi

echo "==> Bootstrap initial (saisir le mot de passe root)"
ansible-playbook playbooks/bootstrap.yml --ask-become-pass "${VAULT_ARGS[@]}"

echo "==> Préflight (saisir le mot de passe sudo de l'administrateur)"
ansible-playbook playbooks/preflight.yml --ask-become-pass "${VAULT_ARGS[@]}"

echo "==> Bootstrap et préflight terminés"
