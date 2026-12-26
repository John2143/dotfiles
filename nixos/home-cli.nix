{
  config,
  inputs,
  pkgs,
  lib,
  pkgs-stable,
  osConfig,
  ...
}: let
  vimPluginFromGithub = repo: rev:
    pkgs.vimUtils.buildVimPlugin {
      pname = "${lib.strings.sanitizeDerivationName repo}";
      version = "HEAD";
      src = builtins.fetchGit {
        url = "https://github.com/${repo}.git";
        ref = "HEAD";
        rev = rev;
      };
    };

  # OpenBao API. The *.ts.2143.me records are split-horizon and resolve only on
  # the LAN; the Mac roams, so it gets the public hostname instead.
  openbaoAddr =
    if pkgs.stdenv.hostPlatform.isDarwin
    then "https://openbao.john2143.com"
    else "https://openbao.ts.2143.me";

  # Official Porkbun CLI: domains, DNS, SSL, email and hosting.
  # Published as a dependency-free Node bundle (dist/*.js importing only
  # node:* built-ins), so the npm tarball installs as-is — no npm install,
  # no build step. Credentials come from PORKBUN_API_KEY +
  # PORKBUN_SECRET_API_KEY in the environment, or `porkbun auth login`
  # (writes ~/.config/porkbun/config.json, mode 0600).
  porkbun = pkgs.stdenvNoCC.mkDerivation {
    pname = "porkbun-cli";
    version = "0.3.2";
    src = pkgs.fetchurl {
      url = "https://registry.npmjs.org/@porkbunllc/cli/-/cli-0.3.2.tgz";
      hash = "sha512-P1xFLCdZD2L00Mxxci7TkrmLZgfW7KFfEs1Jjct2lyTQ9KceA5WRCEInwIr1T06V+B/exFfy14xj2nfP6p8atQ==";
    };
    nativeBuildInputs = [pkgs.makeWrapper];
    dontConfigure = true;
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib/porkbun $out/bin
      cp -r dist/. $out/lib/porkbun/
      cp package.json LICENSE $out/lib/porkbun/
      makeWrapper ${pkgs.nodejs}/bin/node $out/bin/porkbun \
        --add-flags $out/lib/porkbun/index.js
      runHook postInstall
    '';
    meta = {
      description = "Official Porkbun CLI: domains, DNS, SSL, email and hosting from your terminal or a coding agent";
      homepage = "https://porkbun.com/cli";
      license = lib.licenses.mit;
      mainProgram = "porkbun";
      platforms = lib.platforms.unix;
    };
  };
