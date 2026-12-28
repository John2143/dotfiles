# Fleet deploys and patching

**Git is the deploy.** Every push to `master` on `git.2143.me` deploys every NixOS host, except pushes
that touch only docs (`paths-ignore` in the workflow). Both jobs run on Forgejo Actions; GitHub
`John2143/dotfiles` is a push mirror with Actions disabled.

| Job | When | What |
|---|---|---|
| `fleet-deploy.yml` | every push to master, plus `workflow_dispatch` | `scripts/fleet-deploy.sh` builds every host's closure once on the runner, then `tofu apply` in `tofu/fleet-deploy` runs `scripts/deploy-host.sh` per host |
| `fleet-bump.yml` | Sundays 09:00 UTC (04:00 America/New_York, 05:00 in summer), plus `workflow_dispatch` | `scripts/fleet-bump.sh` bumps `nixpkgs`, `nixpkgs-stable` and `nixpkgs-master`, checks that every host still evaluates, pushes `flake.lock`, and dispatches `fleet-deploy.yml` |
| CronJob `renovate` in 2143-Labs/argo | Sundays 05:00 America/New_York | opens dependency PRs on argo only (`workloads/renovate/`); it does not touch this fleet |

It replaced `fleet-patch` (the workflow, the script and the office unit) on 2026-12-22.

How a run behaves:

- **Order.** `office` is the canary: if it does not build or deploy, nothing else is touched. Then the
  other hosts, with the k3s servers one at a time per cluster: `arch → closet → nas`, and
  `pite → plat-nyc → plat-home → plat-bos`. A host that fails holds the ones after it.
- **Self-rollback.** A host that fails its health checks goes back to the generation it was running.
  Hosts without deadman also arm a 30-minute rollback timer first, in case ssh is lost.
- **Never reboots.** A new kernel waits: `REBOOT NEEDED` is the steady state, not a failure. The
  `github` host runs the job, so it is only ever staged (`STAGED (host runs the CI job)`) and takes the
  new generation at its next reboot.
- **Bursts of pushes.** Forgejo queues every push. Each run checks out the newest master and exits at
  once if that commit is already deployed.
- **Skip a deploy** by putting `[skip ci]` in the merge commit's title, for example when only the
  MacBook changes. It only postpones: the next push that deploys takes the skipped commits with it.
- **Every deployed commit switches every host**, even when nothing relevant to it changed: the system
  embeds the flake's git revision. Services restart only if their own unit changed.

What the jobs trust, and what to change when rotating anything:

- OpenBao role `auth/jwt-forgejo/role/ci-fleet-deploy` (2143-Labs/argo `scripts/bao-forgejo-ci.sh`),
  used by both workflows. The token lasts 10 minutes and is revoked once the keys are read. Policies:
  `fleet-deploy-read` and `github-nix-read`. It accepts only `John2143/dotfiles` on
  `refs/heads/master`, for push, schedule and `workflow_dispatch`.
- KV `consumers/data/john2143-com/default/fleet-deploy` — fields `ssh_private`, `ssh_public`,
  `ntfy_file` and `rots4_deploy_key`. The public half of `ssh_private` is also the `fleet-deploy-ci`
  entry of `my-keys` in `flake.nix`. To rotate it, first deploy the new public key next to the old one,
  then change the KV entry, then remove the old key. `rots4_deploy_key` is the read-only Forgejo deploy
  key `dotfiles-fleet-rots4` on `2143-Labs/rots4`, for the private `rots4` flake input
  (`git+ssh://git@git.2143.me/2143-Labs/rots4`).
- KV `consumers/data/john2143-com/default/github-nix-token` — field `token`, a github.com token the
  job puts into `NIX_CONFIG` (`access-tokens`) so nix does not share the anonymous 60/hour API bucket.
  Forgejo's job token is no use against api.github.com.
- `scripts/fleet-known_hosts` — the host keys CI pins instead of reading a `~/.ssh`;
  `scripts/forgejo-known_hosts` — git.2143.me's SSH host key, for the rots4 fetch.

