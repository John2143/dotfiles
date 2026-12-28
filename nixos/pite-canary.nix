# pite — UPS-protected Raspberry Pi (3.7 GB RAM, 238 GB SD)
#
# Roles: k3s agent, Prometheus server (2d retention), Alertmanager,
# Blackbox exporter, LAN status reports to status.2143.me.
#
# Alerting: ntfy.sh only — ntfy + Home Assistant ruled out per user.
{
  config,
  pkgs,
  lib,
  ...
}: let
  platformNodes = import ./platform/nodes.nix;
  wgHomePeers = lib.filterAttrs (_: n: (n.wgHomeAddress or null) != null) platformNodes;
in {
  imports = [./modules/music-assistant-vban-firewall.nix];

  # k3s/flannel forwards pod traffic; this was previously enabled indirectly
  # by the Mullvad module's Tailscale routing mode.
  boot.kernel.sysctl = {
    "net.ipv4.conf.all.forwarding" = true;
    "net.ipv6.conf.all.forwarding" = true;
  };

  # Keep plain tailnet access and its UDP port, but retire pite as an exit node.
  services.tailscale = {
    openFirewall = true;
    extraSetFlags = ["--advertise-exit-node=false"];
  };

  # Node identity and shared flags come from modules/k3s-net.nix.
  custom.k3sNet = {
    ipv4 = "192.168.5.9";
    # end0's EUI-64 address is fd00:1::dea6:32ff:fe25:516e. Auto-detection had
    # latched onto a stable-privacy address that later changed (stale InternalIP).
    ipv6Mac = "dc:a6:32:25:51:6e";
    # Reserve 1 core and 1Gi for system daemons — leaves 3 cores / 2.7Gi allocatable for workloads
    systemReserved = "cpu=1,memory=1Gi";
    # Never a MetalLB announcer (1G Pi running Mullvad). Registration-time
    # only: k3s applies --node-label when the node first joins; the running
    # node is labelled with kubectl (argo docs/node-maintenance.md).
    # host-role=system marks NixOS-managed always-on hosts eligible for
    # hostNetwork pods with LAN ports (see argo docs/music-assistant.md).
    nodeLabels = ["node.kubernetes.io/exclude-from-external-load-balancers=true" "host-role=system"];
  };
  # ── Agenix Secrets ─────────────────────────────────────────────
  # ntfy topic URL for Alertmanager notifications.
  age.secrets.ntfy-topic-url = {
    file = ../secrets/ntfy-topic-url.age;
    mode = "0400";
    owner = "root";
    group = "root";
  };

  # Shared with statusd on the droplet: it stores only the SHA-256 of this
  # token, and every report/backfill/snapshot request carries it.
  age.secrets.status-report-token = {
    file = ../secrets/status-report-token.age;
    mode = "0400";
    owner = "root";
    group = "root";
  };

  # SNMPv3 credentials for the router (ROUTER_SNMP_USER/_AUTH/_PRIV), read by the
  # snmp exporter as its EnvironmentFile. Source of truth: OpenBao
  # consumers/john2143-com/observability/router-snmp.
  age.secrets.router-snmp = {
    file = ../secrets/router-snmp.age;
    mode = "0400";
    owner = "root";
    group = "root";
  };

  # ── wg-home — platform node metrics to the home Mimir ──────────
  # pite dials the two cloud voters on their public addresses. plat-home has
  # no wg-home interface; the single cloud Alloy scrapes its node-exporter
  # over wg-plat.
  networking.wireguard.useNetworkd = false;
  networking.wireguard.interfaces.wg-home = {
    ips = ["10.97.0.1/24"];
    listenPort = 51821;
    privateKeyFile = "/var/lib/wireguard/wg-home.key";
    generatePrivateKeyFile = true;
    allowedIPsAsRoutes = false;
    peers =
      lib.mapAttrsToList (_: n: {
        publicKey = n.wgHomePublicKey;
        allowedIPs = ["${n.wgHomeAddress}/32"];
        persistentKeepalive = 25;
        endpoint = "${n.publicIPv4}:51821";
      })
      wgHomePeers;
  };

  # Alloy remote-writes to 10.97.0.1:8080; forward to the Mimir VIP. The
  # source seen by Mimir is pite (192.168.5.9), which the Mimir policy admits.
  systemd.services.wg-home-mimir-proxy = {
    wantedBy = ["multi-user.target"];
    after = ["network-online.target" "wireguard-wg-home.service"];
    wants = ["network-online.target" "wireguard-wg-home.service"];
    serviceConfig = {
      DynamicUser = true;
      ExecStart = "${pkgs.socat}/bin/socat -d -d TCP-LISTEN:8080,bind=10.97.0.1,fork,reuseaddr TCP:192.168.6.23:8080";
      Restart = "always";
      RestartSec = 5;
      NoNewPrivileges = true;
      PrivateTmp = true;
    };
  };

  # ── wg-edge — the s1 edge slot's host metrics, logs and SSH ────
  # pite is s1's WireGuard peer 10.61.0.12 (s1's cloud-config is rendered with
  # --peer <pite pubkey>@10.61.0.12). The slot never dials: its peers carry no
  # Endpoint. pite dials the slot by name and re-resolves it, because a
  # recreate usually changes the address.
  networking.wireguard.interfaces.wg-edge = {
    ips = ["10.61.0.12/24"];
    privateKeyFile = "/var/lib/wireguard/wg-edge.key";
    generatePrivateKeyFile = true;
    allowedIPsAsRoutes = false;
    peers = [
      {
        name = "s1";
        publicKey = "TMoqc8XDaIOzmUL2rcy2rEY50yRn8JT8/8r/YvXXBl8=";
        allowedIPs = ["10.61.0.1/32"];
        endpoint = "s1.edge.2143.me:51820";
        persistentKeepalive = 25;
        dynamicEndpointRefreshSeconds = 300;
      }
    ];
  };

  # s1's Alloy pushes its nginx and coturn logs to 10.61.0.12:3500; the
  # home Alloy (syslog-lb) forces the job label and stores them in Loki.
  systemd.services.wg-edge-loki-proxy = {
    wantedBy = ["multi-user.target"];
    after = ["network-online.target" "wireguard-wg-edge.service"];
    wants = ["network-online.target" "wireguard-wg-edge.service"];
    serviceConfig = {
      DynamicUser = true;
      ExecStart = "${pkgs.socat}/bin/socat -d -d TCP-LISTEN:3500,bind=10.61.0.12,fork,reuseaddr TCP:192.168.6.25:3500";
      Restart = "always";
      RestartSec = 5;
      NoNewPrivileges = true;
      PrivateTmp = true;
    };
  };

  # ── Firewall — Prometheus + Alertmanager + Blackbox ────────────
  networking.firewall.allowedTCPPorts = [
    9090 # Prometheus
    9093 # Alertmanager (internal only — bound to 127.0.0.1)
    9115 # Blackbox exporter probes
    5580 # matter-server (hostNetwork pod)
    # Music Assistant hostNetwork (remove when MA moves to a dedicated Pi;
    # see argo docs/music-assistant.md).
    8095 # music-assistant web/API
    8097 # music-assistant streamserver
    8927 # music-assistant Sendspin server
    51593 # music-assistant Spotify Connect pairing
  ];
  networking.firewall.allowedUDPPorts = [
    5540 # matter-server (hostNetwork pod)
    51821 # wg-home (home-internal path; no WAN forward)
  ];
  networking.firewall.interfaces.wg-home.allowedTCPPorts = [8080];
  networking.firewall.interfaces.wg-edge.allowedTCPPorts = [3500];

  # ── Prometheus — SERVER mode, 2d retention ─────────────────────
  services.prometheus = {
    enable = true;
    enableReload = true; # SIGHUP reload — zero downtime on config changes
    retentionTime = "2d";
    globalConfig = {
      scrape_interval = "30s";
      evaluation_interval = "30s";
    };
    scrapeConfigs = [
      # Home cluster nodes (LAN)
      {
        job_name = "home-nodes";
        static_configs = [
          {
            targets = [
              "closet.local:9100" # closet
              "arch.local:9100" # arch
              "nas.local:9100" # nas
              "office.local:9100" # office
              "big.local:9100" # big
              "localhost:9100" # pite itself — pite.local does not resolve, keep localhost
              "github.local:9100" # github runner VM (github-nixos)
              "secu.local:9100" # secu (Camera NVR) — depends on 5b
              "vpin.local:9100" # vpin (Mullvad exit)
              "mirror.local:9100" # mirror
              "term.local:9100" # term (OctoPrint kiosk)
              # bigp (Proxmox under big/github) — Debian prometheus-node-exporter plus
              # -collectors (smartmon) and a hand-installed zfs-metrics timer; it has
              # no DNS name. See docs/bigp-housekeeping.md.
              "192.168.5.19:9100" # bigp
            ];
          }
        ];
      }
      # The s1 edge slot over wg-edge. cluster/node are what the status producer
      # keys on (estate_snapshot.py CLOUD_NODES). The slot's hostname comes from
      # cloud-init, so nodename is pinned to the slot name the pages show.
      {
        job_name = "edge-nodes";
        static_configs = [
          {
            targets = ["10.61.0.1:9100"];
            labels = {
              cluster = "edge";
              node = "s1";
              site = "newark";
            };
          }
        ];
        metric_relabel_configs = [
          {
            source_labels = ["__name__"];
            regex = "node_uname_info";
            target_label = "nodename";
            replacement = "s1";
          }
        ];
      }
      # SMART health metrics (smartctl_exporter on :9633) — every host with
      # physical disks. Hosts without ata-* disks serve zero SMART series:
      # mirror, vpin and pite itself. secu uses its tailnet name because
      # secu.local stopped resolving; github has two virtio disks.
      {
        job_name = "smartctl";
        static_configs = [
          {
            targets = [
              "closet.local:9633" # closet
              "arch.local:9633" # arch
              "nas.local:9633" # nas
              "office.local:9633" # office
              "big.local:9633" # big
              "secu.ts.2143.me:9633" # secu — secu.local does not resolve (mDNS down)
              "github.local:9633" # github — two virtio disks
            ];
          }
        ];
      }
      # etcd members (k3s --etcd-expose-metrics, see modules/k3s-server.nix).
      # etcd binds metrics to each server's IPv4 node IP only, so use literal
      # IPs (*.local may resolve to IPv6). `node` = Kubernetes node name.
      {
        job_name = "etcd";
        static_configs = [
          {
            targets = ["192.168.5.36:2381"];
            labels.node = "closet";
          }
          {
            targets = ["192.168.5.76:2381"];
            labels.node = "arch";
          }
          {
            targets = ["192.168.5.175:2381"];
            labels.node = "nas";
          }
        ];
      }
      # Blackbox probes — public endpoints. The verdict must be "the app
      # answered", never "something answered": 403 is what Traefik's lan-only
      # allow list, the CrowdSec bouncer and the S3 gateway all return, so it is
      # not a valid code for this module (see http_2xx below). Accepting it
      # reported files.john2143.com green through a 27-day outage — 80,368
      # refused probes, 2026-11-13 → 2026-12-10, while lan-only had no entry for
      # the household WAN address the probe hairpinned through.
      {
        job_name = "blackbox-http";
        metrics_path = "/probe";
        params.module = ["http_2xx"];
        static_configs = [
          {
            targets = [
              "https://john2143.com"
              "https://2143.me/user"
              "https://2143.me"
              "https://i.2143.me"
              # /status is the S3 gateway's own health path (200, empty body).
              # `/` cannot be used: an unauthenticated bucket listing answers
              # 403 AccessDenied by design, which is indistinguishable from the
              # gateway refusing the probe outright.
              "https://files.john2143.com/status"
              "https://status.2143.me/healthz" # the droplet itself — pages via BlackboxProbeFailed
            ];
          }
        ];
        relabel_configs = [
          {
            source_labels = ["__address__"];
            target_label = "__param_target";
          }
          {
            source_labels = ["__param_target"];
            target_label = "instance";
          }
          {
            target_label = "__address__";
            replacement = "127.0.0.1:9115";
          }
        ];
      }
      # Blackbox probe — attic binary cache. The target is attic's canonical
      # /<cache>/<hash>.narinfo route: a hash that cannot exist answers 404
      # {"error":"NoSuchObject"} only after the SQLite lookup, so this exercises the
      # DB that wedged on 2026-11-19. /<cache>/narinfo/<hash>.narinfo is NOT a route —
      # it 404s with {"error":"NotFound"} from the router without touching the DB,
      # which is what this probe originally pointed at.
      # A 404 is healthy; probe_duration_seconds catches the slow-but-200 mode
      # (10–21 s under pool contention) that a status-only check would miss.
      #
      # Target `nas.ts.2143.me`, not `nas.local`: it is what every host's
      # substituter uses, and the mDNS name is not dependable — on 2026-11-19 nas
      # renamed itself to nas-5.local after host-name conflicts, which silently
      # dropped nas.local:9633 to up=0 while nas.local:9100 survived on a live
      # connection. Both names are in atticd's allowed-hosts.
      {
        job_name = "blackbox-attic";
        metrics_path = "/probe";
        params.module = ["http_2xx_or_404"];
        static_configs = [
          {
            targets = [
              "http://nas.ts.2143.me:8280/2143nix/00000000000000000000000000000000.narinfo"
            ];
          }
        ];
        relabel_configs = [
          {
            source_labels = ["__address__"];
            target_label = "__param_target";
          }
          {
            source_labels = ["__param_target"];
            target_label = "instance";
          }
          {
            target_label = "__address__";
            replacement = "127.0.0.1:9115";
          }
        ];
      }
      # Blackbox TCP probes — services + self-monitoring
      {
        job_name = "blackbox-tcp";
        metrics_path = "/probe";
        params.module = ["tcp_connect"];
        static_configs = [
          {
            targets = [
              "192.168.6.15:30033" # TeamSpeak file transfer (ts-voice LB)
              "192.168.5.9:9100" # self (node_exporter)
              # MetalLB service IPs (post-migration 2026-08-04) — per-service status
              "192.168.6.6:443" # traefik (HTTPS)
              "192.168.6.13:25" # stalwart (SMTP)
              "192.168.6.19:1883" # mosquitto
              "192.168.6.20:7233" # temporal-frontend
              "192.168.6.23:8080" # mimir-lb
              "192.168.6.24:3100" # loki-push-lb
            ];
          }
          # Platform nodes over wg-home. node-exporter arrives with the
          # cloud-argo stack, so these fail until then; PlatformTunnelDown
          # has the longer `for` and BlackboxProbeFailed excludes them.
          {
            targets = ["10.97.0.11:9101"];
            labels = {
              cluster = "platform";
              site = "bos";
            };
          }
          {
            targets = ["10.97.0.12:9101"];
            labels = {
              cluster = "platform";
              site = "contabo-use";
            };
          }
        ];
        relabel_configs = [
          {
            source_labels = ["__address__"];
            target_label = "__param_target";
          }
          {
            source_labels = ["__param_target"];
            target_label = "instance";
          }
          {
            target_label = "__address__";
            replacement = "127.0.0.1:9115";
          }
        ];
      }
      # Internet reachability: TCP 53 to the router's own upstream resolvers
      # (router.rsc `/ip dns set servers=1.1.1.1,1.0.0.1`). Feeds only
      # InternetDownRecently; BlackboxProbeFailed skips this job.
      {
        job_name = "blackbox-internet";
        metrics_path = "/probe";
        params.module = ["tcp_connect"];
        static_configs = [
          {
            targets = [
              "1.1.1.1:53"
              "1.0.0.1:53"
            ];
          }
        ];
        relabel_configs = [
          {
            source_labels = ["__address__"];
            target_label = "__param_target";
          }
          {
            source_labels = ["__param_target"];
            target_label = "instance";
          }
          {
            target_label = "__address__";
            replacement = "127.0.0.1:9115";
          }
        ];
      }
      # Router (RB5009, 192.168.5.1) over SNMPv3 through the loopback snmp
      # exporter: interfaces, system, CPU load, RAM/flash usage. No address
      # or neighbour tables (so no MIKROTIK-MIB). One walk a minute; the
      # router writes nothing to flash for it.
      {
        job_name = "router-snmp";
        scrape_interval = "60s";
        scrape_timeout = "30s";
        metrics_path = "/snmp";
        params = {
          target = ["192.168.5.1"];
          auth = ["router_v3"];
          module = ["if_mib" "system" "hrDevice" "hrStorage"];
        };
        static_configs = [
          {
            targets = ["127.0.0.1:9116"];
            labels.instance = "router";
          }
        ];
      }
    ];
    # Remote write to home-cluster Mimir for long-term storage.
    # Uses the MetalLB service IP (192.168.6.23 is mimir-lb).
    remoteWrite = [
      {
        url = "http://192.168.6.23:8080/api/v1/push";
        headers = {"X-Scope-OrgID" = "anonymous";};
        # Series nothing reads (no dashboard, alert or status-page query). They are
        # dropped only on the way to Mimir, so the local rules below still see them.
        # veth interfaces alone were 7.8k of 25.5k home-nodes series (2026-11-12).
        write_relabel_configs = [
          {
            source_labels = ["__name__" "device"];
            separator = ";";
            regex = "node_network_.*;veth.*";
            action = "drop";
          }
          {
            source_labels = ["__name__"];
            regex = "node_filesystem_(readonly|device_error)|node_softnet_.*|node_schedstat_.*|node_nfs_.*|node_cooling_device_.*|node_cpu_guest_seconds_total|node_cpu_scaling_governor|node_scrape_collector_duration_seconds";
            action = "drop";
          }
          # The etcd job (192.168.5.36/.76/.175:2381) exposes the k3s apiserver as
          # well as etcd, so it repeats kubelet and controller-manager families. Its
          # own histogram buckets are kept: etcd disk and peer latencies are the
          # signals an etcd alert would use, and the alert rules under
          # workloads/secrets/ cannot be inspected from the repo.
          {
            source_labels = ["__name__" "job"];
            separator = ";";
            regex = "(kubelet_.*|volume_manager_.*|pv_collector_.*|plugin_manager_.*|containerd_.*|storage_operation_.*|csi_operations_.*|volume_operation_.*);etcd";
            action = "drop";
          }
        ];
      }
    ];
    # Read kube-state-metrics series back from Mimir for the "loadbalancers"
    # alert group. required_matchers scopes remote reads to selectors that
    # carry job="kube-state-metrics"; read_recent is required because these
    # series never exist in local storage.
    remoteRead = [
      {
        name = "mimir-ksm";
        url = "http://192.168.6.23:8080/prometheus/api/v1/read";
        headers = {"X-Scope-OrgID" = "anonymous";};
        read_recent = true;
        required_matchers = {job = "kube-state-metrics";};
        remote_timeout = "30s";
      }
    ];
    ruleFiles = let
      alertRules = pkgs.writeText "alerts.yml" ''
        groups:
          - name: infrastructure
            rules:
              - alert: NodeDown
                expr: 'up{job!~"router-snmp|edge-nodes"} == 0'
                for: 5m
                labels: { severity: critical }
                annotations: { summary: "Node {{ $labels.instance }} is down" }
              - alert: DiskFull
                expr: node_filesystem_avail_bytes / node_filesystem_size_bytes < 0.1
                for: 5m
                labels: { severity: critical }
                annotations: { summary: "Disk on {{ $labels.instance }} is >90% full" }
              - alert: BlackboxProbeFailed
                expr: 'probe_success{job!="blackbox-internet",cluster!="platform"} == 0'
                for: 2m
                labels: { severity: warning }
                annotations: { summary: "Probe {{ $labels.instance }} failed" }
              - alert: PlatformTunnelDown
                expr: 'probe_success{job="blackbox-tcp",cluster="platform"} == 0'
                for: 15m
                labels: { severity: warning }
                annotations: { summary: "platform wg-home / node-exporter probe failing on {{ $labels.instance }}" }
              - alert: EdgeNodeDown
                expr: 'up{job="edge-nodes"} == 0'
                for: 30m
                labels: { severity: warning }
                annotations: { summary: "edge slot {{ $labels.node }} not scraped over wg-edge for 30m" }
              - alert: CertExpiring
                expr: probe_ssl_earliest_cert_expiry - time() < 604800
                labels: { severity: critical }
                annotations: { summary: "TLS cert for {{ $labels.instance }} expires within 7 days" }
              - alert: DeadMansSwitch
                expr: vector(1)
                labels: { severity: warning }
                annotations: { summary: "pite Prometheus is alive — this alert should always fire" }
              - alert: HighLoad
                expr: node_load1 / count without(cpu,mode) (node_cpu_seconds_total{mode="idle"}) > 2
                for: 15m
                labels: { severity: warning }
                annotations: { summary: "{{ $labels.instance }} load > 2× CPU count for 15m" }
              - alert: Rebooting
                expr: node_boot_time_seconds > 0 and (time() - node_boot_time_seconds) < 300
                labels: { severity: info }
                annotations: { summary: "{{ $labels.instance }} rebooted within last 5m" }
              - alert: PodStuckStarting
                expr: 'kube_pod_container_status_waiting_reason{job="kube-state-metrics",reason=~"ContainerCreating|CreateContainerConfigError|CreateContainerError"} > 0'
                for: 15m
                labels: { severity: warning }
                annotations: { summary: "{{ $labels.namespace }}/{{ $labels.pod }} has been waiting 15m in {{ $labels.reason }} — a dependency the pod needs at start is missing on {{ $labels.node }}" }
          - name: loadbalancers
            rules:
              - alert: LoadBalancerNoIP
                expr: 'max by (namespace, service) (kube_service_spec_type{job="kube-state-metrics",type="LoadBalancer"}) unless on (namespace, service) max by (namespace, service) (kube_service_status_load_balancer_ingress{job="kube-state-metrics"})'
                for: 5m
                labels: { severity: critical }
                annotations: { summary: "LoadBalancer {{ $labels.namespace }}/{{ $labels.service }} has no IP: MetalLB refused or lost the allocation, so the VIP is not announced" }
              - alert: LoadBalancerNoReadyEndpoints
                expr: '(max by (namespace, service) (kube_service_spec_type{job="kube-state-metrics",type="LoadBalancer"}) unless on (namespace, service) max by (namespace, service) (label_replace(kube_endpointslice_endpoints{job="kube-state-metrics",ready="true"}, "service", "$1", "endpointslice", "(.+?)(-[a-z0-9]{5})?"))) and on (namespace, service) (max by (namespace, service) (label_replace(kube_endpointslice_endpoints{job="kube-state-metrics"}, "service", "$1", "endpointslice", "(.+?)(-[a-z0-9]{5})?")) or max by (namespace, service) (label_replace(max_over_time(kube_endpointslice_endpoints{job="kube-state-metrics",ready="true"}[1h]), "service", "$1", "endpointslice", "(.+?)(-[a-z0-9]{5})?")))'
                for: 5m
                labels: { severity: critical }
                annotations: { summary: "LoadBalancer {{ $labels.namespace }}/{{ $labels.service }} has no ready endpoints: MetalLB withdrew its VIP" }
          - name: router
            rules:
              - alert: RouterSnmpMissing
                expr: 'absent(ifHCInOctets{job="router-snmp",ifName="2GWAN"})'
                for: 10m
                labels: { severity: critical }
                annotations: { summary: "pite has had no SNMP counters for the router's 2GWAN for 10m: router down, SNMP disabled, credentials changed, interface renamed, or pite's snmp exporter down" }
              - alert: WanLinkDownRecently
                expr: 'max_over_time(ifOperStatus{job="router-snmp",ifName="2GWAN"}[1h]) > 1'
                labels: { severity: critical }
                annotations: { summary: "The router's 2GWAN link to the Verizon router was down in the last hour (stays firing 1h so ntfy can deliver it after the WAN is back)" }
              - alert: InternetDownRecently
                expr: 'count_over_time((max(probe_success{job="blackbox-internet"}) == 0)[1h:30s]) * 30 >= 120'
                labels: { severity: critical }
                annotations: { summary: "pite reached neither 1.1.1.1 nor 1.0.0.1 for {{ $value }}s in the last hour (stays firing 1h so ntfy can deliver it after the WAN is back)" }
              - alert: WanErrors
                expr: 'increase(ifInErrors{job="router-snmp",ifName="2GWAN"}[15m]) + increase(ifOutErrors{job="router-snmp",ifName="2GWAN"}[15m]) > 0'
                for: 15m
                labels: { severity: warning }
                annotations: { summary: "Router WAN 2GWAN has counted interface errors for 15m" }
              # Attic answers a narinfo probe in ~20ms; 2s means the DB or the
              # pool is dragging and every fleet build is waiting on it.
              - alert: AtticSlow
                expr: 'probe_duration_seconds{job="blackbox-attic"} > 2'
                for: 10m
                labels: { severity: warning }
                annotations: { summary: "atticd took {{ $value }}s to answer a narinfo probe (healthy ~20ms) — builds block while it is this slow" }
              # node_exporter's zfs collector supplies this; the pool is healthy
              # only in the state="online" series being 1.
              - alert: ZfsPoolNotOnline
                expr: 'node_zfs_zpool_state{state="online"} == 0'
                for: 5m
                labels: { severity: critical }
                annotations: { summary: "ZFS pool {{ $labels.zpool }} is not online" }
              # Change-based: tank carries one standing data error, so a `> 0`
              # expression would fire on deploy and re-notify every 4h forever.
              # Graph the count; alert when it moves (new damage, or a clear).
              - alert: ZfsPoolDataErrors
                expr: 'changes(zfs_pool_data_errors[1h]) > 0'
                for: 0m
                labels: { severity: warning }
                annotations: { summary: "ZFS pool {{ $labels.zpool }} data-error count is {{ $value }} — new damage or a clear in the last hour (zpool status -v)" }
              - alert: ZfsDeviceErrors
                expr: 'sum by (zpool, vdev) (increase(zfs_pool_device_errors[1h])) > 0'
                for: 0m
                labels: { severity: warning }
                annotations: { summary: "ZFS device {{ $labels.vdev }} in {{ $labels.zpool }} counted read/write/cksum errors in the last hour" }
              # Capacity comes from the zfs-metrics textfile on nas and bigp. bigp's
              # tank backs VM disks provisioned at ~1.7x its size, so the guests'
              # DiskFull cannot see this pool running out.
              - alert: ZfsPoolFilling
                expr: 'zfs_pool_allocated_bytes / zfs_pool_size_bytes > 0.8'
                for: 1h
                labels: { severity: warning }
                annotations: { summary: "ZFS pool {{ $labels.zpool }} on {{ $labels.instance }} is {{ $value | humanizePercentage }} full" }
              # Past 75% (zfs_special_class_metadata_reserve_pct=25) small blocks
              # already spill to the main vdev; at 100% metadata does too.
              - alert: ZfsSpecialVdevFilling
                expr: 'zfs_vdev_allocated_bytes{class="special"} / zfs_vdev_size_bytes > 0.85'
                for: 1h
                labels: { severity: warning }
                annotations: { summary: "Special vdev {{ $labels.vdev }} in {{ $labels.zpool }} on {{ $labels.instance }} is {{ $value | humanizePercentage }} full" }
              # smartctl_exporter (job smartctl) and Debian's smartmon textfile
              # collector (bigp) both report the drive's own verdict. bigp's smartmon
              # sees each S3610 twice (type="sat" and "sat+megaraid,N" through the
              # PERC) — read only type="sat" — and reports the BOSS RAID1 virtual
              # disk ("DELLBOSS VD", no SMART) as unhealthy; its members are
              # iDRAC-only (docs/bigp-housekeeping.md).
              - alert: SmartUnhealthy
                expr: 'smartctl_device_smart_status == 0 or (smartmon_device_smart_healthy{type="sat"} == 0 unless on (instance, disk) smartmon_device_info{device_model="DELLBOSS VD"})'
                for: 15m
                labels: { severity: critical }
                annotations: { summary: "SMART reports {{ $labels.device }}{{ $labels.disk }} on {{ $labels.instance }} as failing" }
              - alert: NvmeWearHigh
                expr: 'smartctl_device_percentage_used >= 80'
                for: 1h
                labels: { severity: warning }
                annotations: { summary: "NVMe {{ $labels.device }} on {{ $labels.instance }} reports {{ $value }}% of its rated life used" }
              # Intel SATA SSDs (bigp's S3610s) count Media_Wearout_Indicator down from 100.
              - alert: SsdWearHigh
                expr: 'smartmon_media_wearout_indicator_value{type="sat"} < 20'
                for: 1h
                labels: { severity: warning }
                annotations: { summary: "SSD {{ $labels.disk }} on {{ $labels.instance }} has {{ $value }}% of its media life left" }
              - alert: SsdReallocatedSectorsGrowing
                expr: 'delta(smartmon_reallocated_sector_ct_raw_value{type="sat"}[1d]) > 0'
                for: 0m
                labels: { severity: warning }
                annotations: { summary: "SSD {{ $labels.disk }} on {{ $labels.instance }} reallocated {{ $value }} more sectors in the last day" }
              # A `du`/`find` over /tank/atticd/storage wedges ZFS dentries on tank
              # (twice on 2026-11-19): chunk-store opens block in path_openat, NAR
              # bodies stall mid-stream and nix fails with "HTTP error 200 (curl
              # error: Timeout was reached)" while narinfo still answers in ~7 ms, so
              # no probe notices. A restart cannot clear a kernel-level hang.
              - alert: AtticThreadsBlocked
                expr: 'atticd_blocked_threads > 50'
                for: 10m
                labels: { severity: warning }
                annotations: { summary: "atticd has {{ $value }} threads blocked in kernel I/O — NAR downloads stall mid-stream while narinfo still answers (look for a du/find over /tank/atticd/storage; only a reboot clears it)" }

              # Backups: the series are written by the restic unit itself
              # (nixos/modules/restic-backup.nix, ExecStopPost). big failed all 58
              # nights from 2026-10-20 with only journalctl to show it.
              - alert: ResticBackupFailed
                expr: 'restic_last_run_failed > 0'
                for: 5m
                labels: { severity: warning }
                annotations: { summary: "restic on {{ $labels.instance }} failed its last run — `journalctl -u restic-backups-nas` (a failed run used to skip the unit's own unlock and stay locked for weeks)" }
              - alert: ResticBackupStale
                expr: 'time() - restic_last_success_timestamp_seconds > 36 * 3600'
                for: 15m
                labels: { severity: warning }
                annotations: { summary: "restic on {{ $labels.instance }} last succeeded {{ $value | humanizeDuration }} ago (nightly timer is 03:00)" }

              # node_systemd_unit_state comes from the systemd collector enabled
              # in nixos-metrics.nix. 30 m keeps one-shot flakes out. Two known
              # exceptions, matched by exact name — a regex would need `\\` in the
              # YAML for no benefit here:
              #   status-report     — pite, exits 1 whenever a check is missing
              #   nas-disk-health   — fails daily while tank's 2 permanent errors
              #                       stand; the ZFS rules own that signal (#443)
              - alert: SystemdUnitFailed
                expr: 'node_systemd_unit_state{state="failed", name!="status-report.service", name!="nas-disk-health.service"} == 1'
                for: 30m
                labels: { severity: warning }
                annotations: { summary: "{{ $labels.name }} on {{ $labels.instance }} has been failed for 30 m" }
      '';
    in [alertRules];
    alertmanagers = [
      {
        static_configs = [{targets = ["127.0.0.1:9093"];}];
      }
    ];
  };

  # ── Alertmanager — ntfy-only, config generated at runtime ──────
  systemd.services.alertmanager = {
    # ⚠ Do NOT use `sed -i` in this preStart. The nixpkgs prometheus-alertmanager
    # module sandboxes the unit with `SystemCallFilter=@system-service ~@privileged`,
    # and GNU sed's in-place mode needs chown(2)/xattr on its temp file to preserve
    # the original's attributes — those live in @privileged, so seccomp kills sed
    # with SIGSYS ("Bad system call (core dumped)"), preStart fails, and systemd
    # gives up with start-limit-hit. The result is silent: alertmanager never runs
    # and no ntfy notification is ever delivered for any alert.
    # The unquoted heredoc below lets the shell expand $NTFY_URL instead.
    preStart = ''
          # Accept a sourced "KEY=value" secret, or any file containing a URL token.
          NTFY_URL=$(. "$CREDENTIALS_DIRECTORY/ntfy-topic-url" 2>/dev/null && printf '%s' "''${NTFY_TOPIC_URL:-}")
          if [ -z "$NTFY_URL" ]; then
            NTFY_URL=$(${pkgs.gnugrep}/bin/grep -oE 'https://[A-Za-z0-9._~/-]+' "$CREDENTIALS_DIRECTORY/ntfy-topic-url" 2>/dev/null | head -1 || true)
          fi
          case "$NTFY_URL" in
            https://*) : ;;
            *)
              echo "alertmanager: could not resolve a ntfy topic URL from the ntfy-topic-url secret" >&2
              exit 1
              ;;
          esac

          # The fallback keeps one push path alive when the self-hosted ntfy is
          # down: it is the public topic, which no failure of the slot can take
          # with it. Missing means the secret was not re-encrypted yet — fail
          # loudly rather than come up with a single, single-point-of-failure path.
          NTFY_FALLBACK_URL=$(. "$CREDENTIALS_DIRECTORY/ntfy-topic-url" 2>/dev/null && printf '%s' "''${NTFY_FALLBACK_URL:-}")
          if [ -z "$NTFY_FALLBACK_URL" ]; then
            echo "alertmanager: ntfy-topic-url has no NTFY_FALLBACK_URL" >&2
            exit 1
          fi

          # ntfy renders Alertmanager's webhook JSON into a readable push.
          case "$NTFY_URL" in
            *\?*) NTFY_URL="$NTFY_URL&template=alertmanager" ;;
            *) NTFY_URL="$NTFY_URL?template=alertmanager" ;;
          esac
          case "$NTFY_FALLBACK_URL" in
            *\?*) NTFY_FALLBACK_URL="$NTFY_FALLBACK_URL&template=alertmanager" ;;
            *) NTFY_FALLBACK_URL="$NTFY_FALLBACK_URL?template=alertmanager" ;;
          esac

          cat > /run/alertmanager/config.yml <<CONFIGEOF
      global:
        resolve_timeout: 5m
      route:
        receiver: ntfy
        group_by: [alertname]
        group_wait: 30s
        group_interval: 5m
        repeat_interval: 4h
        routes:
          - receiver: blackhole
            matchers:
              - alertname="DeadMansSwitch"
      receivers:
        - name: ntfy
          webhook_configs:
            - url: "$NTFY_URL"
              send_resolved: true
            - url: "$NTFY_FALLBACK_URL"
              send_resolved: true
        - name: blackhole
      CONFIGEOF
    '';
    serviceConfig = {
      # Owned by the DynamicUser; systemd creates it before preStart runs.
      RuntimeDirectory = "alertmanager";
      # The secret is mode 0400 root:root and this unit is a DynamicUser, so it
      # cannot read the file itself — systemd copies it in as a credential.
      LoadCredential = ["ntfy-topic-url:${config.age.secrets.ntfy-topic-url.path}"];
      # storage.path must match this unit's StateDirectory (/var/lib/alertmanager).
      # /var/lib/prometheus/alertmanager does not exist — that was the second
      # failure waiting behind the config-write problem.
      ExecStart =
        lib.mkForce
        "${pkgs.prometheus-alertmanager}/bin/alertmanager --config.file=/run/alertmanager/config.yml --storage.path=/var/lib/alertmanager --web.listen-address=127.0.0.1:9093";
    };
  };

  services.prometheus.alertmanager = {
    enable = true;
    # Minimal valid config — the preStart above generates the real config
    # with secrets substituted at runtime. This dummy passes the build-time
    # validation check but is replaced at service start.
    configText = ''
      global: { resolve_timeout: 5m }
      route: { receiver: dummy }
      receivers: [{ name: dummy }]
    '';
  };

  # ── Blackbox Exporter ──────────────────────────────────────────
  services.prometheus.exporters.blackbox = {
    enable = true;
    configFile = pkgs.writeText "blackbox.yml" ''
      modules:
        http_2xx:
          prober: http
          timeout: 10s
          http:
            # No 403. Every host on this module answers 200/301/302 when it is
            # genuinely up (measured 2026-12-13); 403 is an edge refusal —
            # lan-only, the CrowdSec bouncer, or the S3 gateway's own
            # AccessDenied — so accepting it is what let a 27-day outage read
            # as success. A probe that must accept a refusal proves nothing.
            valid_status_codes: [200, 301, 302]
            tls_config: { insecure_skip_verify: false }
        # attic answers 404 for a hash that cannot exist; that answer requires a
        # DB read, so 404 is health. Do not fold this into http_2xx.
        http_2xx_or_404:
          prober: http
          timeout: 10s
          http:
            valid_status_codes: [200, 404]
        tcp_connect:
          prober: tcp
          timeout: 5s
    '';
  };

  # ── SNMP exporter — router counters ────────────────────────────
  # Walks the router only when Prometheus scrapes job router-snmp. Loopback
  # only: it holds the router's SNMPv3 credentials and proxies any target.
  services.prometheus.exporters.snmp = {
    enable = true;
    listenAddress = "127.0.0.1";
    # Upstream's module set (if_mib, system, hrDevice, hrStorage, ...); the
    # NixOS module dry-runs this file at build time.
    configurationPath = pkgs.runCommand "snmp-exporter-modules.yml" {} ''
      cp ${pkgs.prometheus-snmp-exporter.src}/snmp.yml $out
    '';
    # Auth only, as placeholders: environmentFile implies
    # --config.expand-environment-variables, which fills them at start.
    extraFlags = [
      "--config.file=${pkgs.writeText "router-snmp-auth.yml" (builtins.toJSON {
        auths.router_v3 = {
          version = 3;
          security_level = "authPriv";
          username = "\${ROUTER_SNMP_USER}";
          password = "\${ROUTER_SNMP_AUTH}";
          # RouterOS 7.24.5 offers only MD5/SHA1 for SNMPv3 auth, so SHA1 is
          # the firmware's best. AES privacy keeps the payload encrypted.
          auth_protocol = "SHA";
          priv_protocol = "AES";
          priv_password = "\${ROUTER_SNMP_PRIV}";
        };
      })}"
    ];
    environmentFile = config.age.secrets.router-snmp.path;
  };

  # ── Report LAN checks to the status droplet ────────────────────
  # statusd probes the websites from outside; these are the checks only pite can
  # make. AccuracySec matters: with systemd's default 1-minute accuracy the :00
  # and :30 runs coalesce, so this timer asks for 1 s.
  systemd.services.status-report = {
    description = "Report LAN checks to status.2143.me";
    serviceConfig = {
      Type = "oneshot";
      User = "root";
      Group = "root";
    };
    path = [pkgs.python3];
    script = "python3 ${./status-page/report.py} --token-file ${config.age.secrets.status-report-token.path}";
  };

  systemd.timers.status-report = {
    description = "Report LAN checks every 30s";
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = "*:*:0/30";
      AccuracySec = "1s";
      Persistent = true;
    };
  };

  # Runs once, by hand, after the first deploy: 29 days of history from Mimir.
  # RemainAfterExit keeps `systemctl start` idempotent; rerunning is safe anyway.
  systemd.services.status-report-backfill = {
    description = "One-shot history backfill from Mimir into statusd";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "root";
      Group = "root";
    };
    path = [pkgs.python3];
    script = "python3 ${./status-page/report.py} --token-file ${config.age.secrets.status-report-token.path} --backfill 29";
  };

  # History durability: the droplet keeps hourly rows forever, this keeps 30 days
  # of daily snapshots. quick_check before the rename, so a truncated download is
  # never mistaken for a backup. Before the droplet's first 03:30 UTC backup
  # /v1/snapshot answers 404 and this unit fails — expected on day one.
  systemd.services.status-snapshot = {
    description = "Pull the newest statusd snapshot";
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "status-snapshots";
    };
    path = [pkgs.curl pkgs.sqlite pkgs.coreutils pkgs.findutils];
    script = ''
      TOKEN=$(cat ${config.age.secrets.status-report-token.path})
      DEST=/var/lib/status-snapshots/history-$(date -u +%Y%m%d).db
      curl -fsS --max-time 120 -H "Authorization: Bearer $TOKEN" \
        https://status.2143.me/v1/snapshot -o "$DEST.tmp"
      test "$(sqlite3 "$DEST.tmp" 'pragma quick_check')" = ok
      mv "$DEST.tmp" "$DEST"
      find /var/lib/status-snapshots -name 'history-*.db' -mtime +30 -delete
    '';
  };

  systemd.timers.status-snapshot = {
    description = "Pull the daily snapshot at 03:50 UTC";
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = "*-*-* 03:50:00 UTC";
      Persistent = true;
    };
  };
}
