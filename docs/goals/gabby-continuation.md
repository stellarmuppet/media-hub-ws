# Gabby continuation prompt (after M3)

Work in `/home/stella/media-hub-ws`; epic **`sw-ec0`**; repo
`sources/gabby` (clean `main @ 43f9c63`, M0–M3 complete, all 13 CI test
targets passing). Beads **`sw-ec0.1`–`sw-ec0.4` are closed**; **start at
`sw-ec0.5` (M4)** and proceed in order through `sw-ec0.8` (M5–M7). Claim each
bead atomically with
`export BEADS_DIR=/home/stella/media-hub-ws/.beads; programs/br/bin/br update
sw-ec0.5 --claim --actor gabby-impl`, record evidence in comments, close with
reason + commit hash, and commit/push `sources/gabby` `main` per bead. Update
root `docs/setup.md` + beads commits as milestones land.

Read first: `docs/design/gabby.md` (Draft 0.2), `docs/goals/gabby.md`,
`sources/gabby/docs/{store,loom,control-channel,protocol-gateway,build,state-machines}.md`
and current `src/`/`tests/`/`web/`. Already implemented: config/home/JSONL
logging/CLI; SQLite schema v1 + migrations/refusal + sessions/snapshots/fork/
bootstrap/queue/revisions/recovery; `LoomBackend` port + HTTP/SSE adapter,
aliases (`chat`/`quick-asr`/`quality-asr`/`tts`), canonical history renderer
(including `TurnSignal`, line discipline), `SessionCacheManager` with
`RebuildingContext`, v1 streaming control-channel codec + `ControlSignal`s,
`FakeLoom`; public protocol gateway HTTP/WS/SSE `:8090` + Unix socket,
`SessionView`/attach/replay/gap/session lock, public-only debug web UI shell,
`SurfaceBindingMachine` + `CaptureMachine`, WAV capture/upload, durable queue
commands, quick/quality ASR jobs (`JobMachine` timeout/cancel/stale rejection),
immutable revisions/selection/context_dirty.

Rules: base deps only from confirmed list in `docs/build.md` (hyper/hyper-util/
http-body-util/tokio-tungstenite/bytes already wired for M3; avoid
frameworks/middleware; ask before any new crate). No precise model names in
`src/`, `bin/`, `tests/`, `web/` (aliases/config only). Keep control markup
behind the innermost codec; never parse transcripts/free text for control.
Use pure state machines + exhaustive tests for new machines; every failure
state emits structured events/logs. Do not stop/restart `loom-serve-live.service`
or do GPU1/gpu-lock work; media calls use GPU0 aliases over HTTP `:8080`.
`./scripts/ci.sh` must pass and be pushed per bead. Preserve other agents'
work; root repo metadata may be updated/committed for your own changes.

M4 (`sw-ec0.5`) scope: session/turn/context state machine + queue consumption
(activate/dequeue → Preparing → Generating → tool loop → Finalizing →
ExtendingContext → Idle), ephemeral prompt assembly (system/turn_suffix/
TurnSignal/line discipline/history/tools/current utterance), Qwen4 streaming
reasoning/tools/control-channel outcomes, typed tool dispatch
(`utterance.quality_transcribe`, `utterance.revise_transcript`, `session.switch`,
feedback/earcon/turn.finish), feedback cue catalog/live events, TTS interaction
actor owning `tts` synthesis/streaming/playback overlap off the core session
actor, canonical turn commit + snapshot via store, caller-side `<context-ack/>`
extension hack + checkpoint pin/recovery, full debug UI knobs (voice/feedback/
earcon/silence, notifications/playback), fake Loom tests incl. control/tool/
cancel/extension errors, and live Qwen4+TTS smoke on `:8080` (HTTP only, service
untouched). Then `sw-ec0.6` (barge-in/interrupt/cooperative cancel/queued group,
finish-turn-then-switch, fork/bootstrap + multi-persona UI), `sw-ec0.7`
(compaction/token budgeting 256K soft 80%/hard 90%, non-cancellable compaction,
queued utterances wait, archive/snapshot/checkpoint rebuild), `sw-ec0.8`
(packaging `gabbyd.service`, install/config alias example, CLI/log/status
polish, schema upgrade runbook/refusal test, UI polish, full live utturn voice
smoke, README/docs/provenance updates).
