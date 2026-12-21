#!/usr/bin/env bash
# Weekly input bump: update nixpkgs, nixpkgs-stable and nixpkgs-master, gate on
# every fleet host still evaluating, then commit and push flake.lock to master.
# The push itself deploys nothing (GITHUB_TOKEN pushes trigger no workflows);
# .github/workflows/fleet-bump.yml dispatches fleet-deploy.yml afterwards.
# omp comes from nixpkgs-master (`pkgs-master.omp`), so this bump is what moves
# it on office, arch and macbook.
#   DRY_RUN=1   update and evaluate only; flake.lock is restored
# Writes bumped=1|0 to $GITHUB_OUTPUT when set.
set -uo pipefail

cd "$(git rev-parse --show-toplevel)" || exit 1
DRY_RUN=${DRY_RUN:-0}
INVENTORY=tofu/fleet-deploy/hosts.json

output() { [ -n "${GITHUB_OUTPUT:-}" ] && echo "bumped=$1" >> "$GITHUB_OUTPUT"; return 0; }
die()    { git checkout -q -- flake.lock; echo "fleet-bump: $*" >&2; exit 1; }

nix flake update nixpkgs nixpkgs-stable nixpkgs-master || die "nix flake update failed"
if git diff --quiet -- flake.lock; then
  echo "inputs already current"; output 0; exit 0
fi

mapfile -t hosts < <(jq -r 'keys_unsorted[]' "$INVENTORY")
[ "${#hosts[@]}" -gt 0 ] || die "cannot read $INVENTORY"
for h in "${hosts[@]}"; do
  nix eval --raw ".#nixosConfigurations.$h.config.system.build.toplevel.drvPath" >/dev/null \
    || die "bumped lock does not evaluate for $h; bump discarded"
done

if [ "$DRY_RUN" = 1 ]; then
  git diff --stat -- flake.lock
  git checkout -q -- flake.lock
  echo "dry run: would bump"; output 0; exit 0
fi

git commit -q -m "chore(fleet): weekly input bump $(date +%Y-%m-%d)" -- flake.lock || die "git commit failed"
if ! git push -q origin HEAD:master; then
  if ! { git pull -q --rebase origin master && git push -q origin HEAD:master; }; then
    git rebase --abort >/dev/null 2>&1
    echo "fleet-bump: could not push the bump" >&2; exit 1
  fi
fi
echo "bumped and pushed $(git rev-parse --short HEAD)"
output 1
