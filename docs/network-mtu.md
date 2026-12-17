# MTU on the cluster network

Why IPv6 TLS stalls behind the Gateway VIPs, what clamps it, and how to tell an MTU black hole
apart from a broken backend. Incident record with the raw measurements:
`2026-12-13-ipv6-pmtu-blackhole.md` in the `2143-Labs/argo` repo.

## The chain, measured

| interface | mtu | what it means |
|---|---|---|
| `enp2s0f0` | 1500 | LAN, fixed |
| `flannel.1` | 1450 | VXLAN for IPv4; outer header is 20 B IPv4 + 8 UDP + 8 VXLAN |
| `flannel-v6.1` | 1430 | same VXLAN, but the outer header is 40 B IPv6 — 20 B less room |
| `cni0`, `veth*` | 1450 | the MTU handed to pods, from `FLANNEL_MTU` in `/run/flannel/subnet.env` |

Pods get 1450 from flannel regardless of family, so the largest segment a pod advertises is
1378 B (1450 − 40 IPv6 − 20 TCP − 12). A 1378 B segment becomes a 1438 B packet, which no longer
fits the 1430 B IPv6 tunnel. The node drops it and no usable ICMPv6 Packet-Too-Big reaches the
sender, so TCP retries the same over-size segment until the connection dies at about 60 s.

`k3s server --help` exposes `--flannel-backend`, `--flannel-iface`, `--flannel-conf` and
`--flannel-cni-conf` — there is no flannel MTU flag — so the pod MTU cannot be lowered from the
k3s side. The MSS is clamped instead.

## What the fix does

`nixos/modules/ipv6-pmtu-guard.nix`, imported for every `mkHost` host:

```nix
boot.kernel.sysctl."net.ipv4.tcp_mtu_probing" = lib.mkDefault 1;

# ip6tables -w -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN \
#   -d fd42:42:42::/56 -j TCPMSS --set-mss 1360
```

1360 + 60 B of IPv6/TCP headers = 1420 B inner, 1490 B on the wire.

The match is on `-d fd42:42:42::/56`, the pod space, and not on the VIP prefixes: kube-proxy
DNATs a Service VIP to a pod address in PREROUTING, so by the time the SYN reaches FORWARD it is
already addressed to the pod. A source-side rule was tried and made no difference (A/B on the six
k3s nodes: 10/10 handshakes with the destination rule alone).

Scoping to the pod /56 keeps the rest of the host untouched: local traffic never enters FORWARD,
so a workstation's own connections keep their real MSS, and nothing else the host forwards (the
tailnet, any future routing) loses 80 B of MSS for a cluster problem.

The MikroTik carries the same clamp for paths that cross the router — `/ipv6 firewall mangle`,
two `change-mss new-mss=1360` rules scoped to the `cluster-vip6` address list
(`2600:4040:25fc:8df1::/64` and `fd00:6::/64`). Those rules cannot fix LAN clients: a VIP, the pod
and the client share one L2 segment, so the SYN-ACK is delivered without crossing the router (on
the router those flows show `orig-packets>0`, `repl-packets=0`). They cover internet clients,
which do cross it. Neither side alone is sufficient.

## Diagnosing

Start on the node, not the client. The distinguishing shape is "TCP connects, TLS never
completes, IPv4 is instant":

```fish
ssh <node> 'ip -d link show flannel-v6.1'            # mtu 1430, local fd00:1::…
ssh <node> 'ip -d link show cni0'                    # mtu 1450 — the mismatch
ip -6 route get 2600:4040:25fc:8df1::6               # which node answers for the VIP
ss -6 -ti dst 2600:4040:25fc:8df1::6                 # Send-Q stuck at 1562 B, mss:1378
```

A stalled socket shows the whole ClientHello (1562 B) unacked in Send-Q with `mss:1378 pmtu:1500`.
`mss:1378` after the clamp is applied is expected, not a failure: a SYN-ACK advertises the
sender's own receive MSS, so clamping the pod's send size does not change what the client sees.

To prove the mechanism without touching config, pin a route MTU on a client and retest — 1400,
1360, 1320 and 1280 all behave identically:

```fish
sudo ip -6 route add 2600:4040:25fc:8df1::6/128 via <gw-link-local> dev enp2s0f0 mtu 1400
# …retest…
sudo ip -6 route del 2600:4040:25fc:8df1::6/128
```

## Verifying the clamp

```fish
ssh <node> 'sudo ip6tables -w -t mangle -S FORWARD' | grep 1360
ssh <node> 'sudo ip6tables -w -t mangle -L FORWARD -v -n'   # the TCPMSS counters move
ssh <node> 'sysctl net.ipv4.tcp_mtu_probing'                # → 1
```

End to end: ten `curl -6` calls to a VIP return ten 200s (before the clamp: 1–5 of 10), and a
POST body sweep at 600/1200/1240/1280/1400/3000/8000 B reaches the server every time (before:
1240 B and up failed most attempts).

On the router:

```fish
mikrotik-connect r '/ipv6 firewall mangle print stats where comment~"clamp MSS"'
mikrotik-connect r '/ipv6 firewall mangle print terse'
```

## Rollback

- Node: `git revert` the module commit in `dotfiles` and rollout again, or on one host
  `sudo nixos-rebuild switch --rollback`.
- Router: `mikrotik-connect r '/ipv6 firewall mangle remove [find comment~"v6: clamp MSS"]'` and
  `mikrotik-connect r '/ipv6 firewall address-list remove [find list=cluster-vip6]'`, then refresh
  `network-configs/router.rsc` in the same commit as the doc correction.

Do not roll back merely because the fix appears not to help — check
`/ipv6 firewall mangle print stats` and the node-side counters first, since a rule that matches
nothing usually means the wrong address scope, not a wrong approach.

## Related

- The other half of the picture, IPv6 pod addressing and the VXLAN FDB: the `network-engineer`
  skill, `k8s-networking.md`.
- Changing a node's IPv6 address invalidates flannel FDB entries; see the same file,
  "Cross-node pod IPv6 fails for one or two nodes".
