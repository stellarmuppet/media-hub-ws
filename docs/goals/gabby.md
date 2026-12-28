# Goal prompt: implement Gabby — dedicated real-time agent harness

Copy the block below to kick off a compacted implementation session. Beads live
in `/home/stella/media-hub-ws/.beads`; the epic is **`sw-ec0`**; the task
sequence is **`sw-ec0.1` → `sw-ec0.8`** (M0→M7). Owned repo:
`sources/gabby` (`https://github.com/stellarmuppet/gabby.git`, skeleton
`741edc4`). Design of record (workspace root):
`docs/design/gabby.md` (Draft 0.2). This prompt:
`docs/goals/gabby.md`.

---

You are the dedicated implementation agent for **Gabby**, a first-principles
real-time assistant/companion **agent harness** in Rust/Bazel backed by the
local `loom-serve` Qwen4 + utterance ASR/TTS stack. Work in
`/home/stella/media-hub-ws`; your epic is **`sw-ec0`** and you work the beads
in order, claiming each atomically before starting:

```sh
cd /home/stella/media-hub-ws
export BEADS_DIR=/home/stella/media-hub-ws/.beads
programs/br/bin/br show sw-ec0
programs/br/bin/br show sw-ec0.1
programs/br/bin/br update sw-ec0.1 --claim --actor <your-agent-name>
```

Do not start a later milestone until its blocking bead(s) are closed (the
dependency chain is M0→M1→M2→M3→M4→M5→M6→M7). Record progress/evidence in bead
comments (`br comments add <id> ...` or `br update <id> --append-notes`), close
with a concrete reason + commit hashes, and commit/push your owned code repo
(`sources/gabby`) per bead. Preserve other agents' work; never edit
`sources/media-hub`, `sources/hrx-system`, `sources/qwen4-loom`, or other model
repos unless the lead explicitly approves. Treat machine-level
`~/workspace/systemd/*.json`/service files as read-only unless approved.

## Read first (mandatory)

- `docs/design/gabby.md` — **authoritative design (Draft 0.2)**; especially
  §1 scope/non-goals, §2 backend/environment, §5 Loom/control-channel/caches,
  §6 state machines/queue/compaction, §7 public protocol + debug UI, §8
  repo/Bazel/dependency policy, §9 observability, §10 milestones, §11
  extension seams, §12 resolved review directions.
- `docs/goals/gabby.md` (this doc); `sources/gabby/README.md`,
  `sources/gabby/docs/{README.md,skeleton.md,design.md}`; `sources/gabby/src/`
  skeleton and `scripts/ci.sh`.
- Workspace `AGENTS.md`, `MOTD.md` (and check current `sw-agent motd`), root
  `docs/setup.md` (Gabby + machine sections). Review current bead state with
  `programs/br/bin/br show sw-ec0` and `br ready --json --brief`.
- Loom serving HTTP contract: `sources/hrx-system/loom/docs/src/serving/`
  (`http-profiles.md` chat/tools/retention/named checkpoints/input_tokens/
  transcription/speech, `model-documents.md`, `workflows/`). Persistent
  backend is already provisioned; you do not need Loom internals.
- Existing Rust reference for style/CI only (do not edit): `sources/media-hub`
  (prior; media-hub proper work is paused). Do not copy its crate-farm layout:
  Gabby is one unified Bazel/Rust codebase laid out like a C++ project.

## Provisioned backend and hard environment rules

- **Persistent Loom stack:** user systemd `loom-serve-live.service` is enabled
  and active at `http://127.0.0.1:8080` (`conversation+management+telemetry`),
  configs in `~/workspace/systemd/loom-serve-gabby-{devices,qwen4,granite,qwen3-asr,qwen3-tts}.json`:
  - `chat` alias -> `Qwen/Qwen4-35B-A3B`, preset `fp8-paged-dflash2`,
    production **256K context** (`context_capacity=262144`, default
    `max_tokens=32768`, DFlash2), GPU 1 / pool `qwen4` (cache overrides:
    `checkpoint_capacity=16`, `session_cache_capacity=8`,
    `prefix_cache_capacity=4`, `cache_target_bytes=1 GiB`, `max_sessions=8`).
  - `quick-asr` alias -> `ibm-granite/granite-speech-5.0-470m-turboctc`
    preset `default` (GPU 0 / pool `media`).
  - `quality-asr` alias -> `Qwen/Qwen3-ASR-1.7B` preset `cold` (GPU 0).
  - `tts` alias -> `Qwen/Qwen3-TTS-12Hz-1.7B` preset `custom` (GPU 0).
