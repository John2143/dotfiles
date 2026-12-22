# Tempo

Trace store. The smallest surface of the three signals, because Tempo is deliberately not exposed
to the LAN.

## The path a trace takes

Apps send OTLP to Alloy — `alloy.observability.svc:4317` (gRPC) or `:4318` (HTTP) — which batches
and exports to `tempo.observability.svc:4317` (insecure). Nothing reaches Tempo directly; if traces
are missing, the fault is usually in Alloy (`alloy.md`) or in the app's exporter config.

## No LAN query endpoint

Tempo is ClusterIP only, with no LAN address at all. (The ingest-only `tempo-otlp-lb`,
`192.168.6.27:4317`, existed for the nonprod cluster and was removed with it on 2026-12-19.)

Query traces through Grafana (`https://grafana.ts.2143.me`, datasource uid `tempo`), which is
also where the Loki↔Tempo datasource link is wired.

## Retention

7 days (`argo/apps/tempo.yaml:30`; verified 7d returns data, 8d does not) — **while the compactor is
healthy**. Retention runs in the compactor; when it cannot read a block's meta, nothing is deleted
and `tempodb_blocklist_length` climbs (it reached ~2,000 against a steady ~330 in Nov 2026).

## Crash loop: compactor stuck in `Starting`

Symptom: `tempo-0` restarts about every 60 s, `/ready` returns 503, and `/status/services` shows
`compactor` in `Starting` while everything else is `Running`. Tempo's `up` is 0.

Mechanism: at startup the compactor runs its first blocklist poll synchronously
(`tempodb/tempodb.go`, `EnablePolling`). If any `meta.json` / `meta.compacted.json` in
`tempo-blocks/single-tenant/` points at a SeaweedFS chunk that no longer exists, the filer retries
each read for 13 s or more. The poll then takes minutes (`tempodb_blocklist_poll_duration_seconds`
went from ~2.5 s to ~300 s), and the liveness probe kills the pod before it finishes. A pod that
started before the chunks went missing keeps running, so the break only shows on the next restart.
Changing Tempo's config does not cause or fix it.

Find the bad metas (read-only, from inside the filer pod): list block folders with
`curl -H 'Accept: application/json' 'http://127.0.0.1:8888/buckets/tempo-blocks/single-tenant/?limit=500'`
(page with `lastFileName`), fetch each meta with `?metadata=true` to get its chunk `file_id`, then
`curl -I http://<volume-pod-ip>:8080/<file_id>`. A 404 counts only if a second read of the entry
still shows the same `file_id`: Tempo deletes `meta.json` right after copying it during compaction.

Fix used on 2026-11-11 (reversible, nothing deleted): rename each bad meta in place, e.g.
`curl -X POST 'http://127.0.0.1:8888/buckets/tempo-blocks/single-tenant/<id>/meta.compacted.json.quarantined-2026-11-11?mv.from=/buckets/tempo-blocks/single-tenant/<id>/meta.compacted.json'`.
Tempo finds blocks by their meta object, so it skips them. Moving the folders out of the bucket fails
("can not move across collection"), and moving them to another top-level prefix makes Tempo treat
that prefix as a tenant. Then delete `tempo-0` and confirm every module is `Running`.

## Span metrics

`traces_spanmetrics_{calls,latency,duration,size}_*` come from the `metrics-generator`'s
`span_metrics` processor and are remote-written to Mimir. They are load-bearing: the games-alerts
join-rejection alert (`games-alerts.yaml`) and two games-fleet panels read them, so removing the
processor "because the series count is high" breaks pages.

