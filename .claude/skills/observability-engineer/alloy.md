# Alloy — the collection pipeline

One agent, one config. Everything that reaches Loki, Mimir or Tempo passes through it, so when a
signal is missing for one source but present for others, look here before looking at the store.

## One config file

`workloads/alloy/values-prod.yaml` → `configMap.content` is the whole pipeline:

- `discovery.kubernetes` → `prometheus.scrape` per job → remote-write to Mimir
- `loki.source.kubernetes` / `kubernetes_events` / `journal` / `syslog` → `loki.write`
- `otelcol.receiver.otlp` → `otelcol.processor.batch` → `otelcol.exporter.otlp` → Tempo (traces) and
  `otelcol.exporter.otlphttp` → Mimir (metrics)

Component detail for the long-standing jobs:

| job | how it is scraped |
|---|---|
| `kubelet`, `cadvisor` | `role=node` discovery; kubelet `:10250` with `bearer_token_file` (SA token) and `tls_config.insecure_skip_verify`; cadvisor via `/metrics/cadvisor` |
| `kube-state-metrics` | chart app in the `kube-state-metrics` ns, `:8080` |
| `longhorn` | **one target per `app=longhorn-manager` pod** on `:9500`, `instance` = node name. Each manager reports only the volumes it owns and the replicas, engines and disks on its own node, so the old `longhorn-backend` Service target returned one node's slice (32 of 263 volumes on 2026-11-13). Five managers now report every volume. `prometheus.relabel "longhorn_metrics"` drops the per-backup families (cluster-wide — without the drop, five managers report each backup five times), `snapshot_actual_size`, `workqueue_*` and `rest_client_*` |
| `traefik` | `:9100` |
| `temporal` | relabel forces `<podIP>:9090` — the pods declare no container port |
| `keda` | `keda-operator-metrics-apiserver.keda.svc:8080` |
| `metallb-frr`, `metallb-speaker` | HTTPS `:9140`/`:9120` with bearer token; targets are dropped when they answer 401 |
| `observability` | static list: mimir, loki-read, loki-write, loki-backend, tempo, grafana, alloy `:12345` |

The remaining jobs in `mimir.md` (blackbox, cilium, etcd, hubble, nginx-gateway, node-exporter,
openbao, longhorn, status-1) are defined in the same `configMap.content` — read it there rather
than assuming a shape.

**Exception: `home-nodes` and `smartctl` are not Alloy jobs.** A standalone Prometheus on `pite`
scrapes host `node_exporter:9100` and `smartctl-exporter:9633` over the tailnet and remote-writes to
Mimir (`workloads/headscale/configmap.yaml:65-66`). `pite` is a tagged node, so its tailnet reach
comes from an explicit ACL rule — a target that goes down is far more often an ACL or name-resolution
problem than a dead exporter. Verified 2026-11-05: `big.local:9100` and `big.local:9633` were both
down while `curl http://100.64.0.24:9100/metrics` from `pite` returned 200 — the exporters were
healthy, the name did not resolve.

## The OTLP metric path

OTLP metrics are not filtered. `otelcol.receiver.otlp "traces"` sends its metrics output directly to
`otelcol.processor.batch "metrics"` and then `otelcol.exporter.otlphttp "mimir"`
(`http://mimir.observability.svc:8080/otlp`).

## Positions

Log positions live on the hostPath `/var/lib/alloy` (`alloy.storagePath` + `volumes.extra`), and the
log components (`loki.source.kubernetes`, `loki.source.kubernetes_events`) are clustered. A
restarted pod therefore resumes where it left off rather than re-reading, and deleting that path
re-ships from the current tail.

## Adding a source or a job

Edit `configMap.content`. (Until 2026-12-19 the nonprod hosts `np1`-`np3` also pushed to Loki
directly; nonprod is retired and they no longer exist.)

Never add a `cluster` label on a home job; see `mimir.md` for what that did to the series count.

## Coverage gaps

Two nodes ship nothing. The map, the evidence and the standing fix are owned by `local-logs.md` —
do not restate them here. The check is:

```
kubectl get pods -n observability -o wide -l app.kubernetes.io/name=alloy
```

One pod per home node is the healthy state.

## Changes deploy through argo

Edit → commit → push → sync. `kubectl apply` is never the path, and a live edit to the ConfigMap
will be reverted on the next sync. Defer to `argo-engineer`.