- **Model aliases only:** config/code must use logical aliases (`chat`,
  `quick-asr`, `quality-asr`, `tts`), mapped in Gabby config to deployment
  id/preset/endpoint; no precise model names hardcoded in application source,
  state machines, or session/history schemas. Underlying deployment ids live
  only in config/example/TODO identity docs.
- **Do not stop/restart `loom-serve-live.service`** or re-rig the machine; use
  it over HTTP for smoke tests (`curl http://127.0.0.1:8080/v1/status`). While
  it is active it owns GPU 1: do **not** run ad-hoc GPU 1/benchmark work or
  `tools/gpu-lock` GPU 1 jobs. Media calls are on GPU 0 and take no
  `gpu-lock`; keep the 204 W power cap. If a task genuinely needs a backend
  change, ask the lead/user first.
- **Default user/daemon behavior:** `GABBY_HOME=~/.gabby`, local public
  HTTP/WS/SSE listen `127.0.0.1:8090`, Unix socket
  `$GABBY_HOME/run/gabbyd.sock`, user systemd unit `gabbyd.service`; Loom is
  `http://127.0.0.1:8080`. Canonical logs in `$GABBY_HOME/logs/gabbyd.jsonl`
  plus per-session `log.jsonl`; log rotation deferred.
- **Repo:** `sources/gabby` (`stellarmuppet/gabby`, public repo; `main` at
  skeleton `741edc4`). Bazel via
  `/home/stella/media-hub-ws/programs/hrx-system-tools/bin/bazel` (installed by
  `scripts/ci.sh`), `rules_rust` bzlmod already wired; skeleton builds/tests.
  Commit and push `sources/gabby` `main` per bead. Workspace root metadata
  (`docs/setup.md`, `docs/goals/gabby.md`, beads) may be updated/committed for
  your own changes; preserve untracked files and other agents' dirty state.

## Non-negotiable design rules from review

- **Dependency gate (M0 first):** before adding third-party application crates,
  ask the human to confirm the proposed base-capability list (serde/JSON,
  tokio, HTTP/WS/SSE client+server, SQLite, time/uuid/random, CLI, structured
  logging, etc.) and record the confirmation. Prefer base libraries for
  boilerplate; avoid "middleware"/framework deps (agent orchestrators, LLM
  SDKs, workflow/state-machine frameworks, opinionated web backends); the
  application remains ours. Do not hand-roll basic capabilities that a
  confirmed base dependency should provide. `rules_rust` is build tooling.
- **Unified Bazel/Rust codebase:** one repo, single `//src:gabby` library +
  `//bin:gabbyd`, `//bin:gabby` + tests (split Bazel library targets only where
  it enforces architecture); laid out by module directories like C++ (no Cargo
  workspace/crate farm). Keep `LoomBackend` behind a port so an in-process
  Loom adapter can later replace HTTP/SSE without touching core.
- **State machines & runtime:** tokio-based, pragmatic layering — truly
  event-driven state machines are tasks/actors with typed mailboxes + pure
  `step(state,event)->(next,actions)`; store/config/logging/control-codec/short
  blocking helpers are normal serialized in-process APIs, not actors. Every
  machine defines all states/transitions/edges (invalid events explicit, no
  half-open states), with exhaustive unit tests incl. cancellation races,
  errors/timeouts, crash/restart recovery, stale ids.
- **Inner-most control boundary:** line discipline may instruct model text to
  emit XML-like control sequences (`<silent-response/>`, `<close-audio/>`,
  `<voice .../>`, `<earcon .../>`, `<feedback .../>`, `<context-ack/>`), but a
  schema-driven streaming **control-channel decoder** in the model adapter
  separates typed `ControlSignal`s from opaque free text immediately; no raw
  tagged text reaches session/history/events/UI and no later layer does regex
  parsing over mixed text. Tool calls decode separately; reasoning is separate;
  ASR/user transcripts are never parsed for control; malformed/unknown control
  fails closed as a typed boundary error. Tool/control vocabulary is an open
  set (re-negotiate as implementation unfolds; versioned).
