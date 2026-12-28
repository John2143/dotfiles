# NAT, WAN and port forwarding

Everything inbound from the internet. Live state is authoritative — read it before changing
anything:

```
mikrotik-connect r '/ip firewall nat print terse where chain=dstnat'
```

## The two-NAT path

```
Internet → Verizon CR1000B (192.168.0.1) → per-port forward → MikroTik WAN 192.168.0.2
                                                                 → dst-nat → cluster VIP or host
```

The Verizon router is **not** a DMZ: it forwards only the ports listed below. **Every new IPv4 WAN
service needs a forward on the Verizon router as well as a MikroTik dst-nat** — one without the
other fails silently, with no conntrack entry at the MikroTik.

| Property | Value |
|---|---|
| Model / firmware | CR1000B / 3.6.0.2_BD |
| LAN | 192.168.0.1/24, DHCP pool .100-.169 |
| WAN | DHCP from ISP |
| IPv6 | DHCPv6-PD — the CR1000B holds `2600:4040:25fc:8d00::/56` from Verizon and offers no PD downstream. Instead a **static route** sends `2600:4040:25fc:8df0::/60` to the MikroTik WAN address `…8d00:6f4:1cff:fee3:7127`, and the CR1000B IPv6 firewall is on **Low**, so IPv6 needs no Verizon forward — only a MikroTik `v6 native:` forward accept (since 2026-12-12). A renumber breaks the route: runbook in argo `docs/network-edge.md` |

Verizon forwards to the gateway `192.168.0.2` (all "Both"): 80, 443, 25, 587, 993, 9987,
25565, 30033, 51820, and the two gameserver ranges `31000-34999` (ROTS previews) and
`36000-37999` (ROTS prod). Anything not in that list never arrives, no matter what the MikroTik
says. The table also carries noise that never reaches the gateway: two `127.0.0.1` rows (4567,
4577) and ~30 duplicate `35000-35006 → :7547` TR-069 rows — read the Fwd-to column, not just the
port.

**TURN is not here any more.** coturn moved to the fungible edges (`s1.edge.2143.me`,
`s2.edge.2143.me`), which answer `tcp/3478` and STUN from the internet, so the Verizon forwards
and MikroTik dst-nats for `3478` and the `45000-45063` relay were retired on 2026-11-13. The
in-cluster coturn LBs (`steam-lobby` `.6.14`, `matrix` `.6.21`) stay LAN-reachable; they are not
a public path. Monero (`18080`) and OpenRCT2 (`11753`) were retired at the same time on purpose:
monero because an unpatched P2P daemon on the public internet is a 0-day liability, openrct2
because the service is parked at 0 replicas.

**Attic left the WAN the same way.** The `8280 → home-pi` forward and the `headscale.9s.pics` A
record it fed were retired on 2026-11-15: attic is tailnet-only on `nas.ts.2143.me:8280`, and tailnet clients
join the in-cluster headscale at `https://net.john2143.com`. No MikroTik rule was ever involved —
the router export has no `8280` row — so `check-drift.sh` is unaffected.

| Edge | Provider | Address | Answers |
|---|---|---|---|
| `s1.edge.2143.me` | Linode | `69.164.221.149` | `tcp/3478`, STUN |
| `s2.edge.2143.me` | Hetzner | `91.99.2.153` | `tcp/3478`, STUN |

Both were probed from check-host on 2026-11-13 (3/3 and 2/3 nodes on `tcp/3478`, one timeout) while
the home forwards were retired. The names are in deSEC, not on the router, so nothing here needs
changing when an edge is replaced — which is the point of the fungible-edge design.

Both gameserver entries forward "Both" protocols and preserve the port
(`36000-37999` → `36000-37999`); the MikroTik then dst-nats UDP only, so the
TCP half is forwarded and dropped. The prod range was widened from
`36000-36400` on 2026-11-11 (Verizon) and 2026-11-10 (MikroTik) for the
1,000-slot fleet.

## dst-nat table