The runner gives the job a curated `PATH` (`runnerCommon.extraPackages` in
`nixos/github-configuration.nix`), with no `tofu` and no git identity, so the workflows wrap their
scripts in `nix shell nixpkgs#…` and jobs that commit set `GIT_AUTHOR_*`/`GIT_COMMITTER_*`. On that
host `nixpkgs` is pinned in `/etc/nix/registry.json` to the revision the system was built from, so
those tools do not float.

Run it by hand, from `~/dotfiles` or with the workflow's "Run workflow" button:

```fish
fj actions dispatch fleet-deploy.yml master                      # deploy master to every host
fj actions dispatch fleet-deploy.yml master -I dry_run=true      # build and plan, change nothing
fj actions dispatch fleet-deploy.yml master -I only="mirror vpin"
fj actions dispatch fleet-bump.yml master -I dry_run=true        # would the bump evaluate?
```

`only` adds each host's predecessors in its chain, and skips the canary unless it names `office`.
Follow runs under **Actions** at `https://git.2143.me/John2143/dotfiles/actions`.

## What builds without being asked

Nothing rebuilds dotfiles on a schedule. The only recurring builds are in CI:

| What | When | Result |
|---|---|---|
| `build-frigate-genai.yml` in dotfiles | on push to the frigate/nix paths, or by hand | builds both images, pushes to attic and ghcr, then bumps the tag in `2143-Labs/argo` |
| `attic-push-queue.timer` | 2 min after the previous run, on every host with attic | uploads paths queued by the post-build hook; it builds nothing |

Consequence for `omp`: it is `pkgs-master.omp` (nixpkgs master), so the weekly bump of
`nixpkgs-master` moves it. Hydra often has not built master's omp for x86_64-linux yet. The first
Linux host to switch then compiles it, the attic post-build hook uploads it, and the other hooked
hosts substitute it from attic. There is no warmer job.

`fleet-deploy` sends its table to ntfy when a host needs attention, and always after the weekly bump,
summarised in the notification title. `fleet-bump` notifies when it fails. The argo Renovate CronJob
pushes nowhere: its surface is `kubectl -n renovate get jobs` and the Dependency Dashboard going stale.

GPU hosts (`big`, `arch`) are the exception to `switch`: if the loaded NVIDIA kernel module
differs from the driver the new generation activates, the job only stages it for the next boot
and the row says `STAGED (nvidia X → Y): REBOOT NEEDED`. Activating new NVIDIA
userspace on top of an old kernel module breaks NVML ("Driver/library version mismatch")
until reboot, which would take the frigate pod's GPU away on any restart. Until you reboot
them they keep running the old generation with a working GPU.

## Public DNS

`ddns/desec-ddns` (argo `workloads/ddns/cronjob.yaml`) keeps `john2143.com`,
`*.john2143.com`, `m.2143.me`, `dsstar.us`, `balabusta.homes` and `*.balabusta.homes` pointed
at the home WAN IP every 15 minutes. It replaces the deSEC timers that ran on home-pi. Any
error posts `desec-ddns failed` to ntfy.

To force a rewrite (this is also how you prove a new token can write):

```fish
ssh john@closet 'kubectl create job -n ddns ddns-verify --from=cronjob/desec-ddns --dry-run=client -o json' \
  | jq '.spec.template.spec.containers[0].env=[{"name":"FORCE","value":"1"}]' \
  | ssh john@closet 'kubectl create -f -'
ssh john@closet 'kubectl wait -n ddns --for=condition=complete job/ddns-verify --timeout=180s'
ssh john@closet 'kubectl logs -n ddns job/ddns-verify'
ssh john@closet 'kubectl delete job -n ddns ddns-verify'
```

## Where the outcome lives

On the runner (`ssh github`), in `/var/lib/containers/work-dotfiles/fleet-deploy-state/`; the same report
is attached to each run as the `fleet-deploy-report` artifact:

- `last-run.md` — one row per host. The run fails, and ntfy fires, if any row starts with one of the
  first six:
  - `FAILED (…)` — the reason is in the row; the detail is in `run.log`
  - `ROLLED BACK (…)` — a check failed after the switch and the host is on its previous generation
  - `LOCKED (deadman: …)` — an earlier boot or switch failed deadman's check; the run skipped the host
  - `TIMEOUT (copy)` — copying the closure took longer than `HOST_TIMEOUT`
  - `STALE` — the switch reported success but the host is not on the built generation
  - `NOT APPLIED` — tofu failed before reaching the host
  - `HELD (<host> not deployed)` — an earlier host in its chain did not deploy
  - `OFFLINE` — port 22 did not answer. **A name that does not resolve looks the same**.
    If a host stays `OFFLINE`, test its `ADDR` from the runner. An omp agent's `bash` tool has no
    `/dev/tcp`, so running the script there reports every host `OFFLINE`; run it with
    `/run/current-system/sw/bin/bash`
  - `REBOOT NEEDED`, `STAGED (…): REBOOT NEEDED`, `ok`, `ok (unchanged)`, `DRIFT (…)`
- `run.log` — this run's detail; `run.log.1` — the previous run.
- `deployed-rev` — the last commit a full run deployed with nothing needing attention.
- `fleet-deploy.tfstate` — losing it is harmless: the next run re-checks every host.

## Run it without CI

When Forgejo, the runner or OpenBao is down, run the same script from a clean checkout of master on
`office`, inside `tmux`. It uses your own ssh key:

```fish
FLEET_KNOWN_HOSTS=$PWD/scripts/fleet-known_hosts DRY_RUN=1 bash scripts/fleet-deploy.sh
FLEET_KNOWN_HOSTS=$PWD/scripts/fleet-known_hosts ONLY="mirror" bash scripts/fleet-deploy.sh
```

The tree must be clean, or hosts get a system built from uncommitted work. Its lock is per machine, so
make sure no CI run is active. State and report go to `~/.local/state/fleet-deploy/`.

## Hold the schedule

Under **Actions** on git.2143.me, pick the workflow, then **⋯ → Disable workflow**: `fleet-bump.yml` stops
the weekly bump, `fleet-deploy.yml` stops every deploy. For Renovate:

```fish
ssh closet 'sudo -n k3s kubectl -n renovate patch cronjob renovate --type merge -p "{\"spec\":{\"suspend\":true}}"'
```

Re-enable on the same page; resume the CronJob with the same patch and `{"spec":{"suspend":false}}`. A
missed window is not made up: dispatch the workflow by hand after re-enabling, and the CronJob with
`kubectl -n renovate create job --from=cronjob/renovate renovate-manual`.

## Roll back one host

```fish
ssh john@<ip> 'sudo -n nixos-rebuild switch --rollback'
```

This lasts until the next deploy, which puts the host back on master: revert the cause in git too.

On `arch`, `closet` or `nas`, do the cordon/LB steps from "Rebooting a k3s node" first: the
rollback restarts k3s, which means a 30–90 s API/ingress blip.

## What the weekly bump moves

`nixpkgs`, `nixpkgs-stable` and `nixpkgs-master`. `omp` is `pkgs-master.omp`, so it moves with
`nixpkgs-master`; nothing else comes from master.

There is no separate CI job for omp: when Hydra has built master's omp, a bumped pin
substitutes from cache.nixos.org; when it has not, the first host builds it and attic serves it. Attic's post-build hook (`nix.settings.post-build-hook`) is
still what caches the packages nixpkgs never builds; it is on for every host that imports the
attic module — office, arch, big, closet, pite, vpin, secu, term, github and the `vm-*`
clones — but not for `nas` (the cache server itself), `steam`, `mirror` or `installer`. The
hook only appends to `/var/lib/attic-push-queue/paths`, and `attic-push-queue.timer` drains
that spool with one batched `attic push` every 2 minutes (5 minutes after boot).

To move omp out of cycle:

```fish
cd ~/dotfiles && nix flake update nixpkgs-master   # commit and push: that deploys it, canary first
```

