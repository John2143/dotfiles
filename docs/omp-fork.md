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

`john` is the fork's **default branch** and maintains itself: a daily 05:17 UTC
run of `.github/workflows/fork-sync.yml` rebases it onto upstream's newest
*green* commit, runs the typecheck and the full suite, regenerates `nix/bun.nix`
and force-pushes. Only the default branch's schedules run, which is why this
cannot live on a side branch.

That loop does **not** update any machine. `flake.lock` pins a revision, so a
rebuilt branch reaches a host only when the lock moves:

```bash
cd ~/dotfiles
nix flake update oh-my-pi
sudo --preserve-env=SSH_AUTH_SOCK nixos-rebuild switch --flake .#office
```

Expect a `omp-19.4.9` rebuild per host on a new revision (~1 min, or a
substitution if the path is already in `attic`). The binary's version only moves
when the fork bumps it.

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

The fork's sync workflow does this automatically after a rebase; the check in
`nix.yml` is what proves it. (bun2nix omits a trailing newline that the check
adds before diffing, so keep one on the file or the check fails on that alone.)

## Secrets

- Address `https://openbao.ts.2143.me`, KV v2 mount `agents/`, one field per key:
  `value`.
- Credentials `~/.config/omp/openbao-approle` (0600), `role_id=`/`secret_id=` lines.
- The role is `agent-secrets` with read-write on `agents/data/*` and
  `agents/metadata/*`, so omp can save from the TUI. Provider API keys are not
  in OpenBao; they stay in agenix (`/run/agenix/llm-runtime-keys`).
- Listing uses `?list=true`, **not** `X-HTTP-Method-Override: LIST` (200 vs 403 on
  this vault). Deletes target `metadata/`, not `data/`, so ids leave the listing.

Verify a host with `omp --version` (`omp/19.4.9`) and `omp secrets list`
(`storage: OpenBao (agents)` plus the shared keys).
