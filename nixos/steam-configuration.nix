# Steam VM — Proxmox VM on bigp (2 cores, 4 GB RAM, SeaBIOS, virtio)
#
# Boots to an XFCE desktop auto-logged-in as `steam`, starts the Steam client
# (kept logged in to a dedicated alt account across reboots), and autostarts
# an external lobby-watcher that drives Steam inside that logged-in session.
#
# === INSTALL FROM LIVE CD ===
#   On bigp: qm create 104 --name steam-nixos --machine q35 --cpu host \
#     --sockets 1 --cores 2 --memory 4096 --net0 virtio,firewall=1,bridge=vmbr0 \
#     --scsihw virtio-scsi-single --scsi0 tank:40,discard=on,iothread=1 \
#     --ide2 local:iso/nixos-minimal-26.05.5845.b3fe9581c906-x86_64-linux.iso,media=cdrom \
#     --serial0 socket --agent 1 --ostype l26 --boot order=ide2\;scsi0 \
#     --onboot 1
#   Disk is on the tank zfspool (sparse zvol, discard=on) — the same storage the
#   github VM uses; never local-lvm (~27G free there, tank has ~1.1T). VMID 104
#   is free (100 big, 101 github, 102 unnamed, 103 proxmox-backup).
#   On installer: clone https://github.com/John2143/dotfiles.git, then
#     sudo nix --experimental-features "nix-command flakes" \
#       run github:nix-community/disko -- --mode disko ./nixos/modules/disko_steam.nix
#     sudo nixos-install --no-root-passwd --flake /tmp/dotfiles#steam
#
# === FIRST BOOT ===
#   XFCE auto-logs in as `steam`; Steam's login window appears on the Proxmox
#   console — sign in to the alt account once (Steam Guard). Then place the
#   lobby watcher's executable at the path named by `lobbyWatcherExec` below
#   (e.g. /opt/lobby-watcher/…) and reboot. Every later boot `steam -silent`
#   restores that session from /home/steam (persists on the root partition;
#   only a disko reinstall wipes it). Watch ~/.local/state/lobby-watcher.log.
#
# === GOTCHAS ===
#   - SeaBIOS + GRUB, like big — disko's EF02 partition provides grub.devices.
#     Do NOT set boot.loader.grub.device (duplicate-device assertion).
{
  config,
  lib,
  pkgs,
  sshKeys,
  inputs,
  modulesPath,
  ...
}: let
  # The lobby watcher (timestone-lobby-watcher flake input) built into the
  # system closure. The lobby-watcher-up autostart wrapper below waits for the
  # Steam client, then keeps it running inside this graphical session.
  lobbyWatcherExec = "${inputs.timestone-lobby-watcher.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/lobby-watcher";

  # Last-resort recovery, run by steam-deadman.timer below. bashOptions drops
  # the default errexit, which would end the script when the log has no poll line.
  steamDeadman = pkgs.writeShellApplication {
    name = "steam-deadman";
    bashOptions = [ "nounset" "pipefail" ];
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
      config.systemd.package
    ];
    text = builtins.readFile ./modules/steam-deadman.sh;
  };