If a deploy fails with `unable to download 'http://nas.ts.2143.me:8280/2143nix/nar/<hash>.nar':
HTTP error 500`, the cache is the problem, not the deploy — nix treats a substituter
500 as fatal and does **not** fall through to `cache.nixos.org`. Stop atticd for the
run and it falls back cleanly (`sudo systemctl stop atticd` on nas). Failure modes,
the watchdog and the DB's location are documented in `attic-cache.md`.

Check whether the pinned omp is already cached (a 404 means the canary will compile it):

```fish
out=$(nix eval --raw --impure --expr '(builtins.getFlake (toString ./.)).inputs.nixpkgs-master.legacyPackages.x86_64-linux.omp.outPath')
curl -sS -o /dev/null -w '%{http_code}\n' "https://cache.nixos.org/$(basename "$out" | cut -d- -f1).narinfo"   # 200 = cached
```

Not every input rides the weekly bump. `llm-agents` (numtide's flake; supplies `agy`, the
Antigravity CLI, on office, arch, mac and macbook) stays at its locked revision until someone
moves it: `nix flake update llm-agents`, then rebuild. `agy`'s built-in self-updater cannot
replace the `/nix/store` binary, so an "update available" notice means this bump. The input
deliberately has no `inputs.nixpkgs.follows`: following dotfiles' nixpkgs would change every
derivation hash and miss numtide's binary cache.

## What a bump actually costs

Measured on office, 2026-11-13: a single `nix flake update` that moved `nixpkgs`
(2026-11-07 → 2026-11-11) *and* `omp` (18.18.6 → 18.20.0) asked for **570
derivations, 453 of them `bun-pkg-*`**.

That `bun-pkg-*` share was omp's own closure, built from the fork then. It now comes from nixpkgs
master, and Hydra often has not built it there yet, so expect it on the canary's build after a bump.

Three kinds of package can never be substituted and always build on the first
host after a nixpkgs bump:

- **unfree** — `steam`, `discord`: cache.nixos.org never builds them, so attic
  only has what a host already built under the *current* hash;
- **locally overridden** — `voxtype` (`vulkanSupport = true` plus the `sqlite`
  buildInput in `nixos/shared-configuration.nix`): an override is in no binary
  cache, by construction;
- **module wrappers** — `firejail-wrapped-binaries`, the fhs/bwrap wrappers,
  waybar's unit and fish completions: local-only artifacts.

Consequence: never rebuild several hosts by hand in parallel after a bump — each would build the same
500-odd derivations. `fleet-deploy` builds everything once on the runner and copies the results.

## Roll back a bump

```fish
git -C ~/dotfiles revert <chore(fleet): weekly input bump …>   # push it: the push deploys the revert
```

Disable `fleet-bump.yml` until the cause is understood: next Sunday's run bumps to branch head again and
undoes the revert. To stop every deploy at once, disable `fleet-deploy.yml`;
`bao delete auth/jwt-forgejo/role/ci-fleet-deploy` makes both jobs fail at login instead of touching a host.

## Roll back an argo bump

Revert the merged Renovate PR on `main`; ArgoCD self-heals it. Never re-pin an image by hand:
`automated: {prune, selfHeal}` will revert the edit anyway.

## Rebooting a k3s node

**Never start a reboot between 08:11Z and 10:15Z, and never reboot the same node twice in one day
before the next 09:00Z checksum pass.** `nightly-backup` folds every volume into a new snapshot file at
08:00Z, which invalidates every checksum on disk; the daily `snapshot-data-integrity` pass
(`argo/apps/longhorn.yaml`) reaches full coverage at 10:15Z — measured 2026-11-26: 0% at 09:00, 38% at
09:30, 67% at 10:00, 100% at 10:15. A reboot before coverage completes rebuilds by block comparison:
630 s and 218 GB instead of 180 s and 8 GB.

This binds manual reboots. kured does not read this rule and will take a queued reboot whenever it likes,
so never leave a pending NixOS generation across that window: `nixos-rebuild switch` activates at once and
leaves none, while `boot` queues one. Check `kured_reboot_required` before leaving the fleet unattended.