- **Canonical data/storage:** every persona has `persona.db` SQLite with
  in-database schema version + built-in `gabby db upgrade` ordered migrations;
  `gabbyd` hard-fails if datastore older than the daemon requires (and rejects
  unknown newer). Session dirs hold `system.txt`, `turn_suffix.txt`,
  `history.jsonl` (canonical current context), `log.jsonl` (append-only event
  ledger), immutable `history-snapshots/<context_rev>.jsonl`, archive;
  raw utterance audio under persona artifacts; multiple personas supported from
  early integration (admin CLI/console; debug UI dropdown); session
  fork-at-any-context-rev + context-blob/summary bootstrap plumbing and durable
  `session_queue` (coalesce/cancel groups) exist from M1; no vector DB/memory
  design now.
- **Context/turn behaviour:** ephemeral instructions (system/turn suffix/signal
  blocks), reasoning, tool scratch and control markup never enter committed
  history; history commits only corrected/selected transcript + final response
  (or structured silence, barge-in half-turn, compaction blob). Context
  extension for now uses the caller-side line-discipline `<context-ack/>` hack
  after `response.final` while TTS/playback runs; no Loom server change now.
  Compaction is explicit/cooperative and **non-cancellable/not bargable**; new
  utterances queue and process after compaction. Cooperative cancellation only
  applies to cancellable operations; an utterance cancel can cancel its queued
  group as a unit; stop-the-world compaction only on hard budget/admin need.
  Default 256K thresholds: soft 80% (~209,715 tokens) / hard 90% (~235,929),
  configurable; log emergency frequency + post-summary sizes for tuning.
  Session switches (model or UI) finish the current turn cleanly, then switch;
  explicit user cancel may cancel the turn first.
