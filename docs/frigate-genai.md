# Frigate GenAI — Architecture & Operations

## What it is

Frigate detects objects; this system describes what actually happened. A
dispatcher batches new camera events while nobody is at the workstation, groups
repeats into scenes, and describes each scene with **one local vision-model
call** on the office GPU. Everything runs on-premises: no cloud LLM, no spend.

## Architecture

```
Frigate ──MQTT──> mqtt-listener  (redo triggers only)
   │
   └─/api/events──> dispatcher ──300 s──> DrainWorkflow (genai-dispatcher)
                        │                     │
                        │ seat gate (Mimir)   ├─ collect: classify, merge, dedupe, label skips
                        │                     │  and queue PendingSceneWorkflow per scene
                        │                     └─ admit: signal queued scenes, priority order
                        │                            └─ PendingSceneWorkflow → GenAIWorkflow
                  office GPU host                    ├─ ffmpeg frames (genai-tasks-ffmpeg)
                  (Hyprland idle + VRAM)             ├─ pick_keyframes + crop_detection
                                                     ├─ describe_scene (genai-tasks-ollama)
                                                     └─ record result, write description
```

## Components

| Component | Mode | Replicas | Role |
|---|---|---|---|
| triggers | `--mode=triggers` | 1 | Runs `GenAIWorkflow`; owns `genai-tasks` activities |
| ollama worker | `--mode=genai-ollama` | 0–1 (KEDA) | Runs `describe_scene`, `pick_keyframes`, `crop_detection` on `genai-tasks-ollama` |
| dispatcher | `--mode=dispatcher` | 1 | Runs `DrainWorkflow` + `PendingSceneWorkflow` + intake/admission on `genai-dispatcher`; starts a drain every 300 s |
| ffmpeg | `--mode=ffmpeg` | 1 | `transcode_into_parts` on `genai-tasks-ffmpeg` |
| mqtt-listener | `--mode=mqtt-listener` | 1 | Rewrites an event description to `redo` and it is re-described |
| dashboard | `--mode=dashboard` | 1 | Event table, pause toggles, reprocess; mutating endpoints need an oauth2-proxy session or `GENAI_ADMIN_TOKEN` |

## Intake rules (`frigate_genai/intake.py`)

Pure functions, thresholds at module level.

