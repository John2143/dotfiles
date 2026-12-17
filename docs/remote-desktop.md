# Remote desktop into mirror (VNC over SSH)

`rd mirror` opens an SSH tunnel to the mirror kiosk and hands it to a VNC viewer. wayvnc on the
kiosk listens on loopback only, so the tunnel is the only way in. The `rd` helper is installed on
the MacBook.

arch and office have no remote GUI. Reach them over SSH.

## What runs where

| Where | What | Defined in |
|---|---|---|
| mirror | `smart-mirror-vnc` user service: `wayvnc` on `127.0.0.1:5900`, loopback only, no password | `nixos/modules/smart-mirror.nix` |
| Mac | `rd` helper: SSH tunnel to mirror's wayvnc, then a VNC viewer | `nixos/rustdesk-tunnel.nix` (imported by `nixos/darwin-macbook.nix`) |
| every NixOS host | sshd refuses keyboard-interactive (password) logins; keys only | `nixos/shared-cli-configuration.nix` |

## Why SSH is in the middle

wayvnc has no password. The only scheme macOS Screen Sharing accepts is DES, and that secret
cannot live in the nix store. So wayvnc binds `127.0.0.1` only, and an `ssh -L` tunnel is the
only way to reach it: the client needs an SSH key mirror accepts, and mirror must present the
exact host key pinned in `nixos/rustdesk-tunnel.nix`.

## Decisions

| Decision | Reason |
|---|---|
| No VNC password, loopback-only listener | SSH is the gate; see above. |
| sshd `KbdInteractiveAuthentication = false` on every NixOS host | With `UsePAM yes`, keyboard-interactive accepts the account password even though `PasswordAuthentication` is off, which would make the gate only as strong as a login password. |
| `nixos/rustdesk-tunnel.nix` keeps its name | `nixos/modules/smart-mirror.nix` points at it for the pinned host key. |

2026-12-14: RustDesk and xdg-desktop-portal-luminous removed from arch and office. Hyprland wedged three times in ext-image-copy-capture teardown when luminous dropped a cast (card #846); ScreenCast is back on xdg-desktop-portal-hyprland.

## Connecting

- `rd mirror`: opens the tunnel to the kiosk and, on macOS, opens Screen Sharing at
  `vnc://127.0.0.1:21205`. The picture is the portrait framebuffer, 1080×1920. Input goes to
  chromium, so clicking and typing drive the dashboard; browser chrome is not reachable.
  Any VNC client works; on a Linux box with no viewer installed, `rd mirror` prints the address
  to point one at.
- `rd mirror --stop`: closes the tunnel. Otherwise it lasts until logout or until the network
  drops (keepalive every 15 s).
- Checking mirror with no viewer and no screen, from any host that can reach the tunnel:
  `nc 127.0.0.1 21205 | head -c 12` prints `RFB 003.008` — the server is up and speaking VNC.
  That is also how far this was verified without a GUI: a minimal RFB client, talking to the
  server through the tunnel, gets the session setup, "WayVNC", 1080×1920, and a full raw frame
  (8 294 400 bytes). vncdotool's `capture` is **not** a usable check here: it connects and
  negotiates, then hangs instead of finishing.
- Port syntax in a client: TigerVNC and vncdotool want a **double** colon (`127.0.0.1::21205`);
  a single one is read as a display number and dials 27105 instead. macOS Screen Sharing takes
  the `vnc://127.0.0.1:21205` URL that `rd mirror` hands it.
- Without `rd`:
  `ssh -N -f -o ExitOnForwardFailure=yes -L 127.0.0.1:21205:127.0.0.1:5900 mirror.ts.2143.me`,
  then point a VNC client at `127.0.0.1:21205`.

## First-time setup

On the MacBook: `dotfiles-fresh; and darwin-rebuild switch --flake .#macbook` (`dotfiles-fresh`
fetches `~/dotfiles`, fast-forwards when behind, and prints the revision being built). Then
`rd mirror`.

## Troubleshooting

- **Tunnel does not open.** `ssh -v mirror.ts.2143.me`. It is an SSH fault (key, host key, or
  the kiosk asleep), not a VNC one.
- **"Host key verification failed" from `rd`.** mirror was reinstalled or its key rotated.
  Confirm out of band (at the kiosk: `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`), then
  replace its line in `nixos/rustdesk-tunnel.nix` and rebuild. Never add
  `StrictHostKeyChecking=no`.
- **Tunnel opens, the viewer says connection refused or closes at once.** wayvnc is not running
  on the kiosk: `ssh mirror.ts.2143.me systemctl --user status smart-mirror-vnc`.
- **A window is black in a capture but fine on the screen.** Expected: it carries a
  `no_screen_share` rule. See [screen-share-privacy.md](screen-share-privacy.md).

## Portal notes for arch and office

Not part of remote desktop, kept here because no other doc has them:

- **Portal routing ignored.** Check
  `tr '\0' '\n' < /proc/$(pgrep -f 'libexec/xdg-desktop-portal$')/environ | grep XDG_CONFIG_DIRS`:
  it must start with `/etc/xdg:`. If it does not, the frontend never reads
  `/etc/xdg/xdg-desktop-portal/hyprland-portals.conf`; fix the systemd `DefaultEnvironment` in
  `nixos/shared-configuration.nix` and log out and back in.
- **Cursor vanished and nothing responds to the pointer, but the keyboard still works.**
  Deskflow had an `InputCapture` session open and the portal frontend that owned the session was
  restarted, leaving Hyprland's pointer confined with nobody to release it. Recovery, in order:
  `systemctl --user stop deskflow`, `systemctl --user restart xdg-desktop-portal-hyprland`, then
  `systemctl --user restart xdg-desktop-portal`. If the pointer is still gone, the compositor
  still holds the confinement: log out (the keyboard works) and back in.
  **Never restart `xdg-desktop-portal` while Deskflow is running** — that is what causes it.

## Rollback

Mac: `darwin-rebuild --rollback`, or `git revert` the change in `~/repos/dotfiles` and switch.
The kiosk side (`smart-mirror.nix`) is independent of `rd`.
