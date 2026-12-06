#!/bin/sh
# Fournit à Ansible le mot de passe du Vault saisi par scripts/first-run.sh
# (variable HOMELAB_VAULT_PASSWORD), sans l'écrire sur disque. Ailleurs,
# utiliser --ask-vault-pass.
if [ -z "${HOMELAB_VAULT_PASSWORD:-}" ]; then
  echo "HOMELAB_VAULT_PASSWORD vide : lancer scripts/first-run.sh ou utiliser --ask-vault-pass." >&2
  exit 1
fi
printf '%s\n' "$HOMELAB_VAULT_PASSWORD"