**Skip** (labelled `Skipped: <reason>`, never described):
- audio labels (`speech`, `bark`, `yell`);
- a vehicle outside every household zone (cam02's `in_court` is the road);
- on cam01/cam06, a person or dog outside our zones for under 30 s;
- a must-keep label under 3 s **and** `top_score < 0.80`, except package and cam05;
- a low-priority label under 5 s or with `top_score < 0.75`.

**Keep**: must-keep labels (person, package, carriers, cat, dog, wildlife) are
described first; everything else (vehicles, face, umbrella, …) after.

Property membership comes from the detection box tested against the household
zone polygons in `/api/config` (feet and centre points): Frigate 0.18's event
API no longer returns `entered_zones`. If the polygons cannot be fetched, the
zone-based skips are disabled and events are kept — a config failure must never
silently suppress descriptions.

Events on one camera merge into a **scene** when the next starts within 120 s of
the previous end and the scene spans at most 600 s. A scene that shows the same
thing in the same box as the last *described* scene (IoU ≥ 0.5, within 30 min,
no person or package involved) is dropped as a repeat.

Measured intake: ~234 scenes/day, 162 must-keep, worst day 294.

## The per-scene workflow (`GenAIWorkflow`)

1. Model chosen when the scene is admitted from the backlog. One tag
   (`gemma4:12b`) serves every priority; it comes from
   `nixos/lib/local-model.nix`.
2. ffmpeg frames from the recording. No snapshot: the
   event snapshot has the detector box and class burned in
   (`snapshots.bounding_box` is true), which both leaks the answer and measured
   worse than a clean record frame. No frames → `Skipped: no recording`.
3. `pick_keyframes` — pixel-difference selection, max 8 frames.
4. `crop_detection` — the detector box from `/api/events/<id>`, cropped from the
   sharpest keyframe at quality 95, padded 0.6 (2.2× linear) and capped at 768 px
   on the long side: one *context* crop is the whole measured crop gain, and a
   second tighter crop adds nothing.
5. `describe_scene` — one call, `temperature=0`, `max_tokens=500`,
   `response_format=json_schema` (scene / subjects / action / confidence /
   needs_review). The prompt carries **Frigate's own facts as text** — label,
   duration, detector score, zone, `sub_label` — which is the largest measured
   win (dog recall 37→50 of 57, package 2→6 of 10, invented persons 5→1 of 19 for
   +9% tokens). Two malformed replies degrade to `confidence=low,
   needs_review=true`; they never raise.
6. `record_result` → `_state/results/<scene_id>.json`, **before** the Frigate
   write, then the description (retry 24×, 30 s → 30 min).
7. Weak must-keep results queue one retry on the same model (`retry_of` set, no
   second retry).
8. Frames and crop are deleted from S3.

## Model and provider config

The model is named in exactly one place: `nixos/lib/local-model.nix` holds the
Ollama tag, its measured VRAM footprint, and the slack the seat gate keeps below
that footprint. Everything else derives from it — `provider.json`'s model list,
`config.MODEL` / `STRONG_MODEL` / `MIN_FREE_VRAM_MB` (baked into the genai
image's environment as `FRIGATE_GENAI_MODEL` and
`FRIGATE_GENAI_MIN_FREE_VRAM_MB`), and omp's `tiny` role.

`provider.json` is baked into both images at
`/var/lib/frigate-genai-sidecar/provider.json`
(`nixos/modules/frigate-genai-config.nix`), with
`ollama_base_url = http://office.ts.2143.me:11434/v1`. Inference goes straight to
the host — LiteLLM is not in the path. The `frigate-genai` LiteLLM key is a
tripwire (allow-list + $1/day budget): any traffic on it is a bug and alerts.

Prompt templates live beside it in `prompts.json` (per-camera note, per-label
hints). A prompt change is a rebuild + CI tag bump. A model change is a `tag`
and `footprintMib` edit in `nixos/lib/local-model.nix` (the workflow triggers on
that file), followed by `ollama pull <tag>` on the host and a host rebuild so
omp's `tiny` role follows.

## Seat gate

Batch inference only runs while the workstation is idle. The office host runs a
60 s user timer (`frigate-genai-seated.nix`) sampling Hyprland IPC and writing
`/var/lib/node_exporter/textfile/frigate_genai_gate.prom`:

| Metric | Meaning |
|---|---|
| `frigate_genai_gate_open` | 1 when the seat has been idle 180 s |
| `frigate_genai_free_vram_mb` | free VRAM on the GPU |
| `frigate_genai_loaded_models` | models resident in Ollama |
| `frigate_genai_gate_idle_seconds` | current idle streak |

The dispatcher reads them from Mimir and fails **closed**: missing series,
stale file (> 300 s), free VRAM below the floor, or more than one resident model
all mean "no work". The floor is `footprintMib - gateSlackMib` from
`nixos/lib/local-model.nix` — 10003 MiB for the current 12b (10303 measured at
32K context, 300 slack) — so a resident model no longer closes the gate on
itself, and a future model carries its own floor.
Manual override: `~/.local/state/frigate-genai/seated` containing `1` or `0`,
honoured for 30 minutes.

## Pause

`PUT`-style flags in S3, checked by the dispatcher and the MQTT listener:

```bash
# pause everything (crash-safe: the flag is the signal)
aws --endpoint-url "$S3_ENDPOINT" s3 cp /dev/null s3://frigate-genai/_state/paused/genai
# resume
aws --endpoint-url "$S3_ENDPOINT" s3 rm s3://frigate-genai/_state/paused/genai
```

`_state/paused/ollama` used to pin the pipeline to the small model so an
interactive session kept it resident. With one model configured the flag selects
the same tag either way, so it is a no-op kept for the dashboard toggle.

Pausing stops admission, not intake: new scenes are still classified and stored
as `PendingSceneWorkflow` executions in Temporal, and unpausing describes them
oldest-first within priority 0–3 (package/cat/wildlife, person, dog, everything
else). A per-label flag `_state/paused/genai-<label>` holds any queued scene
that carries that label instead of dropping it. A queued scene that is still
not admitted 7 days after its own start is labelled `Skipped: expired while
paused`, so nothing disappears silently.

The dashboard toggles the same flags, and its mutating endpoints accept two
doors, decided server-side by `_authorized()`:

- **An oauth2-proxy session.** `cameras.ts.2143.me` is the page, and it is not a
  public one: the route carries `lan-only`, so only the LAN and the tailnet ever
  reach `oauth2-proxy-cameras` (OIDC via pocket-id at `au.2143.me`). The browser
  is therefore already signed in, and the sidecar forwards its cookie to the
  proxy's `/oauth2/auth` and reads back `X-Auth-Request-Email`; a header alone is
  never trusted, because any pod in the namespace could type one.
  `GENAI_ADMIN_USERS` (comma-separated) restricts the session door to named
  accounts; it is unset here, so any household pocket-id account gets in.
  pocket-id must know `https://cameras.ts.2143.me/oauth2/callback`, or the login
  answers `redirect_uri is not registered`.
- **`Authorization: Bearer <GENAI_ADMIN_TOKEN>`** for scripts, on the same
  hostname. `oauth2-proxy-cameras` skips authentication for `^/api/`, so
  `analyze_jobs.py`, the curls in the argo readme and anything else with the
  token reach the app directly, and the app — not the proxy — gates them. The
  token lives in the `frigate-genai-worker-creds` secret (OpenBao path
  `john2143-com/default/frigate-genai-worker-creds`; `envFrom` exposes it to
  every pod).

`cameras.john2143.com` is a bookmark: a pure `RequestRedirect` 302 to the `.ts`
name that serves nothing, on the public listener.

Without either configured they answer 503 and the S3 flags above remain the only
switch — by design, so an unconfigured deployment cannot be mutated at all. The
page reads `GET /api/whoami` on load and shows the signed-in address, or a
`Sign in` link that starts the proxy flow.

## State in SeaweedFS (`frigate-genai` bucket)

| Path | Purpose | TTL |
|---|---|---|
| `events/<id>/frames/`, `snapshot.jpg`, `crop.jpg` | working artifacts, deleted when the workflow ends | 14d rule |
| `_state/results/<scene_id>.json` | durable per-scene result: model, tokens, confidence, description | permanent |
| `_state/done.json` | ids already handled; pruned to 8 days | permanent |
| `_state/watermark.json` | `start_time` cursor for the next intake read (held at any event still in progress, max 24 h) | permanent |
| `_state/last_scenes.json` | last queued scene per camera, for `still_there` across drains | permanent |
| `_state/spend/<date>.json` | scenes, skips, retries, GPU seconds, `cloud_calls` | permanent |
| `_state/paused/*` | pause flags | permanent |
| `_state/stats.json` | dashboard counters | permanent |

## Deployment pipeline

```
git push (dotfiles master)
  → CI build-frigate-genai.yml: nix build → attic → ghcr (v<run>, latest)
    → update-argo: rewrite image tags + smoke-test every mode, commit to argo main
  → ArgoCD syncs frigate-genai within 3 min (Recreate strategy)
```

Smoke-tested modes: `triggers dispatcher mqtt-listener dashboard`. Adding a mode
without adding it there ships untested.

Rollback: `git revert` the argo tag bump within the 1 h sunset `deleteDelay`;
after that the previous build id is gone and the revert must also revert the
`dotfiles` commit and let CI rebuild.

## Health checks

```bash
kubectl -n default get workerdeployments.temporal.io
kubectl -n default logs deploy/frigate-genai-dispatcher --tail=50   # drain start/lines
kubectl -n default logs deploy/frigate-genai-ollama --tail=50       # describe lines
curl -s localhost:8080/api/stats                                    # dashboard pod
curl -s 'http://mimir:8080/prometheus/api/v1/query?query=frigate_genai_gate_open'
```

A healthy drain logs `collect_scenes: N events since T`, `drain: N events, M skipped,
K enqueued`, then either `drain: global pause active`, `drain: gate closed (<reason>)`
or `drain finished: {...}` with a rising `admitted`, plus
`Describe <scene>: model=… conf=…` from the ollama worker. The newest
`_state/spend/<date>.json` has `cloud_calls: 0`.

## Verifying a change

```bash
cd nixos/modules && python3 -m unittest discover -s frigate_genai/tests -t . -v
```

Quality set: 81 scenes, preserved at
`/mnt/nas/scratch/frigate-genai-golden-set-2026-11-27/` with a `SHA256SUMS` manifest
(Frigate keeps clips 7 days, so the frames cannot be regenerated later; the scene
list can be rebuilt from the 30-day replay at any time, the frames cannot). Presence bars, judged
on one-sided 90% lower bounds, are met by **person (62/62) only**; dog reaches
50/58 with detector facts (0.79 lower bound, just under the 0.90 bar); cat (1/11)
and package (6/10) do not clear it, and non-bird wildlife has n = 3. The owner's
decision on those classes is still open: describe them anyway, or route them to
label-only. Cost per scene: ~6 s, 1.8–2.2k prompt tokens on 12b.

## Known follow-ups

- Frigate 0.18 map+roles config migration: the legacy mask polygons must be
  converted before `version: "0.18-0"` can be set; every `genai` block stays
  disabled until then.
- Dog-only pet classifier (Luna): 73% of dog crops are ≥ 100×100 px; cat crops
  are not (28%), so cat identity stays `not_determinable`.