Not needed for deploys (they never reboot). `kured` reboots `arch`,
`closet` and `nas` one at a time, Wednesdays 12:00–17:00 America/New_York, and only when that
node's own `deadman needs-reboot` gate says the cluster can absorb the loss (all nodes Ready,
no degraded Longhorn volume, and every *existing* `openbao-N` / `*-db-N` pod Running and Ready —
a hibernated or scaled-to-zero CNPG cluster has no pod, so it is neither inspected nor an
obstacle). It has been configured since 2026-11-03, but until argo #23 (2026-12-23) its gate could not
reach the API and always answered "no", so it never rebooted anything. Its cordon is what makes
CNPG move each primary, so a kured reboot needs no promotion step. Expect the
`lh-volume-degraded` alert for up to ~1 h afterwards while replicas rebuild.

Expect the **ExternalSecret-backed apps to go `Degraded` for a few minutes** as well: the
reboot drops the `ClusterSecretStore`'s connection to OpenBao, every `ExternalSecret` retries
into `ClusterSecretStore "openbao" is not ready`, and ArgoCD's `ExternalSecret` health check
turns those Applications red. It clears by itself — observed 2026-11-23: the store was
`Ready=True` four minutes after the last node returned, and the fleet was back to 134
`Healthy` within ~10 minutes. One still `False` *after* the store is `Ready` is only waiting
out its retry backoff; `kubectl annotate externalsecret <name> force-sync=$(date +%s)
--overwrite` proves it immediately.

This procedure remains the way to reboot **big** or **pite** (kured does not manage them, and
they hold no cluster-wide kubeconfig to gate on) and to reboot a control plane outside the
window. The full procedure is `~/repos/argo/docs/node-maintenance.md`; the deviations that
matter:

**1. Gate.** Every row must show `READY` = `INST`. If any row is short, stop: the promote
target may not be ready.

```fish
ssh john@closet 'kubectl get clusters.postgresql.cnpg.io -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,INST:.spec.instances,READY:.status.readyInstances,PRIMARY:.status.currentPrimary'
```

**2. Promote** every primary the node holds onto another node. Each switchover drops that
database's connections for a few seconds. Rerun the gate afterwards; `PRIMARY` must show the
new instance.

```fish
ssh john@closet 'nix run nixpkgs#kubectl-cnpg -- promote <cluster> <instance-on-other-node> -n <namespace>'
```

**3. Cordon, add `node.kubernetes.io/exclude-from-external-load-balancers`, and wait for the
router to withdraw the node** (`prefix-count=0` for that address).

**4. Selective drain, not a full drain.** A full drain cannot finish: Longhorn's
`node-drain-policy` is `block-if-contains-last-replica`, and every CNPG instance volume plus
`loki-write-0/1` has exactly one replica. Always `--dry-run=client` first and check the
listed pods against the stay list.

Closet (evicted 61 pods on 2026-10-31):

```
!cnpg.io/cluster,longhorn.io/component!=instance-manager,app notin (home-assistant,minecraft),app.kubernetes.io/name!=za-mullvad,statefulset.kubernetes.io/pod-name!=loki-write-1
```

Stay list: the five `*-db-2` CNPG pods, `home-assistant` (Zigbee stick `/dev/ttyUSB0` is on
closet), `minecraft`, `za-mullvad`, `loki-write-1`, the instance-manager.

Big (evicted 21 pods on 2026-10-31):

```
!cnpg.io/cluster,longhorn.io/component!=instance-manager,app notin (frigate,matter-server),app.kubernetes.io/name notin (ee-mullvad,tempo),statefulset.kubernetes.io/pod-name notin (loki-write-0,mimir-1,loki-chunks-cache-0,loki-results-cache-0)
```

Stay list: the CNPG instances, `frigate` (big has the only allocatable GPU), `matter-server`,
`ee-mullvad`, `tempo-0`, `mimir-1`, `loki-write-0`, both loki caches, the instance-manager.

