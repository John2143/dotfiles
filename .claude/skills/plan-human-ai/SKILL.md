---
description: Split the plan into three phases — human steps that can happen before, AI blocks plus unavoidable human touchpoints during, and human steps after — with minimal human context switches
argument-hint: "[--plan <path>]"
allowed-tools: Read, Write, Edit
---

Split the plan (`--plan <path>`, default `local://<slug>-plan.md`, the one this session writes) into three phases under `## Execution Blocks`, replacing its steps and touching nothing else.

**AI** runs end to end with no human input: access present now, non-interactive, failure detectable and either recoverable by the agent or escalatable. **HUMAN** is everything else: a secret you lack, physical access, a UI without an API, a decision, spend, an outage window, an irreversible change needing approval.

Phases — place each HUMAN block in the earliest phase it can validly be done; omit an empty phase:
- `### Before the plan` — human steps that can be done before any AI work starts (approvals, secrets, purchases, UI setup, backups, pre-opened windows). Hoist here every human step that does not depend on plan output.
- `### During the plan` — the ordered AI blocks, plus only the HUMAN blocks that cannot move: a consent tied to a live window, a step whose input is produced by an AI block, physical access at a fixed point. Every block here is a human context switch, so keep the count to the minimum.
- `### After the plan` — human steps that only make sense once the plan is complete (final verification, cleanup, revoking temporary access, closing windows, notifying people).

Minimize touchpoints: aim for one human sitting per phase. Fold every human step that can be done in the same sitting into that phase's single block as numbered substeps — never H1/H2/H3 for steps the human can do back-to-back. Create a separate H block only when the step must happen at a different point in the sequence (typically a During block tied to a specific AI block). Reorder independent AI blocks so they run together between human touchpoints instead of alternating A/H/A/H.

HUMAN block — `#### H1 — <title>`, **Why** (what it unblocks), **You do** (exact command or UI path; numbered substeps when batched), **Expect** (verbatim output), **Confirm** (go/no-go check), **Blocks**. Questions: **Question** + **Answer needed**. Consents: **Consent requested** + **Window** + **Approve by**.

AI block — `#### A1 — <title>`, **Runs** (commands, end to end), **Done when**, **Rollback** (exact undo, or `read-only`), **If it fails** (stop, leave it rolled back, append a HUMAN block under During with the failing step, error, and what changed; then stop), **Retry** (flaky operations only).

Never invent a command — write the question that gets it. An AI block never asks anything mid-run. Report counts per phase (before H, during H/A, after H), then stop.
