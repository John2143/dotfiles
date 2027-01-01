{
  config,
  lib,
  pkgs,
  pkgs-stable,
  pkgs-master,
  inputs,
  compName,
  osConfig,
  ...
}: let
  # omp wrapper: checks the agenix runtime keys are readable (omp resolves them
  # at use time) and forces the local OAuth subscription path, mirroring
  # nixos/shared-cli-configuration.nix.
  omp = let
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
    '';

  # claude wrapper: routes Claude Code through the LiteLLM proxy with the
  # subscription OAuth token in Authorization and the proxy key in
  # x-litellm-api-key, mirroring nixos/shared-cli-configuration.nix.
  claude = let
    claude-unwrapped = inputs.claude-code-nix.packages.${pkgs.stdenv.hostPlatform.system}.default;
  in
    pkgs.writeShellScriptBin "claude" ''
      # Read only the proxy key, into a NON-exported shell variable. Sourcing
      # the whole file with `set -a` exported all of llm-runtime-keys
      # (LITELLM_MASTER_KEY included) into Claude Code and every tool it runs.
      LITELLM_EDITOR_KEY="$(sed -n 's/^LITELLM_EDITOR_KEY=//p' /run/agenix/llm-runtime-keys 2>/dev/null)"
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
    '';

  # Forgejo Actions runner for git.2143.me, labels self-hosted and macos. A
  # LaunchAgent in john's login session: it runs whenever the MacBook is on and
  # awake (when the lid is closed, jobs wait in Forgejo until it wakes). The
  # runner was registered once for the 2143-Labs org (docs/darwin-hosts.md); its
  # token lives in agenix (secrets/forgejo-runner-mac.age, 40 characters) and its
  # UUID is recorded here, since the API assigns an opaque one. config.yaml is
  # written under ~/Library at startup so no secret reaches the nix store.
  forgejoRunnerMac = pkgs.writeShellScript "forgejo-runner-mac" ''
        set -eu
        export PATH="${lib.makeBinPath [pkgs.coreutils]}:$PATH"
        state="$HOME/Library/Application Support/forgejo-runner"
        umask 077
        mkdir -p "$state"
        cd "$state"
        cat > config.yaml <<EOF
    log:
      level: info
      job_level: info
    runner:
      capacity: 1
      labels:
        - "self-hosted:host"
        - "macos:host"
      envs:
        RUNNER_NAME: forgejo-mac
    server:
      connections:
        forgejo:
          url: https://git.2143.me/
          uuid: ae6db797-88d0-420f-a893-227e6e6f15c8
          token_url: file:/run/agenix/forgejo-runner-mac
    cache:
      enabled: true
    EOF
        exec ${pkgs.forgejo-runner}/bin/forgejo-runner daemon --config "$state/config.yaml"
  '';