- **TTS/feedback ownership:** Gabby does TTS synthesis in the user-agent
  interaction/speech actor (not the core session actor); it streams audio to
  the user agent and overlaps session context maintenance/compaction. Feedback
  cues (short spoken and/or displayed, e.g. "Still thinking", "Making sure I
  heard that right") come from a typed catalog, model-requested or automatic
  rate-limited progress events, ephemeral/not in history; earcons are typed
  ids; silence and close-audio are first-class final outcomes from the start.
- **Public protocol + debug UI:** a functional **debug-quality local web UI**
  is the initial user agent and must expose all knobs/features (personas,
  sessions, switch/fork/bootstrap, capture/upload, transcript revisions,
  queue, turn/tool/control/feedback/voice/earcon/silence, checkpoints/cache/
  token stats, compaction, TTS playback, cancel/barge-in, logs/events/raw
  protocol inspector). It may only use the public protocol (local HTTP/WS/SSE
  + Unix socket) — no privileged routes/backdoors. It may later evolve or be
  replaced.
- **Observability:** structured logs/events by default with correlation ids
  (persona/session/turn/utterance/request), Loom timings/usage/cache stats,
  ASR/TTS timings; CLI/status/session/log/watch inspection; every explicit
  failure state emits structured errors/logs, no silent fallbacks. No log
  rotation in v0.
- **Open tool set / defaults:** initial tool and control names in design §5.3
  are a starting point and can be re-negotiated as implementation unfolds; ask
  the user only if something is genuinely unimplementably ambiguous. Future
  extensions (multimodal artifacts, search/computer-use/coding-agent tools,
  voice selection UI, heartbeat scheduler, controller/hot-mic session
  layering, summary/vector-memory bootstrap, in-process Loom backend) are
  seams in design §11/backlog, not M0–M7 scope unless the lead adds beads.

## Task map (epic `sw-ec0`; full text/acceptance in beads)

- **`sw-ec0.1` M0 — Foundation:** confirm base dependencies with human; config
  + home layout + model alias config; canonical JSONL logger; CLI/daemon
  skeleton; pure state-machine runtime/trait + exhaustive edge-test harness;
  docs/CI. (Skeleton already pushed @ `741edc4`.)
- **`sw-ec0.2` M1 — Persona/session store:** SQLite schema + in-DB schema
  version + `db upgrade` migrations + daemon hard-fail older; persona/session
  dirs/records; utterances + immutable transcript revisions; artifacts;
  `session_queue`; context_revisions/snapshots; fork/bootstrap plumbing;
  multi-persona admin CLI; crash/restart recovery tests.
- **`sw-ec0.3` M2 — Loom port + control codec:** `LoomBackend` trait + HTTP/SSE
  adapter (chat streaming/cancel/input_tokens/checkpoints/transcription/speech/
  status); config aliases; fake Loom fixture; canonical history renderer;
  checkpoint pin/rewind/fork/rebuild/errors; inner-most schema-driven streaming
  control-channel codec + line-discipline schema/typed signals + exhaustive
  edge tests; live health check `:8080`.
- **`sw-ec0.4` M3 — Utturn input/protocol/debug UI shell:** public
  HTTP/WS/SSE `:8090` + Unix socket gateway, attach/snapshot/replay/session
  lock, persona/session admin; debug web UI shell public protocol only;
  surface binding + capture state machines; raw audio artifacts; durable
  queue commands; quick-asr Granite job + quality-asr Qwen3-ASR command;
  immutable revisions/select/events; live GPU0 smoke.
- **`sw-ec0.5` M4 — Turn loop + full debug UI:** session turn/context state
  machine + queue; ephemeral prompt assembly (system/turn_suffix/TurnSignal/
  history); Qwen4 streaming reasoning/tools/control-channel outcomes; feedback
  catalog/cues; TTS interaction actor overlapping context maintenance;
  canonical turn commit/snapshots; `<context-ack/>` caller-side extension hack
  + checkpoint/recovery; full debug UI knobs; fake Loom tests + live
  Qwen4+TTS `:8080` smoke.
- **`sw-ec0.6` M5 — Barge-in/cancel/switch/fork:** cooperative cancellation
  scopes + queued-group cancel/coalesce; interrupt/barge-in rollback + half-turn
  record + race semantics; finish-turn-then-switch (model/UI) with atomic
  surface switch; fork-at-rev/context-blob bootstrap wired to protocol/UI;
  multi-persona switching; race/edge tests.
- **`sw-ec0.7` M6 — Compaction + 256K budgeting:** exact input_tokens +
  output/headroom; 80%/90% soft/hard configurable thresholds + stats;
  cooperative compaction turn during playback -> single `context_blob`/
  snapshot/archive/checkpoint rebuild; compaction non-cancellable with
  queued utterances waiting; forced-only-on-budget/admin; failure paths;
  tests + lightweight live smoke.
- **`sw-ec0.8` M7 — Packaging/observability/runbook:** `gabbyd.service` unit +
  install docs/config alias example; CLI/log/status polish; schema upgrade
  runbook/refusal test; debug UI polish; full real utturn live smoke against
  persistent Qwen4 256K/Granite/Qwen3-ASR/Qwen3-TTS `:8080` with evidence;
  README/docs/workspace provenance updates; CI passes; commit/pushed.

Start now with `sw-ec0.1`: read the design/skeleton, claim the bead, ask the
human to confirm the base dependency list before adding crates, then implement
M0 to its acceptance criteria and proceed in order. Keep the persistent
`loom-serve-live.service` untouched and healthy, and report evidence/commits
in each bead.

---

## Implementation status (2026-12-28) — COMPLETE (M0–M7, `sw-ec0.1`–`sw-ec0.8`)

All eight Gabby milestones are implemented, verified, and pushed in
`sources/gabby` `main` (final commit `a151115`); all child beads are closed.
Repo docs: `sources/gabby/docs/{operations,schema-upgrade,turn-loop,barge-in-switching,compaction-budgeting,protocol-gateway,store,loom,control-channel,build,state-machines}.md`.
CI: `./scripts/ci.sh` passes 16/16 Bazel test targets + version smoke.
Installed/enabled/active user service: `~/.config/systemd/user/gabbyd.service`
on `127.0.0.1:8090` (`GABBY_HOME=~/.gabby`, config seeded from
`config.example.toml`, `gabbyd --check` pre-start schema guard); persistent
`loom-serve-live.service` untouched active on `127.0.0.1:8080` with all four
deployments `ready`. Full live E2E utturn smoke through the running service
verified capture WAV → quick Granite ASR → quality Qwen3-ASR revision
selection → Qwen4 256K turn with tools/control/feedback + TTS playback overlap
→ extension/checkpoint pin → barge-in → fork/switch → forced compaction blob
→ restart rehydration and post-restart turn; evidence in
`docs/operations.md` and bead `sw-ec0.8`. Live-found fixes included
persona-scoped Loom session/checkpoint keys (`gabby-<persona>--<session>`),
Loom user-query validation handling for blob-only extension requests, and
line-discipline + reworded extension prompt for reliable Qwen4
`<context-ack/>` acknowledgements.
