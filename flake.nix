{
  inputs = {
    #nixpkgs.url = "github:John2143/nixpkgs/johnpkgs";
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";
    nixpkgs-stable.url = "https://channels.nixos.org/nixos-26.05/nixexprs.tar.zst";
    # Bleeding edge, for single packages only (`pkgs-master.<name>`). Hydra may not have built a
    # master package yet, so whatever comes from here can compile locally. Never base a host on it.
    nixpkgs-master.url = "github:NixOS/nixpkgs/master";
    # Raspberry Pi board support (firmware partition, config.txt, u-boot
    # chainload). Pinned: it only feeds the SD image outputs below.
    nixos-hardware = {
      url = "github:NixOS/nixos-hardware/0837393fc236f9decb96b58db40e637cef852410";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    llm-agents = {
      url = "github:numtide/llm-agents.nix";
    };

    # The ROTS render worker's module (services.rots-render). The repo is private on Forgejo
    # (git.2143.me), so ssh (CI: the read-only deploy key dotfiles-fleet-rots4); and
    # deliberately no `inputs.nixpkgs.follows` - the worker is built against rots4's own pinned
    # nixpkgs, and following this flake's would rebuild it on a set it was never tested on.
    rots4 = {
      url = "git+ssh://git@git.2143.me/2143-Labs/rots4";
    };

    claude-code-nix = {
      url = "github:sadjow/claude-code-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    hyprcap = {
      url = "github:alonso-herreros/hyprcap";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The omp fork. Branch `john` carries the NixOS portability fixes, the
    # secret-paste freeze fix and OpenBao-backed named secrets; `flake.lock`
    # pins the exact revision, so a rebuild only moves when the lock is
    # refreshed. The released `nixpkgs-master.omp` knows none of that.
    oh-my-pi = {
      url = "github:John2143/oh-my-pi/john";
      inputs.nixpkgs.follows = "nixpkgs";
      # bun2nix builds its cache-entry-creator with zig_0_15, which fails on
      # Darwin under nixpkgs' clang 23 (incompatible pointer types in stage1).
      # nixpkgs-stable still builds 0.15.2 with clang 21 and is substitutable.
      inputs.bun2nix.inputs.nixpkgs.follows = "nixpkgs-stable";
    };

    waytop = {
      url = "github:vevota/waytop";
      flake = false;
    };

    # Noctalia community plugins (pozzoo/hassio). A pinned non-flake input rather than a
    # git plugin source: the shell never clones at runtime and `nix flake update` moves it.
    noctalia-community = {
      url = "github:noctalia-dev/community-plugins";
      flake = false;
    };

    node-rally-tools = {
      url = "git+https://git.2143.me/John2143/node-rally-tools";
    };

    timestone-lobby-watcher = {
      url = "git+https://git.2143.me/2143-Labs/timestone-lobby-watcher";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    autoclicker = {
      url = "path:./autoclicker";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    screen-control = {
      url = "path:./screen-control";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-darwin = {
      url = "github:LnL7/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    voxtype = {
      url = "github:peteonrails/voxtype/dev";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    omp-secretary = {
      url = "git+https://git.2143.me/John2143/omp-secretary";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = {
    nixpkgs,
    agenix,
    waytop,
    voxtype,
    ...
  } @ inputs: let
    system = "x86_64-linux";
    my-keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOktI2Vry/5fbhZiG35o5mf7w3dnaTEDqkRJVM07cu3a john@arch"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFVckq0oXyXkxiLo39typ6PR039XrLwze/Cb0PZaTzmi john@office"
      "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBHjc0NNrHCwjrBUvUByFoFPW9vKGVFsWVD6LoKp1FLtNaIjyigMTYXoCKZSNNguKdNwUiyqKIZfCExZmgc3Cccw= iphone"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPqCbYtG3irr037WTxZ563wWcRE+atjKjBshU7Opf1oU john@macbook-id_ed25519"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEA/G5ViHM6QvhyOgpFkUou/M5Hc6JNxOrDVmiNFp1HJ fleet-deploy-ci" # CI deploy key, see .github/workflows/fleet-deploy.yml
    ];

    # mkHost name modules → { name = <config>; "vm-<name>" = <vm-config>; }
    # Every host defined this way automatically gets a runnable VM variant.
    # Usage: nix run .#nixosConfigurations.vm-<name>.config.system.build.vm
    mkHost = {
      name,
      modules,
    }: let
      base = {
        inherit system;
        specialArgs = {
          inherit inputs;
          compName = name;
          sshKeys = my-keys;
        };
        modules =
          [
            inputs.home-manager.nixosModules.default
            agenix.nixosModules.default
            ./nixos/modules/crash-capture.nix
            ./nixos/modules/ipv6-pmtu-guard.nix
            ./nixos/modules/firewall-reload-safety.nix
            ./nixos/modules/swap-tuning.nix
            {
              system.configurationRevision = inputs.self.rev or inputs.self.dirtyRev or null;
            }
          ]
          ++ modules;
      };
      vmOverride = {
        config,
        lib,
        ...
      }: {
        # Only override GPU drivers if X11/Wayland is enabled
        services.xserver.videoDrivers =
          lib.mkIf config.services.xserver.enable
          (lib.mkForce ["modesetting"]);
        services.tailscale.enable = lib.mkForce false;
        virtualisation.vmVariant = {
          virtualisation = {
            memorySize = 8192;
            cores = 4;
            graphics = true;
            resolution = {
              x = 1920;
              y = 1080;
            };
          };
          users.users.john.initialPassword = "john";
        };
      };
    in {
      ${name} = nixpkgs.lib.nixosSystem base;
      "vm-${name}" = nixpkgs.lib.nixosSystem (base
        // {
          specialArgs = base.specialArgs // {compName = "vm-${name}";};
          modules = base.modules ++ [vmOverride];
        });
    };

    # A voter of the US platform cluster (plan: us-platform-cluster-plan.md).
    # Servers, not workstations: no home-manager, no tailscale, no GPU and no
    # `vm-` variant (mkHost's variant adds a `john` user that these hosts do
    # not have, and a VM cannot be disko-installed anyway). nixos-anywhere
    # installs them onto a real disk in phase 1.
    mkPlatformHost = name: let
      node =
        (import ./nixos/platform/nodes.nix).${name}
        or (throw "unknown platform host: ${name} (see nixos/platform/nodes.nix)");
    in
      nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = {
          inherit inputs;
          compName = name;
          # Finding M6: the iPhone key stays off the platform hosts; the CI deploy key
          # (fleet-deploy-ci) is allowed because fleet-deploy.yml deploys them.
          sshKeys = builtins.filter
            (k: !(nixpkgs.lib.hasSuffix "iphone" k))
            my-keys;
        };
        modules = [
          agenix.nixosModules.default
          inputs.disko.nixosModules.default
          ./nixos/platform/base.nix
          ./nixos/platform/wg-plat.nix
          ./nixos/platform/k3s.nix
          ./nixos/modules/firewall-reload-safety.nix
          ./nixos/platform/wg-home.nix
          ./nixos/platform/gvisor.nix
          ./nixos/platform/edge.nix
          ./nixos/platform/sunspot-udp.nix
          ./nixos/platform/voice.nix
          ./nixos/platform/openbao-seal.nix
          ./nixos/platform/apiserver-oidc.nix
          ./nixos/platform/tailnet.nix
          ./nixos/platform/tenant-registry.nix
          ./nixos/cluster/modules/disko.nix
          ./nixos/cluster/modules/ssh.nix
          # Provenance for the generation: same expression mkHost uses.
          {system.configurationRevision = inputs.self.rev or inputs.self.dirtyRev or null;}
          {custom.platform = node;}
        ];
      };
  in rec {
    formatter.x86_64-linux = nixpkgs.legacyPackages.${system}.alejandra;
    formatter.aarch64-darwin = nixpkgs.legacyPackages.aarch64-darwin.alejandra;

    nixosConfigurations =
      (mkHost {
        name = "office";
        modules = [
          inputs.disko.nixosModules.default
          ./nixos/modules/disko_office.nix
          ./nixos/shared-cli-configuration.nix
          ./nixos/shared-configuration.nix
          ./nixos/shared-games-configuration.nix
          ./nixos/office-configuration.nix
          ./nixos/modules/greetd-login.nix
          inputs.rots4.nixosModules.render
          ./nixos/modules/ipad-display.nix
          ./nixos/modules/deskflow.nix
          ./nixos/modules/rclone-gdrive.nix
          ./nixos/modules/macbook-link.nix
          ./nixos/modules/fleet-patching.nix
          ./nixos/firejail-desktop.nix
          ./nixos/modules/k3s-agent.nix
          ./nixos/modules/restic-backup.nix
          ./nixos/modules/nas-mounts.nix
          ./nixos/tailmix.nix
          ./nixos/modules/hil-host.nix

          ./nixos/modules/attic.nix

          ./nixos/modules/remote-builders.nix

          ./nixos/modules/waybar-popup.nix
          ./nixos/modules/observability-agent.nix
          ./nixos/modules/nixos-metrics.nix

          {
            services.observability-agent.enable = true;
            services.nixos-metrics.enable = true;
          }
        ];
      })
      // (mkHost {
        name = "arch";
        modules = [
          inputs.disko.nixosModules.default
          ./nixos/modules/disko_arch.nix
          ./nixos/shared-cli-configuration.nix
          ./nixos/shared-configuration.nix
          ./nixos/shared-games-configuration.nix
          ./nixos/arch-configuration.nix
          ./nixos/modules/greetd-login.nix
          ./nixos/modules/ipad-display.nix
          ./nixos/modules/deskflow.nix
          ./nixos/modules/rclone-gdrive.nix
          ./nixos/modules/macbook-link.nix
          ./nixos/firejail-desktop.nix
          ./nixos/modules/k3s-server.nix
          ./nixos/modules/restic-backup.nix
          ./nixos/modules/nas-mounts.nix
          ./nixos/modules/basestation.nix
          ./nixos/tailmix.nix
          ./nixos/modules/hil-host.nix

          ./nixos/modules/attic.nix

          ./nixos/modules/remote-builders.nix
          ./nixos/modules/waybar-popup.nix
          ./nixos/modules/keybind.nix
          ./nixos/modules/observability-agent.nix
          ./nixos/modules/nixos-metrics.nix

          {
            services.observability-agent.enable = true;
            services.nixos-metrics.enable = true;
            services.observability-agent.enableNvidiaGpu = true;
          }
        ];
      })
      // (mkHost {
        name = "closet";
        modules = [
          ./nixos/shared-cli-configuration.nix
          ./nixos/closet-configuration.nix
          ./nixos/modules/k3s-server.nix
          ./nixos/modules/longhorn-host.nix
          ./nixos/modules/restic-backup.nix
          ./nixos/modules/nas-mounts.nix
          ./nixos/tailscale.nix

          ./nixos/modules/attic.nix

          ./nixos/modules/remote-builders.nix
          ./nixos/modules/observability-agent.nix
          ./nixos/modules/nixos-metrics.nix

          {
            services.observability-agent.enable = true;
            services.nixos-metrics.enable = true;
          }
        ];
      })
      // (mkHost {
        name = "pite";
        modules = [
          ./nixos/shared-cli-configuration.nix
          ./nixos/remote-cli-config.nix
          ./nixos/modules/k3s-agent.nix
          ./nixos/tailscale.nix

          ./nixos/modules/attic.nix
          ./nixos/modules/remote-builders.nix
          ./nixos/pite-canary.nix
          ./nixos/modules/observability-agent.nix
          ./nixos/modules/nixos-metrics.nix

          {
            services.observability-agent.enable = true;
            services.nixos-metrics.enable = true;
          }
        ];
      })
      // (mkHost {
        name = "aman";
        modules = [
          ./nixos/shared-cli-configuration.nix
          ./nixos/remote-cli-config.nix
          ./nixos/tailscale.nix
          ./nixos/modules/hil-host.nix

          # No mullvad.nix: aman is a Sunspot test host (hil-host.nix), not a
          # VPN exit. Adding it re-enables the firewall override plus the
          # reboot-on-failure watchdog. No attic.nix: aman cannot reach the cache
          # or decrypt its push token.

          ({...}: {
            services.avahi = {
              settings.reflector.enable-reflector = true;
              # aman is a Pi 3B+: its Ethernet is the USB lan78xx, named
              # enu1u1u1 (end0 is the Pi 4 name). Keep both so the reflector
              # works on either board.
              settings.server.allow-interfaces = ["end0" "enu1u1u1" "wlan0"];
            };
          })
          ./nixos/modules/observability-agent.nix
          ./nixos/modules/nixos-metrics.nix

          {
            services.observability-agent.enable = true;
            services.nixos-metrics.enable = true;
          }
        ];
      })
      // (mkHost {
        name = "vpin";
        modules = [
          ./nixos/shared-cli-configuration.nix
          ./nixos/remote-cli-config.nix
          ./nixos/tailscale.nix
          ./nixos/modules/mullvad.nix

          ./nixos/modules/attic.nix
          ./nixos/modules/remote-builders.nix
          ./nixos/modules/observability-agent.nix
          ./nixos/modules/nixos-metrics.nix

          {
            services.observability-agent.enable = true;
            services.nixos-metrics.enable = true;
          }
          {
            services.tailscale.extraUpFlags = ["--hostname=mullvad-us-vpin-deccam"];
          }
          # BCM2835 hardware watchdog + panic=10; see nixos/modules/crash-capture.nix.
          ({lib, ...}: {
            custom.crashCapture = {
              enable = true;
              notify = false; # no ntfy-topic-url secret on this host
            };
            # crash-capture syncs journald every 1s; on an SD card 30s is the better trade.
            services.journald.settings.Journal.SyncIntervalSec = lib.mkForce "30s";
            # crash-capture.nix relies on panic_on_oops=1; the Pi kernel defaults to 0.
            boot.kernel.sysctl."kernel.panic_on_oops" = 1;
          })
        ];
      })
      // (mkHost {
        name = "term";
        modules = [
          ./nixos/shared-cli-configuration.nix
          ./nixos/shared-configuration.nix
          ./nixos/security-configuration.nix
          ./nixos/modules/term-kiosk.nix
          ./nixos/tailscale.nix

          ./nixos/modules/attic.nix
          ./nixos/modules/observability-agent.nix
          ./nixos/modules/nixos-metrics.nix

          {
            services.observability-agent.enable = true;
            services.nixos-metrics.enable = true;
            # term's host key is deliberately not a recipient of
            # attic-push-token, so it cannot authenticate a push. It is also
            # a 4 GB Pi that builds almost nothing. Keep the read-side
            # substituter, drop the hook and the token it needs.
            attic.pushHook.enable = false;
            attic.pushToken.enable = false;
          }
        ];
      })
      // (mkHost {
        name = "secu";
        modules = [
          inputs.disko.nixosModules.default
          ./nixos/shared-cli-configuration.nix
          ./nixos/shared-configuration.nix
          ./nixos/secu-configuration.nix
          ./nixos/modules/disko_secu.nix
          ./nixos/modules/restic-backup.nix
          ./nixos/modules/nas-mounts.nix
          ./nixos/tailscale.nix
          ## POST-INSTALL: uncomment after TPM enrollment ##
          ./nixos/modules/secu-post-install.nix

          ./nixos/modules/attic.nix

          ./nixos/modules/remote-builders.nix
          ./nixos/modules/observability-agent.nix
          ./nixos/modules/nixos-metrics.nix

          {
            services.observability-agent.enable = true;
            services.nixos-metrics.enable = true;
          }
        ];
      })
      // (mkHost {
        name = "nas";
        modules = [
          inputs.disko.nixosModules.default
          ./nixos/shared-cli-configuration.nix
          ./nixos/nas-configuration.nix
          ./nixos/modules/k3s-server.nix
          ./nixos/modules/disko_nas.nix
          ./nixos/tailscale.nix

          ./nixos/modules/attic.nix

          ./nixos/modules/remote-builders.nix
          ./nixos/modules/observability-agent.nix
          ./nixos/modules/nixos-metrics.nix

          {
            services.observability-agent.enable = true;
            services.nixos-metrics.enable = true;
            # This host serves the cache; a push hook would feed it to itself.
            attic.pushHook.enable = false;
          }
        ];
      })
      // (mkHost {
        name = "big";
        modules = [
          inputs.disko.nixosModules.default
          ./nixos/shared-cli-configuration.nix
          ./nixos/big-configuration.nix
          ./nixos/modules/disko_big.nix
          ./nixos/tailscale.nix
          # big is the remote builder every desktop delegates to, so its
          # builds are the ones that otherwise never reach the cache.
          ./nixos/modules/attic.nix

          ./nixos/modules/big-post-install.nix
          ./nixos/modules/observability-agent.nix
          ./nixos/modules/nixos-metrics.nix

          {
            services.observability-agent.enable = true;
            services.nixos-metrics.enable = true;
          }
        ];
      })
      // (mkHost {
        name = "github";
        modules = [
          inputs.disko.nixosModules.default
          ./nixos/shared-cli-configuration.nix
          ./nixos/github-configuration.nix
          ./nixos/modules/disko_github.nix
          ./nixos/tailscale.nix

          ./nixos/modules/attic.nix
          ./nixos/modules/observability-agent.nix
          ./nixos/modules/nixos-metrics.nix

          {
            services.observability-agent.enable = true;
            services.nixos-metrics.enable = true;
          }
        ];
      })
      // (mkHost {
        name = "steam";
        modules = [
          inputs.disko.nixosModules.default
          ./nixos/shared-cli-configuration.nix
          ./nixos/steam-configuration.nix
          ./nixos/modules/disko_steam.nix
          ./nixos/modules/nixos-metrics.nix
          ({...}: {
            services.nixos-metrics.enable = true;
          })
        ];
      })
      // (mkHost {
        name = "mirror";
        modules = [
          ./nixos/shared-cli-configuration.nix
          ./nixos/mirror-configuration.nix
          ./nixos/tailscale.nix
          ./nixos/modules/observability-agent.nix
          ./nixos/modules/nixos-metrics.nix

          {
            services.observability-agent.enable = true;
            services.nixos-metrics.enable = true;
          }
        ];
      })
      // {
        plat-bos = mkPlatformHost "plat-bos";
        plat-home = mkPlatformHost "plat-home";
        plat-nyc = mkPlatformHost "plat-nyc";
      }
      // {
        installer = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = {
            inherit inputs;
            compName = "installer";
            sshKeys = my-keys;
          };
          modules = [
            inputs.home-manager.nixosModules.default
            agenix.nixosModules.default
            ./nixos/shared-cli-configuration.nix
            ./nixos/modules/user-john.nix
            ./nixos/modules/firewall-reload-safety.nix
            ({modulesPath, ...}: {
              imports = [
                (modulesPath + "/installer/cd-dvd/installation-cd-minimal.nix")
              ];
              home-manager.users."john" = import ./nixos/home-cli.nix;
              users.users."john".openssh.authorizedKeys.keys = my-keys;
            })
          ];
        };
      }
      // {
        vm-tailmix-test = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = {inherit inputs;};
          modules = [
            ({modulesPath, pkgs, ...}: {
              imports = [
                ./nixos/modules/tailmix-linux.nix
                (modulesPath + "/virtualisation/qemu-vm.nix")
              ];
              services.tailmix = {
                enable = true;
                profiles = ["home"];
                defaultDnsProfile = "home";
              };
              services.k3s = {
                enable = true;
                role = "server";
                disable = ["traefik" "servicelb"];
              };
              environment.etc."rancher/k3s/resolv.conf".text = "nameserver 100.100.100.100\n";
              systemd.services.k3s.environment.K3S_RESOLV_CONF = "/etc/rancher/k3s/resolv.conf";
              networking.firewall = {
                enable = true;
                trustedInterfaces = ["tailscale0"];
                interfaces.cni0 = {
                  allowedUDPPorts = [53];
                  allowedTCPPorts = [53];
                };
              };
              environment.systemPackages = [pkgs.dnsmasq];
              services.openssh = {
                enable = true;
                settings.PasswordAuthentication = true;
              };
              users.users.john = {
                isNormalUser = true;
                extraGroups = ["wheel"];
                initialPassword = "john";
                openssh.authorizedKeys.keys = my-keys;
              };
              virtualisation = {
                memorySize = 4096;
                cores = 2;
                graphics = false;
                forwardPorts = [
                  {
                    from = "host";
                    host.port = 2222;
                    guest.port = 22;
                  }
                ];
              };
              system.stateVersion = "25.11";
            })
          ];
        };
      };

    packages.x86_64-linux.tailmix =
      nixpkgs.legacyPackages.x86_64-linux.callPackage ./nixos/packages/tailmix.nix {};
    packages.aarch64-darwin.tailmix =
      nixpkgs.legacyPackages.aarch64-darwin.callPackage ./nixos/packages/tailmix.nix {};

    packages.x86_64-linux.installer = nixosConfigurations.installer.config.system.build.isoImage;
    packages.x86_64-linux.waytop = nixpkgs.legacyPackages.x86_64-linux.callPackage ./nixos/waytop.nix {
      src = waytop;
    };
    packages.x86_64-linux.frigate-genai-genai-image =
      (import ./nixos/modules/frigate-genai-config.nix {
        inherit (nixpkgs.legacyPackages.${system}) pkgs lib;
      }).frigateGenaiGenaiImage;
    packages.x86_64-linux.frigate-genai-ffmpeg-image =
      (import ./nixos/modules/frigate-genai-config.nix {
        inherit (nixpkgs.legacyPackages.${system}) pkgs lib;
      }).frigateGenaiFfmpegImage;

    packages.x86_64-linux.litellm-configmap = let
      inherit (nixpkgs) lib;
      yunwuModels = import ./nixos/modules/yunwu-models.nix {inherit (nixpkgs) lib;};
      yunwuSection = yunwuModels.toLitellmYaml yunwuModels.models;
      pkgs = nixpkgs.legacyPackages.${system};
      configContent = ''
        general_settings:
          master_key: "os.environ/LITELLM_MASTER_KEY"
          store_model_in_db: true
          store_prompts_in_spend_logs: true
        model_list:
          # Local Ollama (office)
          - model_name: "ollama/huihui_ai/qwen3-vl-abliterated:8b"
            litellm_params:
              model: "ollama/huihui_ai/qwen3-vl-abliterated:8b"
              api_base: "http://office.ts.2143.me:11434"
          - model_name: "ollama/*"
            litellm_params:
              model: "ollama/*"
              api_base: "http://office.ts.2143.me:11434"
          # Google Gemini
          - model_name: "gemini/*"
            litellm_params:
              model: "gemini/*"
              api_key: "os.environ/GEMINI_API_KEY"
          # DeepSeek
          - model_name: "deepseek/*"
            litellm_params:
              model: "deepseek/*"
              api_key: "os.environ/DEEPSEEK_API_KEY"
          # Anthropic (Claude)
          - model_name: "anthropic/*"
            litellm_params:
              model: "anthropic/*"
              api_key: "os.environ/ANTHROPIC_API_KEY"
          # OpenAI
          - model_name: "openai/*"
            litellm_params:
              model: "openai/*"
              api_key: "os.environ/OPENAI_API_KEY"
          # OpenRouter
          - model_name: "openrouter/*"
            litellm_params:
              model: "openrouter/*"
              api_key: "os.environ/OPENROUTER_API_KEY"
          # Yunwu
        ${yunwuSection}
          # Yunwu fast
          - model_name: "yunwu/fast/*"
            litellm_params:
              model: "openai/*"
              api_key: "os.environ/YUNWU_FAST_API_KEY"
              api_base: "https://yunwu.ai/v1"
          # Yunwu Official
          - model_name: "yunwu/official/*"
            litellm_params:
              model: "openai/*"
              api_key: "os.environ/YUNWU_OFFICIAL_API_KEY"
              api_base: "https://yunwu.ai/v1"

        litellm_settings:
          drop_params: true
          set_verbose: false
          cache: true
          cache_params:
            type: redis
            host: litellm-redis
            port: "6379"
      '';
      indent4 = lines:
        lib.concatMapStrings (line: "    ${line}\n") (lib.splitString "\n" lines);
    in
      pkgs.writeText "configmap.yaml" (''
          apiVersion: v1
          kind: ConfigMap
          metadata:
            labels:
              app: litellm
            name: litellm-config
          data:
            config.yaml: |
        ''
        + indent4 configContent);

    # Build artifacts, not deployable hosts. nixos-hardware supplies the Pi
    # firmware partition, config.txt rendering and the u-boot chainload; the
    # generic kernel is kept because the aarch64 kernel already ships the
    # bcm2837/2711 device trees and term runs it, avoiding a from-source build.
    # Boots the Pi 3B and 3B+ alike. Build: nix build .#images.aman-sd
    images = let
      amanImage = nixosConfigurations.aman.extendModules {
        modules = [
          inputs.nixos-hardware.nixosModules.raspberry-pi-3
          "${inputs.nixpkgs}/nixos/modules/installer/sd-card/sd-image-aarch64.nix"
          ({
            lib,
            pkgs,
            ...
          }: {
            boot.kernelPackages = lib.mkForce pkgs.linuxPackages;
            hardware.raspberry-pi.firmware.uboot.enable = true;
            # uboot.enable defaults this to false so u-boot passes on the
            # firmware's vendor DTB, which suits nixos-hardware's vendor
            # kernel. The mainline kernel above does not bind that DTB's USB
            # node ("brcm,bcm2708-usb"), so the 3B+ came up with no USB and no
            # Ethernet. FDTDIR makes u-boot load the generation's mainline
            # broadcom/bcm2837-rpi-3-b{,-plus}.dtb instead, as aman's deployed
            # config already does.
            boot.loader.generic-extlinux-compatible.useGenerationDeviceTree = true;

            # nixpkgs' expand-root-partition reads the partition number from
            # `lsblk -npo MAJ:MIN`, which util-linux 2.42 pads ("179:2  "), so
            # sfdisk fails with "failed to parse partition number: '2  '" and
            # root never grows past the image's 5G. lsblk's PARTN/PKNAME are no
            # better here: they come from the udev database, which has not seen
            # the SD card yet this early in boot (on the Pi PARTN came back
            # empty). Read the kernel's own answer from sysfs instead.
            systemd.services.expand-root-partition.script = lib.mkForce ''
              rootPart=$(${lib.getExe' pkgs.util-linux "findmnt"} -n -o SOURCE /)
              rootName=$(basename "$(readlink -f "$rootPart")")
              partNum=$(cat "/sys/class/block/$rootName/partition")
              bootDevice=/dev/$(basename "$(readlink -f "/sys/class/block/$rootName/..")")

              echo ",+," | ${lib.getExe' pkgs.util-linux "sfdisk"} -N"$partNum" --no-reread "$bootDevice"
              ${lib.getExe' pkgs.parted "partprobe"} "$bootDevice"
              ${lib.getExe' pkgs.e2fsprogs "resize2fs"} "$rootPart"
            '';
            # The image's root is full at build time, so the 4G /swapfile
            # (remote-cli-config.nix) fills it before or instead of the grow,
            # and NetworkManager, sshd and logind then fail with ENOSPC.
            # Ordering mkswap after the grow is a cycle (swapfile.swap ->
            # mkswap -> expand -> local-fs.target -> run-wrappers.mount ->
            # swap.target), so the image boots without swap; aman's first
            # deploy adds it back with the card already grown.
            swapDevices = lib.mkForce [];
          })
        ];
      };
    in {
      aman-sd = amanImage.config.system.build.sdImage;
    };

    darwinConfigurations.mac = inputs.nix-darwin.lib.darwinSystem {
      system = "aarch64-darwin";
      specialArgs = {
        inherit inputs;
        compName = "mac";
        sshKeys = my-keys;
      };
      modules = [
        inputs.home-manager.darwinModules.default
        agenix.darwinModules.default
        ./nixos/darwin-configuration.nix
      ];
    };

    darwinConfigurations.macbook = inputs.nix-darwin.lib.darwinSystem {
      system = "aarch64-darwin";
      specialArgs = {
        inherit inputs;
        compName = "macbook";
        sshKeys = my-keys;
      };
      modules = [
        inputs.home-manager.darwinModules.default
        agenix.darwinModules.default
        ./nixos/darwin-macbook.nix
        ./nixos/tailmix-darwin.nix
      ];
    };
  };
}