in {
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix") # Proxmox VM virtio drivers
    ./steam-hardware-configuration.nix # fileSystems owned by disko (see modules/disko_steam.nix)
    ./modules/user-john.nix
  ];
  # Watcher env vars (DISCORD_TOKEN and friends, one NAME=value line each) —
  # agenix secret, decrypted at boot to a file the steam user can read; the
  # lobby-watcher-up wrapper sources it. See secrets/agenix-rules.nix.
  age.secrets.timestone-watcher-env = {
    file = ../secrets/timestone-watcher.env.age;
    mode = "0400";
    owner = "steam";
    group = "users";
  };

  # disko provides boot.loader.grub.devices from the EF02 partition — do NOT set
  # boot.loader.grub.device (big-configuration.nix gotcha: duplicate-device assertion).
  boot.loader.grub.enable = true;

  # 4 GiB swap: Steam + XFCE leave little memory headroom, and a local Rust
  # build (e.g. the watcher) otherwise thrashes this 4 GiB VM.
  swapDevices = [ { device = "/swapfile"; size = 4096; } ];

  boot.initrd.availableKernelModules = [
    "virtio_pci"
    "virtio_scsi"
    "virtio_blk"
    "virtio_net"
    "sd_mod"
    "ext4"
  ];

  networking.hostName = "steam";
  networking.networkmanager.enable = true;

  # Let the deploy user copy locally built closures (the watcher, etc.) to this
  # host without signatures. john is already wheel with passwordless sudo, so
  # this grants no additional privilege in practice.
  nix.settings.trusted-users = [ "root" "john" ];

  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";
  console = {
    font = "Lat2-Terminus16";
    keyMap = "us";
  };

  environment.systemPackages = with pkgs; [
    git
    curl
    htop
    xfce4-terminal # terminal for the one-time Steam login on the console
    # Waits for the Steam client (up to ~2 min), then keeps the lobby watcher
    # alive; respawns on exit after 10s. Absolute tool paths: XDG-autostarted
    # sessions may not put sw/bin on PATH.
    (pkgs.writeShellScriptBin "lobby-watcher-up" ''
      # Source the watcher's env (DISCORD_TOKEN, ids, LOBBY_LOG_FILE…) from the
      # agenix secret. Late source wins, so file values override these defaults.
      export LOBBY_LOG_FILE="$HOME/lobby-watcher.log"
      if [ -r "${config.age.secrets.timestone-watcher-env.path}" ]; then
        set -a
        . "${config.age.secrets.timestone-watcher-env.path}"
        set +a
      fi
      i=0
      until ${pkgs.procps}/bin/pgrep -x steam >/dev/null || [ "$i" -ge 60 ]; do
        ${pkgs.coreutils}/bin/sleep 2
        i=$((i + 1))
      done
      while :; do
        "${lobbyWatcherExec}" >> "$HOME/.local/state/lobby-watcher.log" 2>&1 || true
        ${pkgs.coreutils}/bin/sleep 10
      done
    '')
    # Respawns the Steam client when it exits. A deploy switch restarts the
    # session's user services and the Steam client can SEGV afterwards.
    (pkgs.writeShellScriptBin "steam-up" ''
      while :; do
        if ! ${pkgs.procps}/bin/pgrep -x steam >/dev/null; then
          ${pkgs.steam}/bin/steam -silent
        fi
        ${pkgs.coreutils}/bin/sleep 5
      done
    '')
  ];

  # ================
  # === Services ===
  # ================

  services.openssh.enable = true;
  users.users."john".openssh.authorizedKeys.keys = sshKeys;
  # Proxmox guest agent — graceful shutdown from hypervisor
  services.qemuGuest.enable = true;

  # Default firewall stays on; only SSH is opened (LAN admin via `john`).
  networking.firewall.allowedTCPPorts = [22];

  # ==============================================
  # === Graphical session — auto-login + Steam ===
  # ==============================================
  # sddm + XFCE: the standard NixOS greeter with native autoLogin, driving an X
  # session (Steam needs X; XDG autostart runs inside it). lightdm is no longer
  # in nixpkgs; lemurs (the desktop hosts' greeter) targets Wayland/Hyprland and
  # lacks autoLogin. The steam user has no password — autoLogin bypasses the
  # greeter; admin goes through `john`.

  services.xserver.enable = true;
  services.xserver.desktopManager.xfce.enable = true;
  services.displayManager.sddm.enable = true;
  services.displayManager.autoLogin.enable = true;
  services.displayManager.autoLogin.user = "steam";

  # Steam client — 32-bit/FHS handled by the module; unfree already allowed by
  # shared-cli-configuration.nix (imported in flake.nix). Software rendering
  # (llvmpipe) is fine: no GPU passthrough, no gamescope, no audio in this VM.
  programs.steam.enable = true;

  users.users.steam = {
    isNormalUser = true;
    extraGroups = [
      "video"
      "audio"
      "input"
      "networkmanager"
    ];
    # Greeter fallback: autologin normally skips sddm, but if the session is
    # ever logged out the greeter needs a password (initialPassword only seeds
    # fresh installs — existing systems keep their /etc/shadow entry; the live
    # steam VM was set with `chpasswd` to match).
    initialPassword = "steam";
    description = "Steam lobby VM account";
  };

  # Start Steam in the autologin session, quiet (no library window). After the
  # first manual login (above), every boot restores the logged-in session. The
  # steam-up wrapper keeps the client alive and restarts it after a crash.
  environment.etc."xdg/autostart/steam.desktop".text = ''
    [Desktop Entry]
    Type=Application
    Name=Steam
    Exec=/run/current-system/sw/bin/steam-up
  '';

  # Start the lobby watcher once Steam is up. Inherits the steam user's session
  # env (DISPLAY, DBUS, HOME) — that session is the Steam context it drives.
  environment.etc."xdg/autostart/lobby-watcher.desktop".text = ''
    [Desktop Entry]
    Type=Application
    Name=Lobby watcher
    Exec=/run/current-system/sw/bin/lobby-watcher-up
  '';

  # Keep the watcher logs bounded. The wrapper holds the state log open with
  # O_APPEND, so copytruncate is required; the history log is opened per event.
  services.logrotate.settings.lobby-watcher = {
    files = [
      "/home/steam/.local/state/lobby-watcher.log"
      "/home/steam/lobby-watcher.log"
    ];
    frequency = "weekly";
    rotate = 8;
    compress = true;
    missingok = true;
    notifempty = true;
    copytruncate = true;
  };

  # Reboot the VM when the watcher has not completed a poll for several minutes
  # (thresholds and the daily reboot cap are in modules/steam-deadman.sh). To
  # disable during maintenance: systemctl stop steam-deadman.timer
  systemd.services.steam-deadman = {
    description = "Reboot the steam VM when lobby-watcher polls stop";
    # No RuntimeDirectory: it would delete /run/steam-deadman/unhealthy-since
    # after every oneshot run and break the grace window.
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "steam-deadman";
      ExecStart = "${steamDeadman}/bin/steam-deadman";
    };
  };

  systemd.timers.steam-deadman = {
    description = "Check lobby-watcher poll freshness every minute";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "60s";
      AccuracySec = "10s";
    };
  };

  system.stateVersion = "25.11";
}
