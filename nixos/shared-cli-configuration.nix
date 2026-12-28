# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).
{
  config,
  lib,
  pkgs,
  pkgs-stable,
  pkgs-master,
  inputs,
  compName,
  ...
}: {
  # flakes
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  nix.gc = {
    automatic = true;
    persistent = true;
    dates = "daily";
    options = "--delete-older-than 7d";
  };
  nix.optimise.automatic = true;

  # setup my two input channels
  nixpkgs.config = {
    allowUnfree = true;
  };
  nixpkgs.overlays = [
    (import ./overlays/claw-overlay.nix)
    (final: prev: {
      btop =
        if compName == "office"
        then prev.btop.override {rocmSupport = true;}
        else if compName == "arch"
        then prev.btop.override {cudaSupport = true;}
        else prev.btop;
    })
    # Discord 1.0.171 (and any newer host) refuses to boot without
    # `disableUpdater` + `localModulesRoot` in resources/build_info.json: it
    # never registers the bundled modules, then dies with "Cannot find module
    # 'discord_desktop_core'". nixpkgs patches this in postInstall as of 6199c76
    # (2026-12-02, NixOS/nixpkgs#587050), but nixos-unstable is still stuck on
    # 2026-12-01, so carry the same patch here. Drop this overlay once the
    # channel's discord build rewrites build_info.json on its own.
    (final: prev: {
      discord = prev.discord.override {
        unwrappedDiscord = prev.discord.unwrappedDiscord.overrideAttrs (old: {
          nativeBuildInputs = old.nativeBuildInputs ++ [ prev.jq ];
          postInstall = (old.postInstall or "") + ''
            jq --arg root "$out/opt/Discord/modules" \
              '. + { disableUpdater: true, localModulesRoot: $root }' \
              "$out/opt/Discord/resources/build_info.json" > build_info.json
            install -m444 build_info.json "$out/opt/Discord/resources/build_info.json"
          '';
        });
      };
    })
    # btproxy: ESPHome-compatible Bluetooth proxy for Linux, packaged locally
    # (not in nixpkgs). Hosts opt in with services.btproxy.enable; see
    # modules/btproxy.nix. Lives here rather than in shared-configuration.nix
    # because closet imports only this file.
    (final: prev: {
      btproxy = final.callPackage ./packages/btproxy.nix {};
    })
  ];

  _module.args.pkgs-stable = import inputs.nixpkgs-stable {
    inherit (pkgs.stdenv.hostPlatform) system;
    inherit (config.nixpkgs) config;
  };

  _module.args.pkgs-master = import inputs.nixpkgs-master {
    inherit (pkgs.stdenv.hostPlatform) system;
    inherit (config.nixpkgs) config;
  };

  environment.systemPackages = with pkgs;
    [
      git
      fish
      wget
      curl
      tmux
      vim
      btop
      aha
      inputs.agenix.packages.${pkgs.stdenv.hostPlatform.system}.default
    ]
    ++ lib.optionals (builtins.elem config.networking.hostName ["office" "arch"]) [
      # uv on PATH so my_claw (in fish-functions.nix) can `uvx litellm`
      # without needing a writeShellScriptBin nix-store substitution.
      pkgs.uv
      pkgs.attic-client
      inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.antigravity-cli
      # omp wrapper: the omp fork's `omp` (branch `john`, pinned by flake.lock)
      # behind the agenix credential check and the Anthropic OAuth pin below.
      # `pkgs-master.omp` was the released build, which has no `secrets.backend`
      # and none of the portability fixes.
      (
        let
          omp-unwrapped = inputs.oh-my-pi.packages.${pkgs.stdenv.hostPlatform.system}.omp;
          agyShim = import ./modules/omp-agy-shim.nix {inherit pkgs;};
        in
          pkgs.writeShellScriptBin "omp" ''
            # Provider credentials are NOT exported here. omp resolves them at
            # use time: models.yml uses `!command` (nixos/modules/omp-config.nix)
            # and Brave lives in ~/.omp/agent/agent.db via `omp auth import`.
            # Exporting them put every key — LITELLM_MASTER_KEY included — into
            # the process env, where any tool-call `env` dumps it and every
            # spawned process inherits it.
            if [ ! -r /run/agenix/llm-runtime-keys ]; then
              echo "omp: /run/agenix/llm-runtime-keys is not readable; model credentials cannot be resolved" >&2
              exit 1
            fi
            # Force Anthropic through the locally stored OAuth subscription;
            # an inherited platform key would otherwise enable billed fallback.
            unset ANTHROPIC_API_KEY
            # Route Antigravity inference through LiteLLM; the shim bypasses login.
            export PI_AGY_PATH="${agyShim}/bin/omp-agy-litellm"
            ${omp-unwrapped}/bin/omp "$@"
            ## exec ${pkgs.bubblewrap}/bin/bwrap \
            ##   --ro-bind /nix/store /nix/store \
            ##   --ro-bind /etc/resolv.conf /etc/resolv.conf \
            ##   --ro-bind /etc/ssl /etc/ssl \
            ##   --ro-bind /etc/static /etc/static \
            ##   --ro-bind /etc/passwd /etc/passwd \
            ##   --ro-bind /etc/group /etc/group \
            ##   --tmpfs /tmp --proc /proc --dev /dev \
            ##   --setenv ANTHROPIC_API_KEY "''${ANTHROPIC_API_KEY:-}" \
            ##   --setenv OPENAI_API_KEY "''${OPENAI_API_KEY:-}" \
            ##   --setenv HOME "$HOME" \
            ##   --setenv PATH "$PATH" \
            ##   --setenv TERM "''${TERM:-xterm}" \
            ##   --unshare-all --share-net --die-with-parent \
          ''
      )
      # claude wrapper: allowlist-style sandbox — explicitly bind only what
      # claude needs. Default-deny on $HOME, /run, and the rest of the host.
      #
      # Why allowlist (vs. broad bind + tmpfs masks): all of these are
      # john-readable on this host and would otherwise be exfiltratable:
      #   /run/agenix/llm-admin-keys           (admin LLM keys we walled off in Phase A)
      #   /run/agenix/rustfs-credentials       (S3/object-store credentials)
      #   /run/agenix/gocryptfs-passphrase     (NAS encrypted-vault passphrase)
      #   /run/agenix/hass-credentials         (Home Assistant API, on arch)
      #   $HOME/.ssh/age                       (agenix MASTER decryption key)
      #   $HOME/.ssh/id_*                      (SSH private keys)
      #   $HOME/.gnupg/private-keys-v1.d/*     (GPG private keys)
      # The agenix master key alone would let a compromised binary decrypt
      # every .age file on disk, including root-owned secrets (restic,
      # backup-ssh, k3s, smb). Allowlist binding eliminates this entire class.
      (let
        claude-unwrapped = inputs.claude-code-nix.packages.${pkgs.stdenv.hostPlatform.system}.default;
      in
        pkgs.writeShellScriptBin "claude" ''
          # Read only the proxy key, into a NON-exported shell variable. Sourcing
          # the whole file with `set -a` exported all of llm-runtime-keys
          # (LITELLM_MASTER_KEY included) into Claude Code and every tool it runs.
          LITELLM_EDITOR_KEY="$(sed -n 's/^LITELLM_EDITOR_KEY=//p' /run/agenix/llm-runtime-keys 2>/dev/null)"
          # Claude Code runs against the Claude Max subscription through the
          # LiteLLM proxy: the subscription OAuth token occupies Authorization,
          # so the proxy key travels in x-litellm-api-key (which litellm prefers
          # over Authorization) and the token is forwarded to Anthropic.
          if [ -z "$LITELLM_EDITOR_KEY" ]; then
            echo "claude: LITELLM_EDITOR_KEY missing from /run/agenix/llm-runtime-keys" >&2
            exit 1
          fi
          export ANTHROPIC_BASE_URL="https://llm.2143.me"
          export ANTHROPIC_CUSTOM_HEADERS="x-litellm-api-key: Bearer $LITELLM_EDITOR_KEY"
          # An inherited platform key would win over the subscription login.
          unset ANTHROPIC_API_KEY
          # Ensure claude's state dir exists so --bind succeeds.
          mkdir -p "$HOME/.claude"
          ${claude-unwrapped}/bin/claude "$@"
          # exec ${pkgs.bubblewrap}/bin/bwrap \
          #   --ro-bind /nix/store /nix/store \
          #   --ro-bind /etc/resolv.conf /etc/resolv.conf \
          #   --ro-bind /etc/ssl /etc/ssl \
          #   --ro-bind /etc/static /etc/static \
          #   --ro-bind /etc/passwd /etc/passwd \
          #   --ro-bind /etc/group /etc/group \
          #   --ro-bind-try /etc/nsswitch.conf /etc/nsswitch.conf \
          #   --ro-bind-try /etc/hosts /etc/hosts \
          #   --ro-bind-try "$HOME/.gitconfig" "$HOME/.gitconfig" \
          #   --ro-bind-try "$HOME/.config/git" "$HOME/.config/git" \
          #   --ro-bind-try "$HOME/.config/nix" "$HOME/.config/nix" \
          #   --bind "$HOME/.claude" "$HOME/.claude" \
          #   --bind "$PWD" "$PWD" \
          #   --chdir "$PWD" \
          #   --tmpfs /tmp --proc /proc --dev /dev \
          #   --setenv ANTHROPIC_API_KEY "''${ANTHROPIC_API_KEY:-}" \
          #   --setenv HOME "$HOME" \
          #   --setenv PATH "$PATH" \
          #   --setenv TERM "''${TERM:-xterm}" \
          #   --unsetenv ANTHROPIC_ADMIN_KEY \
          #   --unsetenv OPENAI_ADMIN_KEY \
          #   --unshare-all --share-net --die-with-parent \
          #  ${claude-unwrapped}/bin/claude "$@"
        '')
      # claw wrapper: sources runtime API keys from agenix. No sandboxing
      # yet (same pattern as claude/omp — bwrap commented out for now).
      #(let
        #claw-unwrapped = pkgs.claw;
      #in
        #pkgs.writeShellScriptBin "claw" ''
          #if [ -f /run/agenix/llm-runtime-keys ]; then
            #set -a
            #. /run/agenix/llm-runtime-keys
            #set +a
          #fi
          #exec ${claw-unwrapped}/bin/claw "$@"
        #'')
    ]
    ++ lib.optionals (builtins.elem config.networking.hostName ["office" "arch"]) [
      # Vast.ai CLI wrapper. Loads VAST_API_KEY from /run/agenix/vast-credentials
      # (encrypted file declared above — also carries the SSH private key
      # consumed by the _vast-load fish helper) and runs the upstream PyPI
      # CLI via uvx — cached at ~/.cache/uv after first invocation, ~5s warm-up.
      #
      # Full workflow lives in ../Vast.md. Common tasks have fish helpers
      # in home-cli.nix:
      #   vast-search    — list verified B200 offers
      #   vast-create    — launch with our minimal CUDA image, 300GB disk
      #   vast-show      — list active rentals
      #   vast-destroy   — tear down a rental
      # Anything else (account info, billing, raw filters, etc.):
      #   vastai show user
      #   vastai search offers '<query>' -o '<sort>'
      #   vastai logs <instance_id>
      #   etc. — see `vastai --help` or https://vast.ai/docs/cli/
      (pkgs.writeShellScriptBin "vastai" ''
        if [ -f /run/agenix/vast-credentials ]; then
          set -a
          . /run/agenix/vast-credentials
          set +a
        fi
        exec ${pkgs.uv}/bin/uvx --quiet vastai "$@"
      '')

      # Bash wrappers for fish helpers — so they work from bash/omp harness too.
      (pkgs.writeShellScriptBin "mikrotik-connect" ''
        exec fish -c 'mikrotik-connect $argv' -- "$@"
      '')
      (pkgs.writeShellScriptBin "juush" ''
        exec fish -c 'juush $argv' -- "$@"
      '')
    ];

  programs.gnupg.agent = {
    enable = true;
    enableSSHSupport = true;
  };

  programs.fish.enable = true;

  programs.nix-ld.enable = true;
  programs.nix-ld.libraries = with pkgs; [
    # Add any missing dynamic libraries for unpackaged programs
    # here, NOT in environment.systemPackages
  ];

  # Enable the OpenSSH daemon.
  services.openssh = {
    # Do not pin this to pkgs-stable. sshd's libpam dlopens the modules in
    # /etc/pam.d, which come from security.pam.package (unstable). A stable
    # sshd carries an older glibc and cannot load them once unstable's glibc
    # moves ahead, so every login is denied (big lost ssh this way 2026-10-04).
    enable = true;
    settings = {
      PasswordAuthentication = false;
      # With UsePAM, keyboard-interactive accepts the account password even though
      # PasswordAuthentication is off, so it must go off too (the Mac already does
      # this, darwin-macbook.nix). Every host here logs in with keys.
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    # Never publish mDNS on the tailnet or on container bridges. Tailscale
    # serves its own MagicDNS, and avahi on tailscale0 is the leading suspect
    # behind the boot-time hostname-conflict cascade that makes a host rename
    # itself to <host>-2/-3/… and stop answering <host>.local (secu, 2026-09-19).
    settings.server.deny-interfaces = ["tailscale0" "cni0" "flannel.1" "flannel-v6.1" "docker0"];
    settings.publish = {
      disable-publishing = false;
      disable-user-service-publishing = false;
      publish-addresses = true;
      publish-domain = true;
      publish-hinfo = true;
      publish-workstation = true;
    };
  };

  # SeaweedFS S3 credentials for juush file sharing
  age.identityPaths = ["/home/john/.ssh/age"];
  age.secrets.rustfs-credentials =
    lib.mkIf
    (builtins.elem config.networking.hostName ["office" "arch" "nas" "closet"])
    {
      file = ../secrets/rustfs-credentials.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };

  # Legacy combined keys file. Kept mounted on office/arch during transition.
  # Remove after both hosts have rebuilt against llm-runtime-keys/llm-admin-keys
  # and the wrappers stop referencing /run/agenix/llm-api-keys.
  age.secrets.llm-api-keys =
    lib.mkIf
    (builtins.elem config.networking.hostName ["office" "arch"])
    {
      file = ../secrets/llm-api-keys.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };

  # Runtime keys (ANTHROPIC_API_KEY, OPENAI_API_KEY) — sourced by omp/claude
  # wrappers. On pite this declaration is overridden in nixos/pite-canary.nix
  # to point at the bait .age file at the same /run/agenix/llm-runtime-keys path.
  age.secrets.llm-runtime-keys =
    lib.mkIf
    (builtins.elem config.networking.hostName ["office" "arch"])
    {
      file = ../secrets/llm-runtime-keys.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };

  # ntfy.sh topic URL for agent notifications. Sourced by omp wrapper
  # so the agent can ping the user when blocked.
  age.secrets.ntfy-topic-url =
    lib.mkIf
    (builtins.elem config.networking.hostName ["office" "arch"])
    {
      file = ../secrets/ntfy-topic-url.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };

  # Full OMP user-level MCP config (server definitions + bearer tokens) as one
  # JSON file. Decrypted to /run/agenix/omp-mcp and linked to
  # ~/.omp/agent/.mcp.json by nixos/modules/omp-config.nix.
  # Rotate a token or change servers:
  #   cd secrets && agenix -e omp-mcp.json.age -i ~/.ssh/age
  #   agenix -d omp-mcp.json.age -i ~/.ssh/age | jq -e '.mcpServers | keys'
  #   commit, nixos-rebuild switch; in running omp sessions: /mcp reload
  age.secrets.omp-mcp =
    lib.mkIf
    (builtins.elem config.networking.hostName ["office" "arch"])
    {
      file = ../secrets/omp-mcp.json.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };

  # Porkbun API key pair in the CLI's own config.json format:
  #   {"apikey":"pk1_...","secretapikey":"sk1_..."}
  # Decrypted to /run/agenix/porkbun-api and linked to
  # ~/.config/porkbun/config.json by nixos/home-cli.nix.
  # Create or rotate:
  #   cd secrets && agenix -e porkbun-api.json.age -i ~/.ssh/age
  #   agenix -d porkbun-api.json.age -i ~/.ssh/age | jq -e 'has("apikey") and has("secretapikey")'
  # Commit, rebuild, then check with: porkbun auth status
  age.secrets.porkbun-api =
    lib.mkIf
    (builtins.elem config.networking.hostName ["office" "arch"])
    {
      file = ../secrets/porkbun-api.json.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };

  # Home Assistant long-lived access token. Used by omp system prompt for
  # critical iOS notifications (bypasses Do Not Disturb / mute).
  age.secrets.hass-credentials =
    lib.mkIf
    (builtins.elem config.networking.hostName ["office" "arch"])
    {
      file = ../secrets/hass-credentials.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };

  # Admin key (ANTHROPIC_ADMIN_KEY) — sourced by `llm-unsafe-load-admin-keys` for interactive
  # `llm-costs` and `llm-topup-anthropic` use. Never mounted on pite.
  age.secrets.llm-admin-keys =
    lib.mkIf
    (builtins.elem config.networking.hostName ["office" "arch"])
    {
      file = ../secrets/llm-admin-keys.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };

  # Vast.ai credentials (combined API key + SSH private key, see
  # secrets/agenix-rules.nix for format). Sourced by:
  #   - the `vastai` wrapper below (reads VAST_API_KEY)
  #   - the _vast-load fish helper in home-cli.nix (reads
  #     VAST_SSH_PRIVATE_KEY_B64, materializes it to /run/user/$UID/...)
  age.secrets.vast-credentials =
    lib.mkIf
    (builtins.elem config.networking.hostName ["office" "arch"])
    {
      file = ../secrets/vast-credentials.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };

  # MikroTik router + switches (upstairs/downstairs) SSH key.
  # Decrypted by the mikrotik-connect fish helper on first use.
  # Format: MIKROTIK_SSH_PRIVATE_KEY_B64=<base64 ed25519 private key>
  # Generate: ssh-keygen -t ed25519 -f /tmp/mikrotik-key -N ""
  age.secrets.mikrotik-credentials =
    lib.mkIf
    (builtins.elem config.networking.hostName ["office" "arch"])
    {
      file = ../secrets/mikrotik-credentials.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };
  # UniFi controller credentials — username + password for API access.
  # Format: UNIFI_USERNAME=... UNIFI_PASSWORD=... UNIFI_CONTROLLER=https://192.168.6.25:8443
  # Used by fish functions unifi-status, unifi-clients, unifi-ap.
  age.secrets.unifi-credentials =
    lib.mkIf
    (builtins.elem config.networking.hostName ["office" "arch"])
    {
      file = ../secrets/unifi-credentials.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };

  # iDRAC (bigp's R740 BMC, 192.168.5.254): Operator account `aiuser`, shared
  # with Home Assistant's idrac_power integration. curl netrc format, one line:
  #   machine 192.168.5.254 login aiuser password <password>
  # Use: curl -sk --netrc-file /run/agenix/idrac-aiuser https://192.168.5.254/redfish/v1/...
  # Never add -v/--trace: curl then prints the Authorization header (base64 user:password).
  # Operator can power-cycle the server, so agents only GET.
  age.secrets.idrac-aiuser =
    lib.mkIf
    (builtins.elem config.networking.hostName ["office" "arch"])
    {
      file = ../secrets/idrac-aiuser.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };

  # Home Assistant (home.ts.2143.me): read-only account `aiuser`, used by the
  # home-assistant-engineer skill. dotenv, two lines:
  #   HA_USERNAME=aiuser
  #   HA_PASSWORD=<password>
  # The account is in HA's read-only group (entities:read only), and the skill mints a
  # short-lived access token per session, so no permanent bearer token exists.
  # No existence guard: the file is committed, and a guard made a skip silent
  # (generation 11 was built before the secret existed and shipped without it).
  age.secrets.ha-aiuser =
    lib.mkIf
    (builtins.elem config.networking.hostName [ "office" "arch" ])
    {
      file = ../secrets/ha-aiuser.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };

  security.rtkit.enable = true;
  services.udisks2.enable = true;

  # ArgoCD admin password — auto-login for `argocd` CLI.
  age.secrets.argo-admin-password =
    lib.mkIf
    (builtins.elem config.networking.hostName ["office" "arch" "closet"])
    {
      file = ../secrets/argo-admin-password.age;
      mode = "0400";
      owner = "john";
      group = "users";
    };

  # Firewall enabled — NixOS opens SSH, Tailscale, Avahi automatically.
  # Tailscale interface trusted so tailnet traffic bypasses the firewall.
  # Per-host ports (k3s, ollama-cpu, gRPC, etc.) configured in host files.
  networking.firewall = {
    enable = true;
    trustedInterfaces = ["tailscale0"];
  };

  # Balanced shutdown — systemd waits up to 30s for services before SIGKILL
  # (10s was too tight for iscsid to cleanly logout iSCSI sessions on reboot)
  systemd.settings.Manager.DefaultTimeoutStopSec = "30s";
  # ── Node Exporter (Prometheus metrics) ──
  # Scraped by pite Prometheus for home cluster monitoring.
  services.prometheus.exporters.node = {
    enable = true;
    openFirewall = true; # port 9100
  };
}