in {
  imports = [
    ./modules/fish-functions.nix
    ./modules/vast-fish-functions.nix
    ./modules/omp-config.nix
    ./modules/agy-config.nix
    ./modules/vikunja-cli.nix
    ./modules/vast-profile.nix
    ./modules/language-servers.nix
    inputs.omp-secretary.homeManagerModules.default
  ];

  # Tracks which omp chats need John: status line, `prefix u` menu, alerts.
  # The ntfy topic file exists only on office/arch; elsewhere ntfy is skipped.
  programs.omp-secretary = {
    enable = true;
    ntfyUrlFile = "/run/agenix/ntfy-topic-url";
    # The test fixtures' fake `omp` uses `echo` on JSON containing `\n`; macOS
    # /bin/sh expands escapes, splitting the JSON. `printf` leaves it intact.
    # Drop this override when omp-secretary carries the fix itself.
    package = inputs.omp-secretary.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (old: {
      patches = (old.patches or []) ++ [./patches/omp-secretary-tests-printf.patch];
    });
    # It can act on every chat, so it gets a strong model: on DeepSeek Flash it
    # closed 39 chats when asked to tidy up.
    secretary.model = "anthropic/claude-opus-5-6:high";
    # Jev sorts finished replies by what they need from John; DeepSeek writes
    # one line for each: what is left, or how the chat ended. The end of every
    # finished reply goes to both.
    waiting = lib.mkIf ((osConfig.age.secrets or {}) ? llm-runtime-keys) {
      model = "litellm/openrouter/~typesafe/jev-latest";
      needModel = "litellm/deepseek/deepseek-flash:low";
    };
    # Suggests replies in the menu. Sees the end of the selected chat.
    replies.model = lib.mkIf ((osConfig.age.secrets or {}) ? llm-runtime-keys) "anthropic/claude-opus-5-6:low";
  };

  _module.args.pkgs-stable = import inputs.nixpkgs-stable {
    inherit (pkgs.stdenv.hostPlatform) system;
    inherit (config.nixpkgs) config;
  };

  # This value determines the Home Manager release that your configuration is
  # compatible with. This helps avoid breakage when a new Home Manager release
  # introduces backwards incompatible changes.
  #
  # You should not change this value, even if you update Home Manager. If you do
  # want to update the value, then make sure to first check the Home Manager
  # release notes.
  home.stateVersion = "23.11"; # Please read the comment before changing.

  # The home.packages option allows you to install Nix packages into your
  # environment.
  home.packages = with pkgs;
    [
      # cli
      btop # btop++ > bpytop > htop > top
      choose # awk replacement
      dust # df/du replacement
      ncdu # du / disk usage
      killall # like pkill
      jq
      unzip
      unrar
      dive

      # k8s
      kubecolor # kubectl color
      k9s
      argocd
      openbao # bao CLI — server address comes from BAO_ADDR below

      cargo-generate # rust project generator

      file # file info

      nodejs

      forgejo-cli
      forgejo-mcp
      porkbun # registrar/DNS at porkbun.com, defined above

      openssl

      fastfetch
      nh
      nixd
      trash-cli # bound to "rmm"
      s3cmd
      websocat
      zip
      pandoc # markdown → HTML/Typst/PDF conversion
      typst # modern LaTeX replacement for beautiful PDF rendering
      asciinema # terminal session recorder → terminals.john2143.com
      just # command runner; ships its own fish completion
      # fish completion for sunspot's HIL bench CLI (`hil`, on PATH through
      # direnv in a sunspot checkout): hil.py answers through argcomplete, so
      # this package only carries the hook, in the vendor_completions.d that
      # fish already reads from the per-user profile
      (runCommand "hil-fish-completion" { } ''
        mkdir -p $out/share/fish/vendor_completions.d
        ${python3Packages.argcomplete}/bin/register-python-argcomplete --shell fish hil \
          > $out/share/fish/vendor_completions.d/hil.fish
      '')
    ]
    ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
      gocryptfs
      gptfdisk # disk partitioning tool
      timg # image viewer
      systemctl-tui
      bind # network utilities
      k3s
      distrobox
      # polkit agent comes from Noctalia (nixos/modules/noctalia.nix)
      # add python3 to basically everything with omp on it
      python3
    ]
    ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
      ffmpeg
      mpv
      cmake
      watch
      tree
      awscli2
      kubernetes-helm
      kubectl
      go
      gopls
      protobuf
      yq-go
      htop
    ];

  # Home Manager is pretty good at managing dotfiles. The primary way to manage
  # plain files is through 'home.file'.
  home.file = {
    # # Building this configuration will create a copy of 'dotfiles/screenrc' in
    # # the Nix store. Activating the configuration will then make '~/.screenrc' a
    # # symlink to the Nix store copy.
    ".vimrc".source = ../.vimrc;


    # # You can also set the file content immediately.
    # ".gradle/gradle.properties".text = ''
    #   org.gradle.console=verbose
    #   org.gradle.daemon.idletimeout=3600000
    # '';
  };

  # Live symlink (not a store copy) so editing the repo file takes effect
  # without a rebuild. asciinema server lives in the `argo` repo
  # (apps/asciinema.yaml, workloads/asciinema/); admin panel at /admin.
  xdg.configFile = {
    "asciinema/config.toml".source = config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/dotfiles/.config/asciinema/config.toml";

    # Porkbun CLI config (API key pair). Only hosts holding the agenix secret
    # get the link; elsewhere the CLI stays unauthenticated. The CLI reads
    # this natively (`porkbun auth status`), and env vars still take priority.
    "porkbun/config.json" = lib.mkIf ((osConfig.age.secrets or {}) ? porkbun-api) {
      source = config.lib.file.mkOutOfStoreSymlink osConfig.age.secrets.porkbun-api.path;
      force = true;
    };
  };

  # Home Manager can also manage your environment variables through
  # 'home.sessionVariables'. If you don't want to manage your shell through Home
  # Manager then you have to manually source 'hm-session-vars.sh' located at
  # either
  #
  #  ~/.nix-profile/etc/profile.d/hm-session-vars.sh
  #
  # or
  #
  #  /etc/profiles/per-user/john/etc/profile.d/hm-session-vars.sh
  #

  home.sessionVariables = {
    EDITOR = "nvim";
    KUBECONFIG = "$HOME/.kube/config";
    BAO_ADDR = openbaoAddr;
    VAULT_ADDR = openbaoAddr; # Vault-compatible tooling
  };


  programs.fish = {
    enable = true;
    shellInit = builtins.readFile ../.config/fish/config.fish;
    interactiveShellInit = ''
      function __get_program_names
          ps aux | choose 10 | sort | uniq
      end

      complete -r -c mullvad-split-tunnel -a "(__get_program_names)"
    '';
    plugins = [
    ];
  };

  programs.tmux = {
    enable = true;
    extraConfig = builtins.readFile ../.tmux.conf;
    plugins = with pkgs.tmuxPlugins; [
      sensible
      # tokyo-night-tmux
      # The flavour is set from ~/.local/state/theme/current/tmux.conf, which
      # theme-switch writes; the plugin reads @catppuccin_flavor when it loads.
      {
        plugin = catppuccin;
        extraConfig = ''
          set -g @catppuccin_window_text "#W#{?#{@secretary_badge}, #{@secretary_badge},}"
          set -g @catppuccin_window_current_text "#W#{?#{@secretary_badge}, #{@secretary_badge},}"
          source-file -q ~/.local/state/theme/current/tmux.conf
        '';
      }
      # tmux-battery
      vim-tmux-navigator
      {
        plugin = resurrect;
        extraConfig = ''
          # Layout only: captured pane scrollback can hold secrets, so it never
          # reaches the disk.
          set -g @resurrect-capture-pane-contents 'off'
          # No @resurrect-processes: the built-in list (vi vim nvim emacs man less
          # more tail top htop irssi weechat mutt) comes back, which restores the
          # nvim pane and nothing else here. omp and bun are deliberately absent —
          # agents and dev servers are resumed by hand, not re-launched by a config.
          #
          # OMP agents do come back, through hooks rather than a recorded pane
          # command: `record` writes each agent pane's session file on every save
          # (continuum saves every 5 min), and `resume` sends `omp --resume <file>`
          # into the panes resurrect recreated. Panes that were plain shells had no
          # start command to replay, hence the mapping. See scripts/omp-tmux.sh.
          set -g @resurrect-hook-post-save-all '${pkgs.bash}/bin/bash ${../scripts/omp-tmux.sh} record >/dev/null 2>&1'
          set -g @resurrect-hook-post-restore-all 'nohup ${pkgs.bash}/bin/bash ${../scripts/omp-tmux.sh} resume >/dev/null 2>&1 &'
        '';
      }
      {
        plugin = continuum;
        extraConfig = ''
          # Restore on server start (the default is off) and save every 5 minutes.
          set -g @continuum-restore 'on'
          set -g @continuum-save-interval '5'
          # Must be set here, before continuum's run-shell: continuum saves only
          # through a `#(continuum_save.sh)` interpolation that it prepends to
          # status-right at load. Setting it from .tmux.conf instead (emitted after
          # every plugin) clobbered that interpolation and stopped auto-save.
          set -g status-right '#{?#{@secretary_line},#{E:@secretary_line} | ,}#{battery_status_bg} #{battery_icon} #{battery_percentage} #{battery_remain} | %H:%M:%S %a %y-%b-%d '
        '';
      }
      # set -g @plugin 'tmux-plugins/tmux-sensible'
      # set -g @plugin 'seebi/tmux-colors-solarized'
      # #set -g @plugin 'janoamaral/tokyo-night-tmux'
      # set -g @plugin 'catppuccin/tmux'
      # set -g @plugin 'tmux-plugins/tmux-battery'
      # set -g @plugin 'christoomey/vim-tmux-navigator'
    ];
  };

  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
    withRuby = true;
    withPython3 = true;
    extraConfig = ''
      source ~/.vimrc
    '';
    plugins = with pkgs.vimPlugins; [
      nvim-lspconfig
      nvim-treesitter.withAllGrammars
      # Plug 'easymotion/vim-easymotion'
      vim-easymotion
      # " niche things I use once a year
      vim-surround
      vim-fugitive
      vim-abolish
      # " useful for a work specific setup (metadata files + source files)
      # use fake shaHash for initial checkout
      (vimPluginFromGithub "derekwyatt/vim-fswitch" "94acdd8bc92458d3bf7e6557df8d93b533564491")
      # " <leader>c<Space> is the only thing I know about this but it sure does work
      nerdcommenter
      # " not sure what these two do /exactly/ just know they work
      # rust.vim
      webapi-vim

      # " better than the default, worse than fzf for browsing stuff
      nerdtree
      # " just syntax highlighting for vue/js/c
      vim-javascript
      # " fish told me to use this
      vim-fish
      # " useful for self-interrogation
      blamer-nvim
      # " make my tab do something useful when theres no LSP
      # " NOTE: don't use with neovim
      # "let g:neocomplete#enable_at_startup = 1
      # "Plug 'Shougo/neocomplete.vim'
      # "Plug 'Shougo/deoplete.nvim', { 'do': ':UpdateRemotePlugins' }
      (vimPluginFromGithub "mihaifm/bufstop" "929adfa82dca38b1834406a4a987cdf290a8d94a")

      lightline-vim

      # " Images in terminal?
      # " Plug 'edluffy/hologram.nvim'

      # Plug 'AndrewRadev/linediff.vim'
      vimspector
      # Plug 'sagi-z/vimspectorpy', { 'do': { -> vimspectorpy#update() } }

      # " :Tab
      tabular

      ctrlp-vim

      # " allows ctrl hjkl to work between both vim and tmux (also install tmux plugin)
      vim-tmux-navigator

      # " fzf is very cool. Use a LOT of [:Files, :Buf, :Rg]
      # if has("mac")
      #     set rtp+=/usr/local/opt/fzf
      # end
      # Plug 'junegunn/fzf', { 'do': { -> fzf#install() } }
      # Plug 'junegunn/fzf.vim'
      fzf-vim

      # " colorschemes
      # Plug 'altercation/vim-colors-solarized'
      vim-colors-solarized
      catppuccin-nvim

      # " rainbow parens
      {
        plugin = rainbow;
        type = "viml";
        config = "let g:rainbow_active = 1";
      }

      # " Semantic language support
      cmp-nvim-lsp
      cmp-path
      nvim-cmp
      (pkgs.vimUtils.buildVimPlugin {
        pname = "minuet-ai-nvim";
        version = "HEAD";
        src = builtins.fetchGit {
          url = "https://github.com/milanglacier/minuet-ai.nvim.git";
          ref = "HEAD";
          rev = "77d93ae9a84246be5b368251952cd03278dc557d";
        };
        # The hook loads every module before setup(), so backend modules see a
        # nil config and optional cmp/lualine need absent plugins.
        doCheck = false;
      })
      lsp_signature-nvim
      # " Only because nvim-cmp _requires_ snippets
      cmp-vsnip
      vim-vsnip
      # " Syntactic language support
      rust-vim
      # if has("mac")
      #     Plug 'tpope/vim-dispatch'
      #     Plug 'Shougo/vimproc.vim', {'do' : 'make'}
      #     Plug 'OmniSharp/omnisharp-vim' " c#
      #     let g:OmniSharp_selector_ui = 'fzf'
      #     let g:OmniSharp_server_stdio = 1
      #     let g:OmniSharp_popup = 0
      #     "let g:OmniSharp_server_path =
      # endif
      vim-go

      nvim-highlight-colors

      plenary-nvim
      crates-nvim

      refactoring-nvim
      # nixpkgs builds this from its luarocks package, and 9.2.2's bundled
      # busted suite fails against neovim 0.12.x (lsp_spec.lua: E95 "Buffer
      # with this name already exists", then "Invalid 'buf'"); that failure
      # takes the whole system build with it. Same upstream tree, same
      # require-check, minus the rockspec test harness.
      (pkgs.vimUtils.buildVimPlugin {
        pname = "rustaceanvim";
        version = "9.2.2";
        src = pkgs.fetchzip {
          url = "https://github.com/mrcjkb/rustaceanvim/archive/refs/tags/v9.2.2.zip";
          sha256 = "1ygwwxd4vn6q0mi5qhyzaylq9jpyjqz9w29ck1xf4p58zbdk2ysw";
        };
        checkInputs = [neotest];
      })
      vim-which-key
      #(vimPluginFromGithub "frankroeder/parrot.nvim" "c992483dd0cf9d7481b55714d52365d1f7a66f91")
    ];
  };

  programs.gpg = {
    enable = true;
    scdaemonSettings = {
      disable-ccid = "";
      disable-pcsc = "";
    };
  };

  programs.git = {
    enable = true;
    signing.format = "openpgp";
    settings = {
      user = {
        email = "john@john2143.com";
        name = "John Schmidt";
        signingkey = "${config.home.homeDirectory}/.ssh/${
          if builtins.elem osConfig.networking.hostName ["arch" "office" "macbook"]
          then "id_ed25519.pub"
          else "id_github_sign.pub"
        }";
      };
      gpg = {
        format = "ssh";
      };
      push = {
        default = "current";
      };
      color = {
        ui = "always";
      };
      alias = {
        tree = "log --oneline --decorate --all --graph";
        hist = "log --pretty=format:'%h %ad | %s%d [%an]' --graph --date=short";

        co = "checkout";
        cod = "checkout develop";
        com = "checkout master";
        coa = "checkout main";
        cos = "checkout staging";

        bb = "checkout -t -b";
        br = "branch";

        s = "status";
        st = "status";
        sts = "status -s";
        ss = "status -s";

        mf = "merge --no-ff";

        adl = "add -A";

        ci = "commit -S";
        cim = "commit -S -m";
        cia = "commit -S -a";
        ciam = "commit -S -a -m";
        caim = "commit -S -a -m";
        cima = "commit -S --amend -m";

        pushb = "push -u origin HEAD";
        psuh = "push";

        dh = "diff HEAD";

        ignore = "!nvim .git/info/exclude";
        unignore = "update-index --no-assume-unchanged";
        ignored = "git ls-files -v | grep '^[[:lower:]]'";
      };
      url = {
        "git@github.com" = {
          insteadOf = "gh";
        };
      };
      core = {
      };
      pull = {
        ff = "only";
      };
      merge = {
        tool = "nvimdiff";
        conflictstyle = "zdiff3";
      };
      rerere = {
        enabled = true;
      };
      column = {
        ui = "auto";
      };
      branch = {
        sort = "-committerdate";
      };
      commit = {
        verbose = true;
        gpgsign = true;
      };
      tag = {
        gpgsign = true;
      };
    };
  };

  ## # https://starship.rs/config
  ## "$schema" = 'https://starship.rs/config-schema.json'
  ## format = """
  ## $shell$time\
  ## $username$hostname\
  ## $directory$nix_shell\
  ## $git_branch$git_commit$git_state$git_status\
  ## $python\
  ## $kubernetes\
  ## $aws\
  ## $status$cmd_duration$jobs\
  ## $line_break\
  ## $character
  ## """
  ##
  ## #add_newline = true
  ##
  ## # Replace the '❯' symbol in the prompt with '➜'
  ## [character] # The name of the module we are configuring is 'character'
  ## success_symbol = '[\$](bold green)' # The 'success_symbol' segment is being set to '➜' with the color 'bold green'
  ## error_symbol = '[\$](bold red)' # The 'success_symbol' segment is being set to '➜' with the color 'bold green'
  ## vimcmd_symbol = '[\$](bold white bg:#ff1493)'
  ##
  ## [directory]
  ## truncation_length = 3
  ## truncate_to_repo = false
  ## fish_style_pwd_dir_length = 2
  ## style = "green"
  ##
  ## [git_branch]
  ## format = '[$symbol$branch(:$remote_branch)]($style)'
  ## style = 'purple'
  ## ignore_branches = []
  ## #symbol = ' '
  ## symbol = ''
  ##
  ## [git_commit]
  ## format = '[#$hash$tag]($style) '
  ## tag_symbol = ''
  ## style = 'purple'
  ##
  ## [git_status]
  ## style = 'purple'
  ## stashed = ''
  ##
  ## [hostname]
  ## ssh_only = false
  ## format = '[@](fg:#666666)[$hostname](bold white) '
  ## trim_at = ''
  ##
  ## [status]
  ## format = '[$status](bold red) '
  ## disabled = false
  ##
  ## [username]
  ## style_user = 'bold white'
  ## format = '[$user]($style)'
  ## show_always = true
  ##
  ## [python]
  ## format = '([🐍](yellow)[$virtualenv]($style) )'
  ## style = "cyan"
  ##
  ## [shell]
  ## disabled = true
  ## fish_indicator = ''
  ## format = '[$indicator ]($style)'
  ##
  ## [cmd_duration]
  ## format = '[$duration]($style) '
  ## min_time = 5000
  ##
  ## [jobs]
  ## number_threshold = 1
  ##
  ## [time]
  ## disabled = false
  ## style = "fg:#777777"
  ## format = '[$time]($style) '
  ##
  ## [nix_shell]
  ## format = '[$symbol$state]($style) '
  ## #symbol = '❄️'
  ## symbol = '*'
  ## style = 'bold blue'
  ## impure_msg = ''
  ## pure_msg = ''
  ## unknown_msg = ''
  ##
  ##
  ## [kubernetes]
  ## format = '[⛵$context](dimmed cyan) '
  ## disabled = false
  ##
  ## [aws]
  ## format = '[$symbol($profile )(\($region\) )]($style)'
  ## style = 'bold blue'
  ## symbol = ''#'🅰 '
  ## [aws.region_aliases]
  ## us-east-1 = 'ue1'
  ## [aws.profile_aliases]
  ## "wbd-syndication-dev-/wbd-syndication-developer" = 'wbd-synd-dev'
  ## "aws-aio-eks-poc2-/AWSAdmin" = 'eks-poc2'
  ## "aws-aio-eks-poc1-/AWSAdmin" = 'eks-poc1'
  ## "wbd-ms-rally-dev-/ms-rally-developer" = 'ms-rally-dev'
  ##
  ##
  ## [[kubernetes.contexts]]
  ## context_pattern = "kind-(?P<cluster>.+)"
  ## context_alias = "kind-$cluster"
  ##
  ## [[kubernetes.contexts]]
  ## context_pattern = "(?P<cluster>[\\w-]+):(?P<account>\\d+):(?P<name>[\\w-]+)"
  ## context_alias = "aws-$cluster"
  ##
  ## [[kubernetes.contexts]]
  ## context_pattern = "default"
  ## context_alias = "home"
  ##
  ## #[[kubernetes.contexts]]
  ## #context_pattern = ".+"
  ## #context_alias = "yipee"
  programs.starship = {
    enable = true;
    settings = {
      add_newline = true;
      format = "$shell$time$username$hostname$directory$nix_shell$git_branch$git_commit$git_state$git_status$python$kubernetes$aws$status$cmd_duration$jobs$line_break$character";
      character = {
        success_symbol = "[\\$](bold green)";
        error_symbol = "[\\$](bold red)";
        vimcmd_symbol = "[\\$](bold white bg:#ff1493)";
      };
      directory = {
        truncation_length = 3;
        truncate_to_repo = false;
        fish_style_pwd_dir_length = 2;
        style = "green";
      };
      git_branch = {
        format = "[$symbol$branch(:$remote_branch)]($style)";
        style = "purple";
        ignore_branches = [];
        symbol = "";
      };
      git_commit = {
        format = "[#$hash$tag]($style) ";
        tag_symbol = "";
        style = "purple";
      };
      git_status = {
        style = "purple";
        stashed = "";
      };
      hostname = {
        ssh_only = false;
        format = "[@](bright-black)[$hostname](bold) ";
        trim_at = "";
      };
      status = {
        format = "[$status](bold red) ";
        disabled = false;
      };
      username = {
        style_user = "bold";
        format = "[$user]($style)";
        show_always = true;
      };
      python = {
        format = "([🐍](yellow)[$virtualenv]($style) )";
        style = "cyan";
      };
      shell = {
        disabled = true;
        fish_indicator = "";
        format = "[$indicator ]($style)";
      };
      cmd_duration = {
        format = "[$duration]($style) ";
        min_time = 5000;
      };
      jobs = {
        number_threshold = 1;
      };
      time = {
        disabled = false;
        style = "bright-black";
        format = "[$time]($style) ";
      };
      nix_shell = {
        format = "[$symbol$state]($style) ";
        symbol = "*";
        style = "bold blue";
        impure_msg = "";
        pure_msg = "";
        unknown_msg = "";
      };
      kubernetes = {
        format = "[⛵$context](dimmed cyan) ";
        disabled = false;
      };
      aws = {
        format = "[$symbol($profile )(\($region\) )]($style)";
        style = "bold blue";
        symbol = "";
        region_aliases = {
          "us-east-1" = "ue1";
        };
        profile_aliases = {
          "wbd-syndication-dev-/wbd-syndication-developer" = "wbd-synd-dev";
          "aws-aio-eks-poc2-/AWSAdmin" = "eks-poc2";
          "aws-aio-eks-poc1-/AWSAdmin" = "eks-poc1";
          "wbd-ms-rally-dev-/ms-rally-developer" = "ms-rally-dev";
        };
      };
    };
  };

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };

  programs.fzf = {
    enable = true;
    enableFishIntegration = true;
    defaultCommand = "fd --type f --hidden --follow --exclude .git";
    # 16 = the terminal palette (alacritty normal/bright), so fzf follows the mode.
    defaultOptions = ["--height 40%" "--border" "--color=16"];
    fileWidget = {
      command = "fd --type f --hidden --follow --exclude .git";
      options = ["--preview 'bat --color=always --style=numbers --line-range=:500 {}'"];
    };
    changeDirWidget = {
      command = "fd --type d --hidden --follow --exclude .git";
    };
    # Atuin owns Ctrl-R for history search; explicitly disable fzf's
    # history widget to avoid the conflict warning.
    historyWidget.command = "";
  };

  programs.zoxide = {
    enable = true;
    enableFishIntegration = true;
  };

  programs.bat = {
    enable = true;
    config = {
      style = "numbers,changes,header";
    };
  };

  programs.eza = {
    enable = true;
    enableFishIntegration = true;
    icons = "auto";
    git = true;
  };

  programs.ripgrep = {
    enable = true;
    arguments = [
      "--smart-case"
      "--hidden"
      "--glob=!.git"
    ];
  };

  programs.fd = {
    enable = true;
    hidden = true;
    ignores = [".git/" "node_modules/" ".direnv/"];
  };

  programs.gh = {
    enable = true;
    settings = {
      git_protocol = "ssh";
      editor = "nvim";
    };
  };

  programs.delta = {
    enable = true;
    enableGitIntegration = true;
    options = {
      navigate = true;
      side-by-side = true;
      line-numbers = true;
    };
  };

  programs.atuin = {
    enable = true;
    enableFishIntegration = true;
    settings = {
      auto_sync = false;
      search_mode = "fuzzy";
      filter_mode = "global";
      style = "compact";
    };
  };

  programs.nix-index = {
    enable = true;
    enableFishIntegration = true;
  };
}