`apps/tempo.yaml` carries no `filter_policies` under
`metricsGenerator.processor.span_metrics` as of 2026-12-22, so every span produces span metrics,
including the Temporal SDK's `RunActivity:*` / `RunWorkflow:*` spans (module `temporalio_sdk`).
An `exclude` policy for `span.code.module.name` `regex` `^(h2|temporalio_sdk)` had been added for
rots-authserver's library-internal spans (h2 framing, Temporal SDK-core polling); rots4 #133
(2026-12-20) stopped the authserver exporting those (`rots_telemetry::otel_filter()` caps `h2`,
`hyper` and `temporalio_sdk_core` at `warn`), and Tempo retention deleted the corrupted block
`f215a7ea` at 2026-12-21 06:28Z. The policy was removed in argo #10 (card #3530) once
`{namespace="observability", pod="tempo-0"} |= "f215a7ea"` had been quiet for a day; removing it
restarted `tempo-0` and every module came back `Running`. Re-adding a filter policy is another
`tempo-0` restart — check that block log is quiet first.

To measure the effect of a filter change, read the gauge `tempo_metrics_generator_registry_active_series`
on the pod rather than inferring from a series count in Mimir, because the remote-write
flush lags the registry and stale series linger in instant queries for about five minutes:
`kubectl --context closet-as-admin get --raw '/api/v1/namespaces/observability/pods/tempo-0:3200/proxy/metrics' | grep registry_active_series`

TraceQL metrics `query_range` buckets align to the step grid: with `step=3600` they sit on the hour,
so a "20 minutes" window can include spans from up to an hour earlier (card #910). Use `step=300`
and count only buckets inside the window when checking a cutover.

Tempo accepts only `include` and `exclude` in a policy, parses the config strictly, and the
docs describe multiple policies as ANDed — ambiguous enough that you must measure the result rather
than trust the shape. A wrong key stops Tempo from starting
(`field include_any not found in type config.PolicyMatch`), and `exclude_services` is ignored once
`instrument` is set. Verify a candidate config with the deployed binary before merging:

```
helm template tempo tempo --repo https://grafana-community.github.io/helm-charts --version 3.2.2 \
  -n observability -f <(yq -r '.spec.source.helm.values' apps/tempo.yaml) \
  | yq -r 'select(.kind == "ConfigMap" and .metadata.name == "tempo") | .data["tempo.yaml"]' > /tmp/tempo.yaml
docker run --rm -v /tmp/tempo.yaml:/conf/tempo.yaml:ro -e S3_ACCESS_KEY=x -e S3_SECRET_KEY=x \
  grafana/tempo:3.1.2 -config.file=/conf/tempo.yaml -config.expand-env=true -config.verify=true
```

`-config.verify=true` exits 0 on a good file and non-zero with the offending line on a bad one — worth
running because this change restarts `tempo-0`, and a restart is exactly when the compactor crash
loop surfaces (next section). Keep the chart version matched to `apps/tempo.yaml`'s `targetRevision`
and the image to the one the cluster runs (`3.2.2` / `grafana/tempo:3.1.2` on 2026-12-22).

## Correlation

`TraceId` on a Traefik access-log line opens the corresponding trace in Grafana — that is the
fastest route from "this request" to "where the time went", and it is why the access log is the
right starting point for latency questions.

In Explore's trace view, the Tempo datasource's **Temporal workflow** correlation (argo
`apps/grafana.yaml`, Tempo `correlations`) opens the span's run at
`https://temporal.ts.2143.me/namespaces/<ns>/workflows/<id>/<run>/history`. It needs the span
attributes `temporalWorkflowID` + `temporalRunID` (the SDKs' `RunActivity:*` / `RunWorkflow:*`
spans) **and** the resource attribute `temporal.namespace`. The link is hidden when any of the three
is missing. rots-authserver sets the namespace from `TEMPORAL_NAMESPACE`; any other service can
set it with `OTEL_RESOURCE_ATTRIBUTES=temporal.namespace=<ns>`. The link shows in Explore only, not
in dashboard Traces panels (grafana/grafana#131176). Separately, TraceQL metrics queries are
limited to 24 h, so Grafana's Traces drilldown shows "No data" when the time picker is set longer.

Traefik's tracing endpoint is configured in `dotfiles/nixos/closet-configuration.nix` and only
takes effect on a closet rebuild. A `TraceId` missing from access logs after a tracing change means
that rebuild has not happened — not that tracing is broken.
