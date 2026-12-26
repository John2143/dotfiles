# Darwin hosts (nix-darwin)

Two Macs are declared in `flake.nix`:

| attr | host file | user | purpose |
|---|---|---|---|
| `darwinConfigurations.mac` | `nixos/darwin-configuration.nix` | `jschmidt` | work laptop |
| `darwinConfigurations.macbook` | `nixos/darwin-macbook.nix` + `nixos/home-macbook.nix` | `john` | personal MacBook Pro (M1 Pro) |

## Shared user config

`nixos/home-cli.nix` is platform-neutral: it carries no user paths, and Home
Manager derives `home.username` / `home.homeDirectory` from
`users.users.<name>`. Do not reintroduce `if isDarwin then "jschmidt"` there.

Fish reads `~/.config/fish/host-profile.fish` first (written by Home Manager).
It sets:

- `DOTFILES_PROFILE` — `personal` on macbook; unset on the work Mac.
- `DOTFILES_DARWIN_FLAKE` — `#macbook` or `#mac`.

The Darwin block in `.config/fish/config.fish` runs work-only setup
(`disco.fish`, discovery.com addresses, jdt-language-server) only when
`DOTFILES_PROFILE` is not `personal`.

## Keys and secrets

- Login keys: `my-keys` in `flake.nix`, assigned to
  `users.users.<name>.openssh.authorizedKeys.keys` by every NixOS host and by
  `darwin-macbook.nix`; sshd serves them from
  `/etc/ssh/nix_authorized_keys.d/<user>` (nix-darwin's `AuthorizedKeysCommand`
  drop-in; `/etc/ssh/authorized_keys.d` no longer exists).
  sshd *also* honours each host's hand-written `~/.ssh/authorized_keys`, so a
  key can log in if it is in `my-keys` **or** pasted into that file — and a
  rebuild never removes what was pasted. Add client keys to `my-keys`.
- agenix: per-host age public keys live in `secrets/agenix-rules.nix`
  (`~/.ssh/age` on each host). macbook is granted `llm-runtime-keys`,
  `llm-admin-keys`, `omp-mcp` and its own `forgejo-runner-mac`; it is not in
  `allKeys`.
- Re-encrypt after editing rules: `cd secrets && agenix -r -i ~/.ssh/age`.

## Forgejo Actions runner

`home-macbook.nix` declares `launchd.agents.forgejo-runner`: the nixpkgs
`forgejo-runner` daemon as a LaunchAgent in john's login session, with labels
`self-hosted` and `macos` (capacity 1, host backend). It polls git.2143.me while
the MacBook is on and awake; when the lid is closed, Forgejo holds the job until
it wakes. The agent is enabled once `secrets/forgejo-runner-mac.age` exists (the
secret is declared, guarded by `pathExists`, in `darwin-macbook.nix`).

Register the runner once on git.2143.me for the `2143-Labs` org, name
`forgejo-mac` — the org runner page (`/org/2143-Labs/settings/actions/runners`)
or `POST /api/v1/orgs/2143-Labs/actions/runners` with `{"name":"forgejo-mac"}`
returns its UUID and 40-character token. Put the UUID in `forgejoRunnerMac` in
`home-macbook.nix`, store the token, and rebuild:

```fish
cd ~/dotfiles/secrets
agenix -e forgejo-runner-mac.age -i ~/.ssh/age
cd ~/dotfiles
darwin-rebuild switch --flake ~/dotfiles#macbook
```

The wrapper writes `~/Library/Application Support/forgejo-runner/config.yaml`
with mode 0600, points `token_url` at `/run/agenix/forgejo-runner-mac`, and
starts the daemon. Jobs request it with `runs-on: [self-hosted, macos]`.

The runner executes jobs as `john`, so it can read john's keychain (including
the Xcode signing account) and `/run/agenix/*` secrets. Keep its Forgejo scope
to trusted repositories and workflows.

## SSH on macbook

`services.openssh.enable` stays on for key-based logins from the other
desktops, but `PasswordAuthentication` and `KbdInteractiveAuthentication` are
both `no` (`nixos/darwin-macbook.nix`, via `services.openssh.extraConfig`, which
lands in `/etc/ssh/sshd_config.d/100-nix-darwin.conf`). Turning off only the
first is not enough: macOS's `100-macos.conf` sets `UsePAM yes`, and
`pam_opendirectory` would accept the same password through keyboard-interactive.
The reason is the second local account below — a standard account must not be a
password-guessable login on the LAN. Check it with
`ssh -o PreferredAuthentications=none <user>@localhost`: it must answer
`Permission denied (publickey).`

## Second local account

