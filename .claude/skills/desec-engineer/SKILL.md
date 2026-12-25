---
description: deSEC public DNS — seven zones, the two sinks every name CNAMEs into, and the rules that keep DNS-01, mail and the 15-minute DDNS job working
argument-hint: (none — invoked as skill://desec-engineer)
allowed-tools: Bash(desec *), Bash(dig *), Bash(porkbun *), Bash(curl *), Read, Search, Find, Edit
tool-hints: |
  Read-only unless asked: list-domains/domain-info/get-records/export-zone and dig are safe.
  add/change/delete-record, new/delete-domain and every token mutation are writes.
  Never pass --token or --debug-http — both put the token somewhere it is visible.
  Four zones' A records belong to the ddns CronJob: write those in argo or they revert in 15 min.
---

# deSEC

Public DNS for seven zones; `aross.studio` is a second account. `desec <cmd> --help` covers the CLI.
Zone inventory, ownership and known drift: `zones.md`.

## What you cannot read off the repo

**Two sinks.** Every public name lands on the home WAN IP (ddns CronJob,
`argo/workloads/ddns/cronjob.yaml:94-97`) or on the static DigitalOcean floating IP
`174.138.108.28`. Most names are CNAMEs into one of them. Work out which before debugging — a name
pointing at "the wrong" IP is usually deliberate.

**Four zones' A records are not yours.** The CronJob writes `john2143.com @ * ts`, `2143.me m`,
`dsstar.us @`, `balabusta.homes @ *` every 15 minutes, and only the RRsets it names — other records
in those zones are safe to edit. It also owns the AAAA RRsets `john2143.com @ * ts rots6` and
`balabusta.homes @ *`; those name per-service VIPs on `2600:4040:25fc:8df1::/64`, not the WAN
address (`zones.md`).

**`correctly_delegated` says nothing about the zone's contents.** It only reflects the parent's NS.
`9s.pics` reports clean with no apex NS and no apex A at all.

**Writes are rate-limited per domain**: 2/s, 15/min, 100/h, 300/day, `429` + `Retry-After`. Seeding
a zone record-by-record cannot work: write a zonefile, then `desec import-zone -f <file> <zone>`
(`-d` dry-runs it).

**`change-record` replaces an RRset; `add-record`/`update-record` append.** The replace form with one
value deletes the rest of the set — five MX records become one.

**TTL floor is 900s**, everything in use is 3600, so a wrong write lives for an hour. Check the
authority before blaming a cache: `dig @ns1.desec.io <name> <type>`.

## Adding a zone

Registrar NS → `ns1.desec.io` + `ns2.desec.org`; `desec new-domain <zone>`; publish the `DS` from
`desec domain-info <zone>` at the registrar (`porkbun dns create-dnssec-record`, see below); wait for
`security_status: secure`. Then, as applicable:

- **apex must follow the WAN IP** → add `sync <zone> @ '*'` to the CronJob *and* give the ddns token
  rights on the new zone (OpenBao → ExternalSecret; rotate per the "Public DNS" section of
  `docs/fleet-patching.md`). If a CNAME into `john2143.com` does the job, prefer it and change nothing.
- **certificates over DNS-01** → add the zone to a solver's `dnsZones` in
  `argo/workloads/cert-manager/templates/cluster-issuer.yaml`. A second deSEC account needs its own
  solver and token, as `aross.studio` has.
- **LAN split-horizon** → forward zone on the router; see `skill://network-engineer`, `dns.md`.

## Access

`desec` reads `~/.config/desec/token`: the admin token, with create-domain and manage-tokens on,
delete-domain and auto-policy off. Workload tokens are not interchangeable — `k3s-ddns` is scoped to
four zones and the cert-manager ones cannot create a domain. A fresh token can write *every* zone
until you flip its default policy to `--no-write` and allow one zone, which is how the scoped ones
are made.

## Registrar: Porkbun CLI

`porkbun` (0.3.2) covers the registrar, not just DNS: domains, nameservers/glue, DNS and DNSSEC.
It is installed but not authenticated by default: `porkbun auth status` reports "No API
credentials" until `PORKBUN_API_KEY`/`PORKBUN_SECRET_API_KEY` are exported or `porkbun auth login`
approves a key pair in the browser and writes `~/.config/porkbun/config.json`. Never print the
keys.

- Discover: `porkbun commands "<task>"`, `porkbun <group> <command> --help`, `porkbun schema <cmd>`.
- DS, i.e. "add DNSSEC" at the registrar: `porkbun dns get-dnssec-records <zone>`;
  `porkbun dns create-dnssec-record <zone> --keyTag <tag> --alg 13 --digestType 2 --digest <hex>`
  (alg/digestType are validated against registry policy; `--dry-run` checks without sending).
- NS/glue: `porkbun domain get-ns|update-ns <zone>`, `get-glue|create-glue|delete-glue`;
  records: `porkbun dns retrieve|create|edit|delete`.

Writes prompt unless `--force`; `--dry-run` validates without changing. A DS only validates once
`dig +dnssec SOA <zone> @1.1.1.1` shows `ad` and `desec domain-info <zone>` reports `secure`.

## Safety

Read-only unless asked. `delete-domain` and `import-zone --clear` reach everything CNAME'd into the
zone: state what stops resolving before running them. Never print the token, paste it into a report,
or let it reach a command line.