| WAN port | Proto | Target | Service |
|---|---|---|---|
| 80, 443 | TCP | `.6.6` (traefik) | ingress; kept current by the router script `ingress-follow` |
| 25, 587, 993 | TCP | `.6.13` | stalwart |
| 7881 | TCP | `.5.50` (plat-home) | Fluxer `dc` voice server (cloud-argo `livekit/livekit-dc`, hostNetwork) media over TCP; admitted by plat-home's Proxmox firewall (bigp-tofu `platform/main.tf`) |
| 7882 | UDP | `.5.50` (plat-home) | same, media UDP |
| 9987 | UDP | `.6.15` | TeamSpeak voice |
| 30033 | TCP | `.6.16` | TeamSpeak files |
| 25565 | TCP | `.6.29` | Minecraft |
| 34197 | UDP | `.6.28` | Factorio |
| 31000-34999 | UDP | `.6.33` | ROTS previews; every `rots-pr-<N>` shares the VIP (`allow-shared-ip: rots-preview`), slot port `31000 + 4*(N%1000)` — 4 consecutive ports per PR, and PR numbers equal mod 1000 collide (accepted) |
| 36000-37999 | UDP | `.6.32` | ROTS prod; slot `k` is `36000 + k`, one `rots-gs-<k>-udp` Service per slot sharing the VIP (`allow-shared-ip: rots-prod`). 1,000 slots are configured, so `36000-36999` is in use and the rest is headroom the WAN already covers. Raising slots is a re-shard, see rots4 `docs/game-server-scaling.md` |

`51820/UDP` is **not** dst-nat — WireGuard terminates on the router itself (`wireguard.md`).

The tailnet's DERP relay and its STUN are **not** routed from home at all: `derper` runs on the
two edge slots (`s1`/`s2.edge.2143.me`, `8443/tcp` for DERP over TLS and `3479/udp` for STUN),
opened by each slot's own provider firewall rather than by anything in this table. Until
2026-11-16 `udp/3479` reached headscale's embedded DERP here (`headscale stun -> .6.18`); the
region, the VIP and the rule are gone, and the relay now follows the slots. The equivalent
Verizon `3479` entry was removed on 2026-11-16.

LAN-only, no dst-nat: mimir `.6.23:8080`, loki `.6.24:3100`, syslog `.6.25:514/udp`, frigate
`.6.26`, mosquitto `.6.19:1883`, seaweedfs `.6.31:8333` (also reachable from the DO tunnel),
temporal `.6.20:7233`, lan-dns `.6.30:53`, k8s API `.5.10:6443`.

## Rules that prevent self-inflicted outages

- **Check for a covering port range first.** DNAT runs in PREROUTING, *before* the input filter, so
  a wide range steals the packet and a listener on the router never sees it. This is how UDP 51820
  was once silently shadowed.
- **Select rules by exact comment, never by number.** `:put [:len [/ip firewall nat find
  comment="…"]]` must print 1 before any `set`/`remove`.
- RouterOS 7.19 `find`/`where` does **not** match on `dst-port`, `to-ports` or `protocol` — those
  cannot be part of a selector identity.
- Removing a rule does not remove a Verizon forward, and vice versa. Clean up both.
- Known dead Verizon forwards (no matching MikroTik rule): 25555 → 32565. Remove on sight.
- **Retired 2026-11-13, do not restore without a reason**: `3478` TCP+UDP and `45000-45063` UDP
  (coturn - moved to the edges), `18080` TCP (monero - 0-day exposure), `11753` TCP (openrct2 -
  parked). They were found dead on 2026-11-11: the MikroTik still dst-natted them and the packets
  never arrived, which the rule counters proved (flat under a probe from outside, while
  `34197/udp` moved). Retiring the rules rather than leaving them is the point - a rule that
  forwards into a closed door is a trap for whoever reads the config next.
- **A UDP probe that times out proves nothing.** Dropped at the Verizon forward and dropped by
  the far end look identical from outside. The only trustworthy signal that a range is open is
  the MikroTik rule's own packet counter moving while the probe runs:
  `/ip firewall nat print stats` (bytes/packets per rule, by index). Cross-check with a port you
  know is alive: a *reply* means the whole path, and ICMP `unreachable` from a cluster VIP means
  the packet reached k8s and found no endpoint. This is how the `36000-37999` widening was
  proven after check-host showed both silence and refusal in the same range.

## Outbound

```
chain=srcnat action=masquerade out-interface=2GWAN dst-address=!192.168.0.0/24
```

Hairpin NAT was removed (dynamic WAN IP makes it unworkable). LAN clients reach services by
internal address, not by public hostname.
