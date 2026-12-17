# CPU priority tiers for the graphical session, expressed as cgroup v2 CPUWeight.
#
# Topology on arch (2026-12-14, `/proc/<pid>/cgroup` and `systemctl show -p CPUWeight`):
#
#   root
#   ├── user.slice                     1000  (this file)
#   │   └── user-1000.slice            100
#   │       ├── session-N.scope        100   Hyprland, Xwayland, start-hyprland  <- tier 1
#   │       └── user@1000.service      40    (this file)
#   │           ├── session.slice      100   pipewire, portals
#   │           ├── tmux-spawn-*.scope 100   tmux panes (tmux's default)
#   │           ├── terminal.slice     100   alacritty from Super+Return          <- tier 2
#   │           ├── app.slice          60    waybar, teamspeak, steam, voxtype   <- tier 3
#   │           ├── discord.slice      30    Discord, Fluxer                     <- tier 4
#   │           └── games.slice        10    Path of Exile, firefox              <- tier 5
#   ├── system.slice                   400   (this file) k3s/etcd, containerd, nix builds
#   └── kubepods.slice                 157   kubelet-owned, not touched here
#
# CPUWeight is a proportional weight, not a cap: it decides nothing while cores
# are idle, so the game still gets every core it asks for. It decides only who
# waits during the bursts where all 16 threads are runnable.
#
# At the root under full contention: desktop ~64 %, system ~26 %, pods ~10 %.
# system.slice is raised rather than left at 100 so etcd (arch is an etcd
# member) is not starved by desktop bursts. No MemoryLow/MemoryMin: protecting
# user.slice would push etcd into swap.
#
# io.weight is deliberately not set: every disk uses the none/mq-deadline
# scheduler, where IO weights do nothing.
#
# Inside user@1000.service the order holds as long as terminal > services >
# discord > games. Raise `games` if load-time and shader-compile bursts feel
# starved.
#
# Getting a process into a tier needs the launcher to name the slice; weights
# alone cannot separate two processes that already share a cgroup. Discord,
# Fluxer and firefox are wrapped below; alacritty and voxtype in home.nix;
# steam and monerod in .config/startup.fish. The game is not launched from this repo: put
#   systemd-run --user --scope --slice=games.slice -- %command%
# in the game's Steam launch options.
{
  lib,
  pkgs,
  ...
}: let
  tiers = {
    # Root-level siblings of kubepods.slice (157, set by kubelet).
    userSlice = 1000;
    systemSlice = 400;

    # Everything the user manager launches. The compositor's session scope is a
    # sibling of this, so pushing the whole branch under its 100 default is what
    # makes the compositor the top tier without having to name logind's
    # per-login scope (session-c1, c2, ...), which cannot take a drop-in.
    appsBranch = 40;

    terminal = 100;
    services = 60;
    discord = 30;
    games = 10;
  };

  # GUI apps inherit the cgroup of whoever launched them, so a desktop entry has
  # to name its slice explicitly to get out of the session scope.
  launchInSlice = slice: command: "systemd-run --user --scope --slice=${slice} -- ${command}";

  # Metadata copied from the packaged .desktop so overriding Exec does not drop
  # the URL handlers (default-browser association keys off this file's name).
  firefoxEntry = {
    name = "Firefox";
    genericName = "Web Browser";
    exec = launchInSlice "games.slice" "firefox %U";
    icon = "firefox";
    terminal = false;
    type = "Application";
    categories = ["Network" "WebBrowser"];
    mimeType = [
      "text/html"
      "text/xml"
      "application/xhtml+xml"
      "application/vnd.mozilla.xul+xml"
      "x-scheme-handler/http"
      "x-scheme-handler/https"
    ];
    settings.StartupWMClass = "firefox";
  };

  discordEntry = {
    name = "Discord";
    exec = launchInSlice "discord.slice" "discord";
    icon = "discord";
    terminal = false;
    type = "Application";
    categories = ["Network" "InstantMessaging"];
    mimeType = ["x-scheme-handler/discord"];
    settings.StartupWMClass = "discord";
  };
in {
  # Tier 1 is logind's session scope and owns its own name, so instead of raising
  # it we hold everything the user manager launches below its default of 100.
  #
  # This cannot be an environment.etc entry: environment.etc."systemd/system" is
  # a single symlink into the generated `system-units` derivation, so adding a
  # file below it fails with "Permission denied" at build time. The systemd
  # module owns that tree, and user@.service is already defined there as an
  # asDropinIfExists override (the LOCALE_ARCHIVE/PATH environment), so contribute
  # to the same definition — it lands in
  # /etc/systemd/system/user@.service.d/overrides.conf.
  systemd.services."user@".serviceConfig.CPUWeight = tiers.appsBranch;

  # Both already exist in the systemd module as empty asDropinIfExists units:
  # user.slice lands as a drop-in, system.slice (not shipped by systemd) as a
  # full unit.
  systemd.slices.user.sliceConfig.CPUWeight = tiers.userSlice;
  systemd.slices.system.sliceConfig.CPUWeight = tiers.systemSlice;

  home-manager.users.john = {
    # Same names as the packaged binaries, so the launcher, the packaged
    # .desktop files, the fluxer:// handler and shell launches all go through
    # these.
    home.packages = [
      (lib.hiPrio (pkgs.writeShellScriptBin "fluxer-bin" ''exec systemd-run --user --scope --slice=discord.slice -- ${pkgs.fluxer-bin}/bin/fluxer-bin "$@"''))
      (lib.hiPrio (pkgs.writeShellScriptBin "fluxer-canary-bin" ''exec systemd-run --user --scope --slice=discord.slice -- ${pkgs.fluxer-canary-bin}/bin/fluxer-canary-bin "$@"''))
    ];

    xdg.configFile = {
      # app.slice already exists (systemd ships it), so weight it as a drop-in
      # rather than shadowing the packaged unit.
      "systemd/user/app.slice.d/50-cpu-priority.conf".text = ''
        [Slice]
        CPUWeight=${toString tiers.services}
      '';

      # These two do not exist yet; systemd-run --slice= needs a unit to place
      # scopes in, so define them with their weights.
      "systemd/user/discord.slice".text = ''
        [Slice]
        CPUWeight=${toString tiers.discord}
      '';

      "systemd/user/games.slice".text = ''
        [Slice]
        CPUWeight=${toString tiers.games}
      '';

      "systemd/user/terminal.slice".text = ''
        [Slice]
        CPUWeight=${toString tiers.terminal}
      '';
    };

    xdg.desktopEntries = {
      firefox = firefoxEntry;
      discord = discordEntry;
    };
  };
}