Before reusing a selector, re-check it against `kubectl get pods -A --field-selector
spec.nodeName=<node>`; pods added since 2026-10-31 may belong in the stay list. A wrongly
evicted pinned pod only goes Pending until the node returns; no data is lost.

**5. Reboot**, then follow the "Return" section of `node-maintenance.md`. Pods that were moved
do not move back, which is fine.

**`secu`** is the exception to everything above: reboot it only with its LUKS unlock USB
inserted, or type the passphrase at its console (`nixos/modules/disko_secu.nix:26-27`). Since
`9153cef` the initrd also waits 10 s for `/dev/disk/by-partlabel/CRYPTKEY` and then falls back
to that prompt (`keyFileTimeout`; the scripted-stage-1 `fallbackToPassword` is a removed option
with no effect), so a missing stick is a prompt rather than a boot that never gets there.

**`pite`** permanently carries the exclude-from-LB label; never remove it on return.

## Rebooting `github`

It runs the CI jobs for every repo, so a reboot kills whatever is running. Look for jobs first: a
Forgejo runner with a job has more than `1` process, and each GitHub job shows a `Runner.Worker`.

```fish
ssh john@github 'for n in (seq 5 12); echo runner-$n (wc -l < /sys/fs/cgroup/system.slice/forgejo-runner-$n.service/cgroup.procs); end; pgrep -l Runner.Worker'
```

When nothing is running, `ssh john@github 'sudo systemctl reboot'`, then check that all 11 runners are
`active` and that `uname -r` shows the new kernel:

```fish
ssh john@github 'uname -r; systemctl is-active forgejo-runner-{5,6,7,8,9,10,11,12} github-runner-{john2143-com,oh-my-pi,timestone-dev}'
```

Do not count on a quiet moment: on 2026-12-27/28, Sunspot's jobs kept runners 9–12 busy back to back and
a script waiting for all 11 to be idle found no gap in almost seven hours. Pick a time when nobody is
pushing to Sunspot. Stopping each runner once it is idle also avoids killing jobs, but it leaves CI short
of runners until the last one finishes; if you give up, start the stopped ones again.

## How long a run takes

The runner builds every closure, so the hosts only copy and switch. A push that changes little takes
minutes. A fresh bump takes longer, mostly for the aarch64 hosts (`pite`, `vpin`, `mirror`, `aman`,
`term`): whatever Hydra has not built yet is compiled on the runner under emulation. Seeing `rustc` or
`cc1` there with high load is that, not a hang. The job is capped at 300 minutes.

`HOST_TIMEOUT` (default 1800 s) caps only the copy to one host. A `TIMEOUT (copy)` row is usually a host
far behind on a slow disk or link. What it already received stays there, so a rerun with
`-I only=<host>` resumes. For more room, run it without CI (above) with `HOST_TIMEOUT=7200`.

A small host can be too slow to answer SSH right after a long copy: on 2026-12-27 that stopped the deploy
of `aman` before it changed anything. Run it again.

## When a host fails

Read `run.log` before rerunning; the row names the step that failed. Then fix the cause in git, or rerun
that host with `-I only=<host>`.

The runner builds everything, so a **full disk on `github`** can fail a whole run, or a host that has
nothing to do with it. Image builds run on the same machine:

```fish
ssh john@github 'df -h / /nix /var/lib/containers'
fj actions tasks -r John2143/dotfiles | head -5        # is a build still running
```

**A bumped `nixpkgs` can silently drop an option you still set.** `mkRemovedOptionModule` only
throws when something *reads* the option; once the module that consumed it is gone, nothing
does, so the definition stays, the build succeeds, and the setting is ignored.
`boot.initrd.luks.devices.<name>.fallbackToPassword` and disko's `preLVM` are both in that
state since the scripted stage 1 was removed. Read values back rather than trusting the file —
`nix eval --json '.#nixosConfigurations.secu.config.boot.initrd.luks.devices.cryptroot'` failed
on `preLVM` the moment it was asked, which is how this one was found.

## A LOCKED host (deadman)

