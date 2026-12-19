#!/usr/bin/env bash
# Run only on the owner's own computer, never in GitHub Actions or Codespaces.
set +x
set -euo pipefail
umask 077

repo='claralimasilva/miaugic'
env_name='miaugic-private-beta'
alias='miaugic-beta'
directory="$HOME/.local/share/miaugic/assinatura"
key="$directory/miaugic-private-beta.p12"

for command in gh keytool base64 sha256sum; do
  command -v "$command" >/dev/null || { echo "Instale $command primeiro." >&2; exit 1; }
done
[[ -t 0 ]] || { echo 'Abra um terminal interativo no seu computador.' >&2; exit 1; }
[[ "$(gh api "repos/$repo" --jq '.private and .permissions.admin')" == true ]]
[[ "$(gh api "repos/$repo/environments/$env_name" --jq '.deployment_branch_policy.custom_branch_policies')" == true ]]
rules="$(gh api "repos/$repo/environments/$env_name/deployment-branch-policies" \
  --jq '[.branch_policies[] | [.type,.name]] == [["branch","main"]]')"
[[ "$rules" == true ]] || { echo 'O ambiente precisa aceitar só a branch main.' >&2; exit 1; }

existing="$(gh variable list -R "$repo" -e "$env_name" --json name,value \
  --jq '.[] | select(.name == "MIAUGIC_BETA_CERT_SHA256") | .value')"
if [[ -n "$existing" ]]; then
  echo 'Já existe uma assinatura configurada. Nada foi alterado.'
  exit 0
fi
saved_secrets="$(gh secret list -R "$repo" -e "$env_name" --json name --jq '.[].name')"
if [[ -n "$saved_secrets" && ! -f "$key" ]]; then
  echo 'Há segredos no GitHub, mas a chave local não foi encontrada. Nada foi alterado.' >&2
  exit 1
fi

mkdir -p "$directory"
[[ ! -L "$key" ]] || { echo 'A chave não pode ser um link simbólico.' >&2; exit 1; }
printf 'Arquivo da chave: %s\n' "$key"
printf 'Use uma senha longa e guarde-a no seu gerenciador de senhas.\n'
read -rs -p 'Senha do keystore: ' MIAUGIC_SETUP_PASS
printf '\n'
(( ${#MIAUGIC_SETUP_PASS} >= 16 )) || { echo 'A senha precisa ter pelo menos 16 caracteres.' >&2; exit 1; }
export MIAUGIC_SETUP_PASS
trap 'unset MIAUGIC_SETUP_PASS confirm' EXIT

if [[ ! -f "$key" ]]; then
  read -rs -p 'Repita a senha: ' confirm
  printf '\n'
  [[ "$MIAUGIC_SETUP_PASS" == "$confirm" ]] || { echo 'As senhas não coincidem.' >&2; exit 1; }
  unset confirm
  keytool -genkeypair -storetype PKCS12 -keystore "$key" \
    -alias "$alias" -storepass:env MIAUGIC_SETUP_PASS -keypass:env MIAUGIC_SETUP_PASS \
    -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=Miaugic Private Beta'
fi
fingerprint="$(keytool -exportcert -keystore "$key" -alias "$alias" \
  -storepass:env MIAUGIC_SETUP_PASS | sha256sum | cut -d' ' -f1)"
[[ "$fingerprint" =~ ^[a-f0-9]{64}$ ]]
base64 -w0 "$key" | gh secret set MIAUGIC_BETA_KEYSTORE_BASE64 -e "$env_name" -R "$repo"
printf '%s' "$MIAUGIC_SETUP_PASS" | gh secret set MIAUGIC_BETA_KEYSTORE_PASSWORD -e "$env_name" -R "$repo"
printf '%s' "$alias" | gh secret set MIAUGIC_BETA_KEY_ALIAS -e "$env_name" -R "$repo"
printf '%s' "$MIAUGIC_SETUP_PASS" | gh secret set MIAUGIC_BETA_KEY_PASSWORD -e "$env_name" -R "$repo"
gh variable set MIAUGIC_BETA_CERT_SHA256 -e "$env_name" -R "$repo" --body "$fingerprint"
gh secret list -R "$repo" -e "$env_name"
printf '\nAssinatura configurada. Guarde uma cópia offline de %s.\n' "$key"
