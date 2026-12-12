# omp runs the fork, and its named secrets live in OpenBao

`omp` on `office`, `arch` and `macbook` is built from the `John2143/oh-my-pi`
fork (`john`), not from `pkgs.omp`. The released build has no `secrets.backend`
setting and none of the NixOS portability fixes, so the point of the pin is that
named `@s:` secrets come from the `agents/` OpenBao mount instead of each host's
`agent.db`, and pasting a secret while an ask dialog is open no longer hangs the
TUI (fixed in the fork's `73e86d6100`). It also carries the `@agent:` (agent
definitions) and `@tmux:` (pane reads through the exec-tier `tmux://` scheme)
mention scopes.

## What is pinned, and where

- **Flake input** — `oh-my-pi` → `github:John2143/oh-my-pi/john`, in `flake.nix`;
  `flake.lock` pins the exact revision.
- **Wrappers** — `nixos/shared-cli-configuration.nix` (office, arch) and
  `nixos/home-macbook.nix` unwrap `inputs.oh-my-pi.packages.<system>.omp`
  instead of `pkgs.omp`, keeping the credential-gate and the Anthropic OAuth pin.
- **Backend** — `nixos/modules/omp-config.nix` sets `secrets: backend: openbao`.
  Switch it back to `local` to keep secrets in `agent.db` on that host.

## The branch moves; your hosts do not

`john` is the fork's **default branch**. It is kept current by **merging**
`upstream/main` into it (a merge commit, then a fast-forward push; resolve
conflicts in the merge), and it is **never force-pushed**. Fork changes land as
PRs into `john`; John2143/oh-my-pi#13 was the first upstream merge under
this rule.

`.github/workflows/fork-sync.yml` predates that rule: a daily 05:17 UTC run
rebases `john` onto upstream's newest *green* commit and force-pushes when its
gate passes, which would flatten the merge commits. Until it is disabled or
rewritten to merge (board card #826), it stays harmless only while its rebase
fails on conflicts. Only the default branch's schedules run, which is why it
cannot live on a side branch.

None of this updates any machine. `flake.lock` pins a revision, so a new `john`
reaches a host only when the lock moves:

```bash
cd ~/dotfiles
nix flake update oh-my-pi
sudo --preserve-env=SSH_AUTH_SOCK nixos-rebuild switch --flake .#office
```

Expect an `omp-<version>` rebuild per host on a new revision (the native
addon is compiled from source: ~15 min cold, or a substitution if the path is
already in `attic`). The binary's version follows upstream's (19.5.1 as of
2026-12-12).

## Two things that will bite

- **`sudo` drops your SSH agent.** The `rots4` input is a *private* SSH repo, so
  `sudo nixos-rebuild ...` without `--preserve-env=SSH_AUTH_SOCK` dies with
  `Failed to fetch git repository 'ssh://git@github.com/2143-Labs/rots4'` and
  `Permission denied (publickey)`. Nothing is wrong with the config — root simply
  has no way to authenticate. This applies to every host, not just omp.
- **`big.local` cannot resolve DNS.** Nix offloads builds there by default, and
  every derivation that fetches anything then fails with `DNSResolveFailed`. Until
  that host's resolver is fixed, build network-needing paths locally with
  `--builders ""`. Fixed-output derivations are the common case (every npm tarball
  in `nix/bun.nix` is one).

## `nix/bun.nix` is generated — never hand-edit it

It is bun2nix's snapshot of `bun.lock`, and it is what the package fetches at
build time. When upstream moves `bun.lock` and the snapshot lags, `bun install`
reaches for the registry *inside the build*, where the sandbox has no network —
the build fails with DNS errors rather than compiling. Regenerate:

```bash
nix develop -c bun2nix -l bun.lock -c ../ -o nix/bun.nix   # run in the fork's root
nix build .#checks.x86_64-linux.bun-lock                   # verifies the result
```

The fork's sync workflow does this after its rebase; after a manual upstream
merge, run it yourself. The check in `nix.yml` is what proves it. (bun2nix
omits a trailing newline that the check adds before diffing, so keep one on
the file or the check fails on that alone.)

## Secrets

- Address `https://openbao.ts.2143.me`, KV v2 mount `agents/`, one field per key:
  `value`.
- Credentials `~/.config/omp/openbao-approle` (0600), `role_id=`/`secret_id=` lines.
- The role is `agent-secrets` with read-write on `agents/data/*` and
  `agents/metadata/*`, so omp can save from the TUI. Provider API keys are not
  in OpenBao; they stay in agenix (`/run/agenix/llm-runtime-keys`).
- Listing uses `?list=true`, **not** `X-HTTP-Method-Override: LIST` (200 vs 403 on
  this vault). Deletes target `metadata/`, not `data/`, so ids leave the listing.

Verify a host with `omp --version` (`omp/19.5.1` as of 2026-12-12) and
`omp secrets list` (`storage: OpenBao (agents)` plus the shared keys).