macbook also carries a standard (non-admin) account for shared use. Nothing in
this repo manages it: `users.knownUsers` is empty, and nix-darwin only creates
or deletes users listed there (its user activation script is gated on a
non-empty list), while Home Manager activates for `john` only. Rebuilds
therefore leave the account, its home and its dotfiles alone. The global files
nix-darwin does write (`/etc/zshrc`, `/etc/zshenv`, `/etc/fish/config.fish`)
apply to it as well, so its zsh is not stock macOS.

- FileVault is on and the account has a Secure Token, so it can unlock the disk
  at the pre-boot login window on its own.
- SSH is key-only (above); the account has no remote login path unless a key
  from `my-keys` is added for it.
- Home directories are `0750 <user>:staff` and both users are in `staff`, so
  each can traverse the other's home and read anything group/world-readable.
  Private material has to be mode `600` (or the home tightened) to stay private.
- No Time Machine destination is configured, so non-iCloud files of either
  account have no backup.

## Fresh-install gotchas

1. Run the first `darwin-rebuild switch` from **Terminal.app**, not SSH —
   activation uses `launchctl asuser`.
2. `/etc/pam.d/sudo_local` must not exist before the first activation, or
   nix-darwin aborts with "Unexpected files in /etc". Rename it to
   `sudo_local.before-nix-darwin`; nix-darwin recreates it
   (`security.pam.services.sudo_local.touchIdAuth`).
3. `/run` is created from `/etc/synthetic.conf`. If it is missing during
   activation, append `run	private/var/run`, run
   `/System/Library/Filesystems/apfs.fs/Contents/Resources/apfs.util -t`, or
   reboot and rerun the switch.
4. New host files must be tracked by git before `nix eval`
   ("Path ... is not tracked by Git"): use `git add -N` for the first
   evaluation.
5. nixbld is gid 350 with this installer; leave `ids.gids.nixbld` unset unless
   `dscl . -read /Groups/nixbld PrimaryGroupID` says otherwise.

## GUI apps and Spotlight

Home Manager's `targets.darwin.linkApps` is **disabled** on macbook. It links
`~/Applications` itself to a directory in `/nix/store`, and Spotlight and
Launchpad never index that volume — no nix GUI app is findable by name.

- Normal GUI apps come from Homebrew casks, which install real bundles into
  `/Applications` (Firefox, Discord, Prism Launcher, krita, obs, vlc, ...).
- `alacritty` and `openrct2` casks are disabled by Homebrew ("does not pass
  the macOS Gatekeeper check"), so they stay nix packages.
  `home.activation.installAppBundles` copies their bundles into
  `~/Applications` as real directories; alacritty's `Contents/MacOS` is a
  relative symlink to `../../../bin` in the store, so the activation replaces
  it with the real binary after copying.
- Copies inherit read-only store permissions; activation chmods `~/Applications`
  writable before replacing anything.
- If a moved bundle is not found by `open -a`, register it with
  `/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f <path>`.

## GitHub auth on macbook

- `gh auth login` with the SSH protocol; its "upload your SSH key" prompt did
  not actually land the key, so it was added explicitly:
  `gh ssh-key add ~/.ssh/id_ed25519.pub --title "Macbook personal ssh id"`.
- Signing keys need a different scope than auth keys. Fetch it with
  `gh auth refresh -h github.com -s admin:ssh_signing_key`, then
  `gh ssh-key add ~/.ssh/id_ed25519.pub --type signing --title "Macbook id_ed25519 signing"`.
- `~/.config/gh/config.yml` is Home Manager-managed (read-only store symlink),
  so `gh config set ...` fails with "permission denied" — harmless, since
  `programs.gh.settings` already sets `git_protocol = ssh` and `editor = nvim`.
  `hosts.yml` is user-writable and is where the token lives.
- The primary dotfiles remote is Forgejo over SSH (`origin`,
  `ssh://git@git.2143.me/John2143/dotfiles.git`); GitHub is kept as the
  `github` remote.
- Verified once with a signed empty commit on a scratch branch: GitHub reports
  `commit.verification.verified: true`.

## Commit signing

`arch`, `office` and `macbook` sign commits with their Forgejo-registered
`~/.ssh/id_ed25519.pub`; other Home Manager hosts keep `id_github_sign.pub`.
The switch is `programs.git.settings.user.signingkey` in `nixos/home-cli.nix`.

- Why not add the `id_github_sign` keys to Forgejo: it has no signing-only key
  type, so each one would also have gained SSH access.
- Forgejo looks up the signer by committer email, so it must be on the account.
  `john@john2143.com` is a secondary address on `John2143` for this reason;
  removing it breaks verification.
- GitHub needs each `id_ed25519.pub` added again as a *signing* key, separate
  from its auth entry.
- Keep the old `id_github_sign` signing keys on GitHub: commits signed before
  the switch are verified against them.
- `git log --show-signature` prints a `gpg.ssh.allowedSignersFile` error because
  that file is not configured. It affects local display only.
