# Zones

Seven on deSEC (`desec list-domains`, verified 2026-12-20), one on a second account. Almost every
name CNAMEs into one of two sinks: the ddns-owned home WAN IP, or `174.138.108.28` (DigitalOcean,
static, written by hand). Exception: the `poe.sale` and `poe2.sale` apexes are A records at the
platform cluster edges `2.25.220.79` (plat-bos) + `31.132.60.154` (plat-nyc), written by hand.

| Zone | Apex / wildcard | Owner | Consumers |
|---|---|---|---|
| john2143.com | `@` A + `*` A → home; `@` + `*` AAAA → `8df1::6`; `ts` A + AAAA (`8df1::15`); `rots6` AAAA (`8df1::32`) | ddns (SRV `_ts3._udp` → `0 5 9987 ts.john2143.com.` is hand) | home edge; Google MX; `*` MX → `m.2143.me` catch-all; DNS-01; LAN |
| 2143.me | `@` A → DO (static), `m` A → home | `m` ddns, rest hand | DO edge; self-hosted mail on `m` (Proton MX at apex); DNS-01; LAN |
| dsstar.us | `@` A → home, `*` CNAME `john2143.com` | ddns (apex only) | `i` CNAME → 2143.me; `chess` LAN zone |
| balabusta.homes | `@` A + `*` A → home; `@` + `*` AAAA → `8df1::6` | ddns | LAN |
| poe.sale | `@` A → platform edges (TTL 900, since 2026-12-20), `*` CNAME `john2143.com` | hand | redirector on the platform cluster (cloud-argo `platform/john2143`, HTTP-01); `how.poe.sale`; DNS-01 |
| poe2.sale | `@` A → platform edges (TTL 900); no `www`, no wildcard. Created 2026-12-20; registrar Porkbun, **DS not yet published** (unsigned at the parent) | hand | redirector on the platform cluster (HTTP-01) |
| 9s.pics | `*` CNAME `2143.me`, **no apex A or NS** | hand | DO cluster (`2143-59s`), HTTP-01 |
| ~~sunspot.pet~~ | no longer on deSEC: absent from `list-domains` and delegated to `ns1/ns2.2143.me` (platform cloud-dns, cloud-argo#144) as of 2026-12-20 | — | — |
| aross.studio | second account, token `desec-aross-studio-token` | hand | cert-manager only; LAN |

`listen`, `anni`, `timestone.2143.me`, `prod.john2143.com` and `i.dsstar.us` CNAME into the DO apex;
`*.dsstar.us` and `*.poe.sale` CNAME into `john2143.com`. An apex
write on either sink therefore moves a lot of names.

**IPv6 (since 2026-12-12).** `8df1::X` above is `2600:4040:25fc:8df1::X`, a MetalLB VIP on the
routed /60, not the WAN address. The ddns CronJob writes those AAAA from constants
(`V6_INGRESS`, `V6_TS`, `V6_ROTS`) and only while its IPv6 egress is inside
`2600:4040:25fc:8d00::/56`; outside it, it alerts "prefix renumbered" and leaves AAAA alone
(runbook: `argo/docs/network-edge.md`, `### Renumber runbook`). The explicit `ts` and
`_ts3._udp` names shadow the zone wildcard (including `*` MX) for those labels — accepted.

## Drift, verified 2026-11-07

- **`sunspot.pet` left deSEC 2026-12-20.** The registry delegates it to `ns1/ns2.2143.me`
  (`DS 34249`, PowerDNS on the two edges), so its deSEC zone was unused (only the deSEC `NS`
  records) and the domain entry was deleted with `desec delete-domain sunspot.pet`. Serve and
  inspect it through the cluster's cloud-dns (`docs/dns.md`), not `desec`.
- **`headscale.9s.pics` — deleted 2026-11-15.** It was a literal `A` at the WAN IP whose writer (the
  deSEC timer on the retired home-pi, `2143-59s/README.md:88`) was gone, so it looked correct only
  because the IP had not moved. The rrset was removed with
  `desec delete-record 9s.pics -t A -s headscale`; tailnet clients now join the in-cluster headscale
  at `https://net.john2143.com`. The name now answers only through the zone's `*` CNAME to
  `2143.me`, which is fine: no `8280` listener exists on the WAN. Nothing needs to re-create the A
  record — do not add `sync 9s.pics headscale` to the ddns CronJob.
- **`9s.pics` has no apex `NS` and no apex `A`**, yet reports `correctly_delegated` because that
  field only reflects the parent (`.pics`). `dig 9s.pics NS` returns nothing and
  `https://9s.pics` does not resolve. Restore the two NS rrsets if the apex should exist.
- **`2143-59s/README.md:85-88` is stale**: it documents k8gb NS delegation to `ns1/ns2/ns3.9s.pics`.
  `ns1.9s.pics` (`174.138.108.28`) times out and the SOA is `get.desec.io`, so deSEC serves the zone.