in {
  imports = [./home-cli.nix];

  # Home Manager links apps as one directory symlink into the store, which
  # Spotlight and Launchpad do not index. GUI apps come from Homebrew casks
  # instead, so they land as real bundles in /Applications.
  targets.darwin.linkApps.enable = false;

  home.packages =
    (with pkgs; [
      alacritty
      #openrct2
      imagemagick
      kind
      doctl
      hcloud
      rclone
      velero
      e1s
      gdtoolkit_4
      temurin-jre-bin-21
      python3
      uv
      # Forgejo runner: rots4's steam/build-macos.sh picks the toolchain version, and
      # rustup downloads it on first use. cmake, jq and awscli2 come from home-cli.nix.
      # lowPrio: its rust-analyzer proxy would clash with the real one in this profile.
      (lib.lowPrio rustup)
      desec-dns
      pkgs-stable.yt-dlp
    ])
    ++ [omp claude inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.antigravity-cli];

  # Ollama runs as a per-user launchd agent on 127.0.0.1:11434; models live in
  # ~/.ollama, so they are outside the nix store and survive garbage collection.
  services.ollama = {
    enable = true;
    # 16 GiB unified memory: keep a single model resident, quantize the KV cache
    # and use flash attention (the same tuning Homebrew's service unit applies).
    environmentVariables = {
      OLLAMA_FLASH_ATTENTION = "1";
      OLLAMA_KV_CACHE_TYPE = "q8_0";
      OLLAMA_MAX_LOADED_MODELS = "1";
    };
  };

  # Home Manager's ollama module sets ProcessType = "Background", so launchd
  # throttles CPU and I/O: measured 18 tok/s that way versus 43 at Standard on
  # this machine. Standard is the launchd default and applies no such limits.
  launchd.agents.ollama.config.ProcessType = lib.mkForce "Standard";

  # Enabled once secrets/forgejo-runner-mac.age exists (declared in
  # darwin-macbook.nix). Register the runner and create the secret first; see
  # docs/darwin-hosts.md.
  launchd.agents.forgejo-runner = {
    enable = osConfig.age.secrets ? forgejo-runner-mac;
    config = {
      ProgramArguments = ["${forgejoRunnerMac}"];
      WorkingDirectory = "/Users/john";
      EnvironmentVariables = {
        HOME = "/Users/john";
        PATH = "/etc/profiles/per-user/john/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin";
      };
      RunAtLoad = true;
      KeepAlive = true;
      ProcessType = "Standard";
      StandardOutPath = "/Users/john/Library/Logs/forgejo-runner.log";
      StandardErrorPath = "/Users/john/Library/Logs/forgejo-runner.err.log";
    };
  };

  # Moves Deskflow back to the direct cable on re-plug and keeps its LAN
  # fallback pointed at the desktop that has the cable.
  launchd.agents.deskflow-wire-switch = {
    enable = true;
    config = {
      ProgramArguments = [(lib.getExe (pkgs.callPackage ./packages/deskflow-wire-switch.nix {}))];
      RunAtLoad = true;
      KeepAlive = true;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/deskflow-wire-switch.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/deskflow-wire-switch.log";
    };
  };

  xdg.configFile = {
    # Read at the top of .config/fish/config.fish before any platform block.
    "fish/host-profile.fish".text = ''
      set -gx DOTFILES_PROFILE personal
      set -gx DOTFILES_DARWIN_FLAKE "$HOME/dotfiles#${compName}"
    '';

    # Standalone config: the repo config imports the Linux theme-switch palette,
    # which this host does not run.
    "alacritty/alacritty.toml".text = ''
      [general]
      live_config_reload = true

      [font]
      size = 14

        [font.normal]
        family = "JetBrainsMono Nerd Font"

        [font.offset]
        x = 0
        y = -3

      [window.padding]
      x = 5
      y = 5
    '';
  };

  # Homebrew's alacritty/openrct2 casks are disabled (Gatekeeper) and a store
  # symlink is invisible to Spotlight/Launchpad. Copy the bundles so they are
  # real apps in ~/Applications.
  home.activation.installAppBundles = lib.hm.dag.entryAfter ["writeBoundary"] ''
    run mkdir -p "$HOME/Applications"
    # Earlier copies inherit read-only store permissions; make them writable
    # before replacing them.
    run chmod -R u+w "$HOME/Applications" || true
    run rm -rf "$HOME/Applications/Alacritty.app" "$HOME/Applications/OpenRCT2.app"
    run /usr/bin/ditto --noqtn ${pkgs.alacritty}/Applications/Alacritty.app "$HOME/Applications/Alacritty.app"
    # The store bundle points Contents/MacOS at a relative ../../../bin, which
    # dangles once copied; put a real executable in its place.
    run chmod -R u+w "$HOME/Applications/Alacritty.app"
    run rm -f "$HOME/Applications/Alacritty.app/Contents/MacOS"
    run mkdir -p "$HOME/Applications/Alacritty.app/Contents/MacOS"
    run cp ${pkgs.alacritty}/bin/alacritty "$HOME/Applications/Alacritty.app/Contents/MacOS/alacritty"
    run chmod u+w "$HOME/Applications/Alacritty.app/Contents/MacOS/alacritty"
    run /usr/bin/ditto --noqtn ${pkgs.openrct2}/Applications/OpenRCT2.app "$HOME/Applications/OpenRCT2.app"
  '';
}
