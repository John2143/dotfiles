# omp-secret <mount>/<key-path> <field>
#
# Read one KV v2 field from OpenBao and print it, bare, on stdout. Written for
# omp's command-resolved secrets, which run a value starting with `!` as a
# shell command, trim stdout, and treat a non-zero exit as "no value":
#
#   providers:
#     deepseek:
#       apiKey: "!$HOME/.local/bin/omp-secret agents/deepseek value || sed -n 's/^DEEPSEEK_API_KEY=//p' /run/agenix/llm-runtime-keys"
#   mcpServers:
#     github:
#       env: { GITHUB_PERSONAL_ACCESS_TOKEN: "!$HOME/.local/bin/omp-secret agents/github value" }
#
# Path layout: `agents/foo` is the KV v2 mount `agents` and key `foo`; the script
# splits on the first slash and reads /v1/agents/data/foo. Fields are stored as
# a single `value`, so the usual call is `omp-secret agents/deepseek value`.
#
# Authentication is AppRole with a cached token: this identity is read-only
# (policy `agent-read`: read on agents/data/*, read+list on agents/metadata/*),
# so it cannot write, and it cannot see any other mount.
#
# It deliberately never shells out to `bao`. The bao CLI resolves its token
# helper from the passwd home rather than $HOME and persists whatever BAO_TOKEN
# holds into ~/.vault-token, so one export of a throwaway token clobbers the
# user's real one. curl + jq keeps that impossible.
#
# Kept under omp's 10 s command budget: 3 s connect / 8 s per request
# (packages/coding-agent/src/config/resolve-config-value.ts).
#
# Overrides: OMP_SECRET_ADDR, OMP_SECRET_CRED, OMP_SECRET_CACHE.
#
# OMP_SECRET_ADDR, not BAO_ADDR: BAO_ADDR is commonly exported in a shell for
# the bao CLI and may point at a different cluster (nonprod, a dev server), so
# inheriting it would silently read the wrong vault.

[ $# -eq 2 ] || { echo "usage: omp-secret <mount>/<key-path> <field>" >&2; exit 2; }
keypath=$1 field=$2
addr=${OMP_SECRET_ADDR:-https://openbao.ts.2143.me}

cred=${OMP_SECRET_CRED:-$HOME/.config/omp/openbao-approle}
cache=${OMP_SECRET_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/omp-secret}
[ -r "$cred" ] || { echo "omp-secret: no credential file at $cred" >&2; exit 1; }
mkdir -p "$cache"; chmod 700 "$cache"

role_id='' secret_id=''
while IFS='=' read -r k v; do
  case $k in role_id) role_id=$v ;; secret_id) secret_id=$v ;; esac
done <"$cred"

# Re-login when under five minutes of token remain, so a cached token inside a
# long-lived omp process is always replaced before it can expire mid-request.
token='' expiry=0
if [ -s "$cache/token" ]; then read -r token expiry <"$cache/token" || true; fi
now=$(date +%s)

if [ -z "${token:-}" ] || [ "$now" -ge $((expiry - 300)) ]; then
  [ -n "$role_id" ] && [ -n "$secret_id" ] || { echo "omp-secret: credential file is incomplete" >&2; exit 1; }
  # The login body goes in on stdin: a secret_id in argv is visible in `ps`.
  resp=$(jq -n --arg r "$role_id" --arg s "$secret_id" '{role_id:$r,secret_id:$s}' |
    curl -sS --max-time 8 --connect-timeout 3 -X POST -H 'Content-Type: application/json' \
      --data @- "$addr/v1/auth/approle/login") ||
    { echo "omp-secret: approle login request failed" >&2; exit 1; }
  token=$(printf '%s' "$resp" | jq -r '.auth.client_token // empty' 2>/dev/null)
  ttl=$(printf '%s' "$resp" | jq -r '.auth.lease_duration // empty' 2>/dev/null)
  [ -n "${token:-}" ] && [ -n "${ttl:-}" ] || { echo "omp-secret: approle login returned no token" >&2; exit 1; }
  umask 077
  printf '%s %s\n' "$token" $((now + ttl)) >"$cache/token.tmp"
  mv "$cache/token.tmp" "$cache/token"
fi

mount=${keypath%%/*} rest=${keypath#*/}
resp=$(curl -sS --max-time 8 --connect-timeout 3 -H "X-Vault-Token: $token" \
  "$addr/v1/$mount/data/$rest") ||
  { echo "omp-secret: read request failed" >&2; exit 1; }

value=$(printf '%s' "$resp" | jq -r --arg f "$field" '.data.data[$f] // empty' 2>/dev/null)
[ -n "$value" ] || { echo "omp-secret: no field '$field' at $keypath" >&2; exit 1; }
printf '%s\n' "$value"
