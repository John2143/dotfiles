#!/usr/bin/env bash
# CI only (build-frigate-genai.yml): reads one OpenBao KV key with the job's OIDC token and writes its
# data, as JSON, to <out> (mode 0600). Every line of every value is masked in the job log
# before anything can print it. On Forgejo Actions (git.2143.me, FORGEJO_SERVER_URL set) it
# logs in at auth mount jwt-forgejo, elsewhere at jwt-github; roles and claim bindings are in
# 2143-Labs/argo scripts/bao-forgejo-ci.sh (dotfiles-ci-registry, dotfiles-ci-argo), audience
# https://openbao.ts.2143.me. The job needs `enable-openid-connect: true` on Forgejo
# (`permissions: id-token: write` on GitHub), and jq and curl on PATH.
# Usage: scripts/ci-openbao-read.sh <role> <key under the consumers mount> <out>
set -euo pipefail
role=$1 key=$2 out=$3
BAO_ADDR=${BAO_ADDR:-https://openbao.ts.2143.me}
mount=jwt-github
[ -n "${FORGEJO_SERVER_URL:-}" ] && mount=jwt-forgejo

jwt=$(curl -fsS -H "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
  "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=https%3A%2F%2Fopenbao.ts.2143.me" | jq -r .value)
echo "::add-mask::$jwt"
token=$(jq -n --arg role "$role" --arg jwt "$jwt" '{role: $role, jwt: $jwt}' \
  | curl -fsS -X POST --data @- "$BAO_ADDR/v1/auth/$mount/login" | jq -r .auth.client_token)
echo "::add-mask::$token"
umask 077
curl -fsS -H "X-Vault-Token: $token" "$BAO_ADDR/v1/consumers/data/$key" | jq -c .data.data > "$out"
jq -r '.[] | strings | split("\n")[] | select(length > 0) | "::add-mask::" + .' "$out"
