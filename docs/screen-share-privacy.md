# Screen share privacy (arch)

Windows and shell surfaces that must not appear in a capture are blacked out at the compositor
with Hyprland's `no_screen_share`. Screenshots deliberately see through the blackout; shares,
recordings and remote-desktop sessions do not. All of it lives in `nixos/home.nix`.

## What is blacked

| Surface | Rule |
|---|---|
| TeamSpeak 3 | window, `class = "TeamSpeak 3"` |
| Discord, Vesktop | window, `class = "^([Dd]iscord|[Vv]esktop)$"` |
| Obsidian | window, `class = "^[Oo]bsidian$"` |
| Bitwarden vault (pop-out window or a Firefox window whose title starts with `Bitwarden`) | window, `class = "^firefox$"`, `title = "^Bitwarden"` |
| Notification toasts, control centre / panel, attached panel, window switcher, overview launcher | layer, `namespace = "^noctalia-(notification|panel|attached-panel|window-switcher|overview-launcher)$"` (rule `noctalia-share-privacy`) |

The bar (`noctalia-bar-*`) is intentionally left visible. The layer namespaces come from
Noctalia's own sources — a new surface type needs its namespace added here or it is captured.

`no_screen_share` is compositor-side and filters **every** wlr-screencopy client: the luminous
portal that serves Discord and RustDesk, `grim`, `wf-recorder`, and Noctalia's own capture. The
window itself is untouched locally and in normal use; only a capture reveals the black box.

## Screenshots see through it

`screenshot-visible` wraps Noctalia's captures (the `screenshot-region` binds call it instead of
`noctalia msg` directly). It does one of two things:

- **A capture is already running** — a portal share (luminous publishes a PipeWire node with
  `node.name = "wayshot-screenshot"`, see `pipewirethread.rs`) or a local `wf-recorder` run (what
  `screenrec` starts) — so it keeps the blackout, tells you, and takes the capture anyway with the
  black boxes intact. Lifting it here would push the private windows into the live share for as
  long as Noctalia's overlay stayed open.
- **Nothing else is capturing** — it clears `no_screen_share` on every client that has it, runs
  `noctalia msg "$@"`, waits for the `noctalia-screenshot-region` / `noctalia-annotate` overlays
  to open and close, and restores the props from a `trap` (including on error). A ~5 s fallback
  covers the overlay never opening; a 15 minute cap stops an abandoned overlay from leaving the
  blackout off.

Caveats:

- The share check is tied to the ScreenCast backend. If `ScreenCast` ever moves off luminous the
  node name changes and the guard fails open (the `wf-recorder` check keeps working). Changing the
  backend means re-checking this script.
- Layer props are not dispatchable at runtime, so a *screenshot* taken while a toast is on screen
  shows it black. Only window props can be lifted mid-flight.

## What cannot be blacked

- **Popups.** Hyprland rules match toplevels; an `xdg_popup` inherits its parent's props but
  cannot take a rule of its own. Bitwarden's inline panel (`Ctrl+Shift+U`) and Firefox's menus and
  autocomplete are popups: they show in a share even when the parent window is blacked. The vault
  pop-out window is a toplevel and *is* blacked — use it when sharing, not the inline panel.
- **Anything without a rule.** No generic "black out every window"; a new app that must not be
  shared needs a line in `window_rule`.
- **Fluxer.** Installed on office and arch (`pkgs.fluxer-bin`) and on macbook (homebrew cask
  `fluxer`) since dotfiles#153, but no rule yet, so its windows *are* captured. The class cannot
  be taken from the package: the desktop entry says `StartupWMClass=app.fluxer.FluxerDesktop`
  while Hyprland matches the Wayland `app_id`, which an Electron app started through the nixpkgs
  bwrap wrapper may report as `fluxer-bin`. Read it off a running client
  (`hyprctl -j clients | jq -r '.[].class'`) and add it here and to `screenshot-visible`'s
  `private=` list, or a local screenshot of Fluxer comes out black. Steps and the firejail
  question: card #832.

## Recordings

`screenrec` runs `wf-recorder`, a wlr-screencopy client, so recordings get the same black boxes as
shares. There is no exemption wrapper for recordings: a black box in a recording is acceptable,
whereas a screenshot of a black window is useless — which is why only screenshots are exempted.

## Bitwarden, beyond the rule

A blacked window is still an unlocked vault. Set a short vault timeout and "lock on system lock"
in the extension, so a share of a forgotten window is not also a share of the vault contents the
next time it is opened.

## Interaction with the firejail sandbox

Desktop launches of Firefox **are** jailed: `/run/current-system/sw/bin/firefox` is a
`firejail-wrapped-binaries` wrapper, and a running browser's argv is
`firejail --profile=…/firefox.profile -- …/firefox` (verified 2026-12-12 on arch). A `firefox`
typed in a terminal may resolve to the home-manager package instead, which is the earlier
"shadowed by the profile" reading (card #3325).

The stock profile's `dbus-user filter` hides the whole desktop portal from the jail — measured the
same day: 8 portal services on the session bus outside it, 0 inside. Everything Firefox hands to
another application goes through `org.freedesktop.portal.Desktop`, so `xdg-open` silently did
nothing, which is how Fluxer's desktop sign-in hung on "logging in": its page returns the session
with `location.assign("fluxer://handoff?code=…&grant=…")` and that link never left the jail.
`nixos/firejail-desktop.nix` now passes `--dbus-user.talk=org.freedesktop.portal.Desktop` for
Firefox, as `discord` already did for screen share (#104) — see
[remote-desktop.md](remote-desktop.md).

## Checking it

```
# which windows carry the blackout right now
hyprctl -j clients | jq -r '.[] | select(.class|test("^(TeamSpeak 3|[Dd]iscord|[Vv]desktop|[Oo]bsidian)$")) | "\(.class)\t\(.title)"'

# is a portal share live?
pw-dump | jq -e 'any(.[]; .info?.props?["node.name"]? == "wayshot-screenshot")'

# during a share: take a region screenshot; it keeps the black boxes and says so
```