Every k3s node except office runs `nixos/modules/deadman.nix`. After each boot and each live
switch it proves itself: `k3s` and `sshd` running, the API reporting the node `Ready`, and —
for a switch — a node lease renewed after the switch started. If it cannot within 15 min
(boot) or 10 min (switch), it points the profile at the last generation that passed, switches
to it, writes `/var/lib/deadman/locked`, and publishes the node condition `DeadmanLocked`.

A lock is a **freeze, not a cordon**: the node keeps serving, fleet-deploy skips it (row `LOCKED`, and the run fails), and kured
holds every reboot cluster-wide. Grafana's `deadman-locked` alert fires.

```fish
ssh john@<host> 'deadman status'                   # state, why, last good, last result
ssh john@<host> 'deadman needs-reboot; echo $status'   # 0 = kured may reboot it
```

Fix the cause in `~/dotfiles`, clear the lock, then push or dispatch with `-I only=<host>` (a locked host
is never deployed to):

```fish
ssh john@<host> 'sudo deadman unlock'
```

`unlock` moves the lock file aside, records `unlocked by john`, and republishes
`DeadmanLocked=False`. It does **not** deploy anything, so a host can be unlocked and still be
on the older generation — check `deadman status` (`current` versus `default`).

Deadman is also kured's reboot sentinel on the control planes:

- `deadman needs-reboot` answers "reboot" only when the booted kernel differs from the
  profile's **and** the whole cluster passes its gate (all nodes Ready, no degraded or faulted
  Longhorn volume, exactly three `openbao-N` pods, and every `*-db-N` pod that exists Running and
  Ready). The check reads pods, so a cluster scaled to zero — CNPG hibernation leaves the CR but no
  pods — is invisible to it and can never hold a reboot.
- Any error — a locked node, a switch in flight, an unreachable API, a missing cluster
  kubeconfig — answers "do not reboot". That is why kured only runs on arch, closet and nas:
  only those three can read `/etc/rancher/k3s/k3s.yaml`. `sudo deadman gate` prints the same
  verdict by hand.
- kured runs it from its own pod, so argo `apps/kured.yaml` enters the host's network namespace first
  (the API address is `127.0.0.1:6443`) and gives kured 320Mi for the gate's `kubectl`. A gate that says
  yes by hand while kured's `kured_reboot_required` metric stays 0 means that wrapping is broken.

## After a bare reboot: a pod stuck in ContainerCreating

This is usually a corrupted ext4, not a scheduling problem. The journal recovers, but the CSI
driver runs `fsck -p` (preen), which refuses anything it cannot fix safely, so `MountDevice`
fails forever with:
```
'fsck' found errors on device /dev/longhorn/<pvc> but could not correct them
/dev/longhorn/<pvc>: UNEXPECTED INCONSISTENCY; RUN fsck MANUALLY.
```
Repair it on the node the volume is attached to (`kubectl -n longhorn-system get
volumes.longhorn.io <pvc> -o jsonpath='{.spec.nodeID}'`):
```fish
ssh john@<node> 'sudo e2fsck -fn /dev/longhorn/<pvc>'     # read-only: see the damage first
ssh john@<node> 'sudo e2fsck -fy /dev/longhorn/<pvc>'     # repair
ssh john@<node> 'sudo e2fsck -fn /dev/longhorn/<pvc>'     # exit 0 = clean
```
Two traps, both hit on 2026-11-02:
- **Back up the block device first** if the data matters. A 50 GiB volume with 12 GiB used
  compressed to 36 GiB, so do not assume it fits on the node — closet had exactly 50 GiB free.
- **Do not delete the stuck pod between repairing and it starting.** Deleting it detaches the
  volume, the next attach starts a fresh engine from the replicas, and the repair is gone. The
  repair only sticks if you fix the engine that is already attached and then let the kubelet's
  own retry (up to ~5 min of backoff) mount that same engine.
- ArgoCD's `selfHeal` will undo a `kubectl scale --replicas=0` on a managed Deployment, so you
  cannot buy a quiet window that way without changing git.

## Reading `sd*` on a node after a reboot

A node's `sd*` letters are **iSCSI LUNs, not disks, and not stable identities**. Every attached
Longhorn volume is one target `iqn.2019-10.io.longhorn:pvc-<uuid>`, and the kernel numbers the
resulting disks in the order sessions log in, so a re-enumeration reassigns them: the `sdg` you
read at boot need not be the `sdg` you read ten minutes later. Name volumes by `pvc-…`/IQN and map
the two rather than trusting a letter:

```fish
sudo iscsiadm -m session -P 3 | grep -E 'Target:|Attached scsi disk'
sudo k3s kubectl -n longhorn-system get volumes.longhorn.io \
  -o custom-columns=NAME:.metadata.name,STATE:.status.state,ROBUST:.status.robustness,NODE:.status.currentNodeID
```

Expect one **scary but harmless** burst in the kernel log when several volumes re-attach at once:

```
sd 8:0:0:1: [sdg] Sense Key : Medium Error [current]
sd 8:0:0:1: [sdg] Add. Sense: Unrecovered read error
critical medium error, dev sdg, sector 0 op 0x0:(READ) flags 0x0 phys_seg 1 prio class 2
device offline error, dev sdg, sector 0 ...
sdg: unable to read partition table
sdg: Attached SCSI disk          # one second later, and possibly a different size
```

That is one LUN's initial partition-table read stalling past the ~60 s SCSI timeout — the journal
shows it as `FAILED Result: hostbyte=DID_OK … cmd_age=59s` — not bad media: the target was still
starting that volume's engine. The kernel drops the device, the session re-logs in, the letters
reshuffle and the volume is healthy again immediately. Seen once on `nas`, 106 s into the
2026-12-08 boot; nothing since, and both `tank` and every Longhorn volume were clean.

So a `medium error` on a Longhorn LUN never means "replace a disk" — it means the engine was not
serving that volume inside the timeout. Real disk failure appears on the *physical* members
(`sda`–`sdf`, nvme) and in `zpool status`.

Second trap: a node's **tty1 console shows stale scrollback**, not current state. The screen on
`nas` still displayed that 2026-12-08 boot error three days later because nothing had written to
the tty since. Timestamp console lines against `uptime`/`who -b` before believing them.

## Adding a host

1. Add it to `tofu/fleet-deploy/hosts.json` as a `leaf`, with an `ADDR` **the runner can resolve**
   (`ssh github 'getent hosts <addr>'`). A k3s server goes into a chain instead: give it `AFTER`, and its
   own resource with the matching `depends_on` in `main.tf`.
2. Pin its key: `ssh-keyscan -H -t ed25519 <addr> >> scripts/fleet-known_hosts`, after comparing it with
   the key read on the host itself (`/etc/ssh/ssh_host_ed25519_key.pub`). CI never trusts an unknown key.
   For ssh between hosts, also add it to `programs.ssh.knownHosts` in `nixos/modules/fleet-patching.nix`.
3. The host must already accept the CI key (`fleet-deploy-ci` in `my-keys`), and the first deploy is what
   installs it. So do that one from `office`: see "Run it without CI", with `ONLY=<host>`.
4. Push. Check that its row is `ok`, not `OFFLINE`.

## When a rollback leaves Immich down on nas

Immich migrates its database on first start and cannot be downgraded. If a
deploy upgrades Immich and then rolls `nas` back, the old Immich restarts in a
loop ("Downgrades are not supported"). Do not restore a backup: move `nas`
forward again.

1. Check that no deploy is running, then find the newer generation:
   `ls -l /nix/var/nix/profiles/ | grep system-`
2. Switch to it by hand. Unlike the deploy, this does not roll back when a
   single unit fails; `deadman` still guards k3s and sshd:
   `sudo nix-env -p /nix/var/nix/profiles/system --switch-generation <N>`
   `sudo /nix/var/nix/profiles/system/bin/switch-to-configuration switch`
3. Expect `{"res":"pong"}` from `curl -s http://localhost:2283/api/server/ping`.

Run it in `tmux` or at the console, because SSH may drop during the switch.
