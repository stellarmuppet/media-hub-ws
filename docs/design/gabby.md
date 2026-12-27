# Gabby — dedicated real-time agent harness (design draft)

Status: **Draft 0.1 (2026-12-27) — for review and iteration. Not tasked yet.**

Gabby (provisional name; short for Gabrielle) is a dedicated, event-driven
agent harness for real-time assistant/companion interaction with a local LLM
and local utterance-level speech models. It is not a coding agent harness with
a voice front end, and it is not a collection of request/response callbacks
bolted onto media-hub.

The existing `media-hub` is a valuable prior (audio plane, web surface, model
packaging, streaming-audio prototypes) and may later become an orchestrator or
surface for Gabby. During this phase media-hub proper work is **paused**; Gabby
is a standalone backend with its own state machine, data model, storage, event
stream, and model/cache discipline.

## 1. Scope and non-goals for the first release

### In scope (first working vertical slice)

- One Gabby daemon (`gabbyd`) with supervised, event-driven sub-daemons.
- One or more **personas** and long-running **sessions** backed by durable
  files plus a persona SQLite database.
- The `utturn` modality: user-agent capture affordance ("listen"/stop or
  simple endpointing) produces a complete utterance; Gabby stores the raw
  audio, runs **Granite fast ASR** immediately, records a quick transcript,
  and exposes a durable utterance/transcript-revision model with on-demand
  **Qwen3-ASR quality** transcription and agent contextual corrections.
- A turn loop against local **Qwen4** through `loom-serve`: ephemeral turn
  signalling, reasoning, typed tool calls, final response (speech, silence,
  earcons, voice directive), and context rewinding/replacement.
- Cache-aware context management using `loom-serve` session/checkpoint/prefix
  facilities; context extension and scheduled compaction off the response
  critical path where possible.
- Barge-in/interruption with rollback to last-good context and a preserved
  barge-in half-turn.
- Persistent user-agent reachability: multiple user agents locked to specific
  sessions, a live session data-model event stream, reconnect/replay.
- Observability by default: typed events, durable logs in Gabby's home,
  human/agent inspection commands, correlation IDs, Loom timings/usage.
- A fresh `stellarmuppet/gabby` repository, written in Rust, built as a single
  unified Bazel codebase laid out like a C++ project (not a Cargo workspace /
  crate farm), with the Loom backend behind a port so an in-process Loom
  backend can be added later without touching state machines.

### Explicit non-goals (this phase)

- No direct integration with real-time/streaming voice services (no streaming
  ASR, no partial captions, no always-on hot microphone). Gabby uses
  utterance-level ASR and TTS only. The utterance data model is designed to
  accept hotter-mic/streaming recognizers later as producers of higher-level
  recognition evidence, not as a replacement model.
- No WebRTC/Tailscale/phone UI work in the backend; user agents are clients of
  Gabby's local protocol. A minimal CLI or test agent is enough for bring-up.
- No vision/multimodal input by default; no search/computer-use tools; no
  external coding-agent delegation; no heartbeat scheduler. Extension seams
  are defined in §11.
- No log rotation or archival policy for Gabby logs in v0 (keep canonical logs
  simple first; rotation can be added later).
- No generalization to multiple LLM providers; Qwen4 via local Loom is assumed
  tightly coupled for now.

## 2. Provisioned backend and environment (2026-12-27)

The machine has been re-rigged for Gabby so the backend is persisted and
available without ad-hoc POC servers.

- **Service:** user systemd unit `loom-serve-live.service` (source of truth
  `/home/stella/workspace/systemd/loom-serve-live.service`, symlinked into
  `~/.config/systemd/user/`), enabled and active, listening at
  `http://127.0.0.1:8080` with
  `conversation+management+telemetry` grants. Restart on failure.
- **Device/pool layout:** `/home/stella/workspace/systemd/loom-serve-gabby-devices.json`:
  - `gpu1` -> `amdgpu://1` (primary compute card, "Card1"), pool
    `qwen4` (elastic, 44 GiB).
  - `gpu0` -> `amdgpu://0` (display card, "Card0"), pool `media` (elastic,
    16 GiB).
  - `cpu` -> `task` (available but not used for primary serving).
- **Deployments** (`/home/stella/workspace/systemd/loom-serve-gabby-*.json`):
  | Deployment id | Card/pool | Card preset | Role |
  |---|---|---|---|
  | `Qwen/Qwen4-35B-A3B` | `gpu1`/`qwen4` | `fp8-paged-dflash2` | primary LLM; DFlash2 speculative decoding, 8 rows, 8192 context, prefill 384 |
  | `ibm-granite/granite-speech-5.0-470m-turboctc` | `gpu0`/`media` | `default` | fast English/7-language utterance ASR |
  | `Qwen/Qwen3-ASR-1.7B` | `gpu0`/`media` | `cold` | quality/multilingual utterance ASR (full-context finite) |
  | `Qwen/Qwen3-TTS-12Hz-1.7B` | `gpu0`/`media` | `custom` | utterance-level TTS with stock Qwen voices/instructions |
- **Qwen4 cache overrides:** explicit deployment execution fields enable
  `checkpoint_capacity=16` (to be sized for live sessions; see §5.4),
  `session_cache_capacity=8`, `prefix_cache_capacity=4`,
  `cache_target_bytes=1 GiB`, `max_sessions=8`. Bindings and capacities are
  deployment facts and may be tuned before implementation lands.
- **Verified 2026-12-27:** all four deployments reach `registration=ready`
  with correct device/pool placement; Qwen4 `test/smoke_chat.py` passes on
  `:8080`; Granite and Qwen3-ASR return expected transcripts via
  `/v1/audio/transcriptions`; Qwen3-TTS `--quick` smoke passes. (The model
  packages' own multi-check smoke scripts assume a single deployment and
  fail at unscoped `/detokenize`; Gabby always addresses models by id and must
  not rely on single-deployment defaults.)
- **Retired:** the earlier manually started POC `media-hub` (port 8787) and
  POC `loom-serve` (port 18084) were stopped. The old `loom-serve-live`
  Qwen3-Coder-Next deployment is not active; the unit now serves the Gabby
  stack.
- **Operational note:** the persistent service owns GPU 1 for the duration.
  `tools/gpu-lock` remains for ad-hoc development/benchmarks when the service
  is stopped; do not run competing GPU 1 dev jobs while `loom-serve-live` is
  active. Media models stay on GPU 0 without `gpu-lock`.
- **Durability expectation:** Loom sessions, prefix cache, and named
  checkpoints are process-local and disappear on restart. Gabby's canonical
  state is on disk (`history.jsonl`, session log, persona SQLite); Gabby must
  detect lost checkpoints/sessions and rebuild explicitly.

## 3. Core principles

1. **Event-driven and state-machine-first.** Every sub-daemon is a process
   with a mailbox, an explicit `State` enum, explicit `Event`/message types,
   and a pure transition function. A transition always names a next state
   (including explicit failure/recovery states); there are no half-open,
   callback-soup, or "maybe active" states.
2. **Control is typed data; free text is opaque data.** Transcripts,
   instructions from files, model content, tool text arguments, and summaries
   are typed text fields. Control is represented by typed events, enums,
   structured tool calls, and message roles/segments. No transcript-level
   regex ever spans free text and control signals; no sentinel strings or
   inline control tags are parsed out of free text. Loom's segment-aware chat
   template/tokenizer and structured `tool_calls` are the only text-boundary
   machinery.
3. **Canonical state is durable and inspectable.** Files and SQLite in the
   Gabby home are the source of truth; in-memory actors and Loom caches are
   reconstructible derivatives. Every externally visible change is an event
   appended to the session log and live data model.
4. **Context is ephemeral during a turn and rewritten at turn end.** Turn
   instructions, reasoning, tool traffic and interim drafts are ephemeral
   scratch; committed history contains only canonical turns (corrected
   transcript + final response, or a barge-in half-turn, or a compaction blob).
5. **The model server is a port, not the architecture.** Gabby core depends on
   a narrow `LoomBackend` interface (chat streaming/cancel, token count,
   checkpoint/session controls, transcription, speech). The default adapter is
   HTTP/SSE against `loom-serve`; an in-process adapter can be added behind
   the same port and Bazel targets without changing state machines, storage,
   or protocol.
6. **Observability is part of the model.** Every state transition and side
   effect is logged with correlation ids; user agents get the same typed
   state/event model that humans inspect.

## 4. Domain model and on-disk layout

### 4.1 Entities and identifiers

- **Persona**: top-level container. Owns one SQLite database, sessions,
  artifacts (audio/images/docs), tooling state, and persona-level defaults
  (default voice, display metadata, policies). `persona_id` is a stable
  filesystem-safe slug/UUID.
- **Session**: long-running context owned by a persona. Has `session_id`
  (globally unique), `display_name`, files on disk, history/context revision,
  current Loom session key/checkpoint reference, and live state. A session is
  the thing an input surface is bound to.
- **Surface / input binding**: an input source (modality + user agent/device)
  persistently bound to exactly one session at a time. Captures belong to the
  bound session. Binding can be changed explicitly by a user agent command or
  by a model tool call; switching is a transaction.
- **Utterance**: one captured audio clip in a persona, with a stable
  `utterance_id`. Raw audio is stored as a file in the persona; the SQLite
  record links the file, geometry, timing, quick ASR result, selected
  transcript revision, and producing surface/session.
- **TranscriptRevision**: immutable record linked to an utterance. Kinds:
  `quick_asr` (Granite), `quality_asr` (Qwen3-ASR, automatic or agent
  requested), `agent_correction` (LLM contextual reinterpretation, either
  text by reference to a prior revision or inline corrected text). The
  utterance has a `selected_revision` pointer; all revisions and provenance
  remain queryable. Re-selecting a revision is an event and, if the utterance
  is in committed history, marks context for rebuild.
- **Turn**: one attempt by the agent to respond to an utterance (or a
  synthetic/system turn such as compaction). Has `turn_id`, origin/kind
  (`utterance`, `compaction`, future `heartbeat`), phase, ephemeral tool/step
  records, and final outcome (`speak`, `silence`, `interrupted`, `failed`).
- **HistoryRecord**: a line in canonical `history.jsonl`: a committed turn,
  a barge-in half-turn, or a single compaction context blob. Never contains
  ephemeral turn instructions, reasoning, or tool scratch.
- **Artifact**: a persona-scoped immutable (or content-addressed) file
  referenced by id/path from utterances, turns, history records, or tools.
  Utterance audio is the first artifact kind.
- **Event**: a typed, immutable record with `event_id`, `session_id`,
  optional `turn_id`/`utterance_id`, monotonic session `rev`, timestamp, type,
  and typed data. The same events feed the live user-agent stream and the
  session log.

### 4.2 Home directory layout

`GABBY_HOME` is the single canonical home (default `~/.gabby`, configurable;
final default is an open question). Proposed layout:

```
$GABBY_HOME/
  config.toml                    # daemon/model/service paths, defaults
  logs/
    gabbyd.jsonl                 # structured daemon log (all daemons/events)
  run/
    gabbyd.sock                  # local control/user-agent socket
    gabbyd.pid
  personas/
    <persona_id>/
      persona.db                 # SQLite (WAL), see schema below
      artifacts/
        audio/<utterance_id>.wav # or .pcm with geometry in DB
        images/...               # future
        files/...                # future
      sessions/
        <session_id>/
          system.txt             # session system prompt (stable context)
          turn_suffix.txt        # session-level line discipline/turn suffix template
          history.jsonl          # canonical current context records
          log.jsonl              # append-only session event ledger
          history-archive/       # pre-compaction / rewritten history snapshots
            <context_rev>.jsonl
```

Session metadata/dictionary is in `persona.db`; `system.txt` and
`turn_suffix.txt` are the authoritative editable text files for a session
(DB stores paths/hashes/updated times). History/log are JSONL with a
`"v":1` schema version on each record so schema evolution is explicit.

### 4.3 Persona SQLite schema (minimum)

WAL mode, foreign keys on, 0700 directory permissions. Draft tables:

- `personas` (or metadata table): persona id, created/updated, schema version,
  defaults JSON.
- `sessions(session_id PK, display_name, created_at, updated_at,
  status, context_rev, system_path, turn_suffix_path, history_path,
  log_path, last_context_tokens, loom_checkpoint, metadata_json)` — session
  dictionary. `display_name` need not be unique.
- `surfaces(surface_id PK, kind/modality, owner_agent TEXT, bound_session_id
  REFERENCES sessions(session_id), bound_at, metadata_json)` — persistent
  session binding per input surface.
- `utterances(utterance_id PK, session_id REFERENCES sessions, surface_id,
  created_at, finalized_at, duration_ms, sample_rate, channels,
  audio_path, audio_sha256, audio_bytes, quick_asr_revision_id,
  selected_revision_id, status, metadata_json)` — global utterance database
  within the persona.
- `transcript_revisions(revision_id PK, utterance_id REFERENCES utterances,
  kind CHECK(kind IN ('quick_asr','quality_asr','agent_correction')),
  text NOT NULL, source_model, source_ref, created_at, metadata_json)` —
  multiple revisions per utterance; immutable.
- `context_revisions(context_rev PK per session, session_id, kind
  ('turn','barge_in','compaction'), history_sha256, loom_checkpoint,
  token_count, created_at, metadata_json)` — index of history snapshots for
  live data model / recovery.
- `turn_records(turn_id PK, session_id, origin, status, started_at,
  ended_at, utterance_id, final_response_rev?, metadata_json)` — queryable
  projection; detailed ephemeral trace goes to session log.
- `artifacts(artifact_id PK, kind, path, media_type, sha256, bytes,
  created_at, metadata_json)`.
- `tool_state(tool_name, key, value_json, updated_at, PRIMARY KEY(tool_name,
  key))` — extensible persona tooling state (future search/computer use/etc.).
- `schema_migrations(version, applied_at)`.

All mutations that change session state are transactional in SQLite plus
atomic file replacement (`write temp + fsync + rename`) and log append; the
ordering contract is defined in §6.6.

## 5. Loom integration, prompt assembly, and context/cache discipline

### 5.1 `LoomBackend` port (RPC now, in-process later)

Core Gabby depends only on a typed port:

- `chat_stream(request, cancel) -> typed stream events`
  (`ResponseStarted`, `ReasoningDelta`, `ContentDelta`, `ToolCallBatch`,
  `Usage/Timings`, `Finished`, `Error`, `Cancelled`), carrying session and
  checkpoint selectors and exact model id.
- `count_chat_input(request) -> input_tokens` (stateless exact count via
  `/v1/chat/completions/input_tokens`).
- `pin_checkpoint(session_key, name)`, `delete_checkpoint(name)`,
  `suspend_checkpoint(name)` / resume via request; typed errors for
  missing/busy/conflict.
- `transcribe(model, audio_file/bytes, options) -> transcript + timings`.
- `synthesize(model, speech_plan, cancel) -> PCM stream + metrics`.
- `health/status()` for startup checks and diagnostics.

The HTTP/SSE adapter selects deployments explicitly with `X-Loom-Model`/model
fields. The `Qwen4` chat adapter passes `enable_thinking`, `reasoning_effort`,
`preserve_thinking`, tool schemas and sampling controls as supported by the
Qwen4 source policy; it records both `reasoning_content` and `content`
separately (reasoning is never conflated with spoken/answer text).

### 5.2 Structured message assembly (no free-text/control mixing)

Every model request is assembled as structured chat message segments and a
typed tool catalog; we never concatenate instructions and transcripts into
one string.

- `system` message: contents of session `system.txt` (stable persona/session
  context).
- Committed history messages rendered from `history.jsonl` records:
  - `turn` -> `user` message (selected transcript text, plus structured
    attachment references as separate content parts/metadata in future) and
    `assistant` message (final response text if `speak`; for `silence`, the
    typed outcome is retained in history and rendered according to a
    validated policy — open detail below).
  - `barge_in` -> a `user` half-turn message (with a separate developer/
    system context segment if an interruption marker is needed; marker text
    never shares the transcript string).
  - `compaction` -> the single context blob rendered as a separate context
    record/message; exact role/placement is part of the compaction contract.
- Ephemeral turn context (not persisted in history): a `developer`/instruction
  segment built from `turn_suffix.txt` plus a typed `TurnSignal` object
  (state-machine directives such as response style/shortness, follow-up/close
  mic hints, response modality policy, allowed tool names, voice defaults).
  Dynamic values are structured fields; if textual rendering is required it
  is a separate instruction segment that contains no transcript/response free
  text. Transcript text only appears in its own `user` message; model
  response text only in its own `assistant`/tool argument field.
- Current utterance: its selected transcript text as the last `user` message
  (raw audio/artifact references are structured metadata, not text tags).
- Tools: JSON schema catalog in the `tools` field (`turn.finish`,
  `utterance.quality_transcribe`, `utterance.revise_transcript`,
  `session.switch`, `earcon.play`, future tools). Tool arguments are parsed
  by the harness as typed JSON; no regex or control-tag parsing of model
  content. Invalid arguments return a structured `role:"tool"` error result
  so the model can correct itself.
- Loom's Qwen4 template handles role segments, developer->system mapping,
  tool-call formatting/parsing, thinking controls, `preserve_thinking`, and
  anti-injection segment tokenization. Gabby relies on that contract and
  preserves message boundaries in storage and transport.

### 5.3 Turn signalling and initial tool shapes

Tool schemas are versioned; names below are a concrete starting point, not
a frozen vocabulary.

- `turn.finish` (final response/termination signal; required to end a turn):
  ```
  {
    "outcome": "speak" | "silence",
    "text": string|null,              // required for speak, absent/null for silence
    "voice": VoiceDirective|null,     // utterance-level override; stacked over session/persona defaults
    "earcons": [EarconId],            // optional typed ids, not arbitrary paths
    "close_audio": boolean            // optional close audio channel / listening affordance
  }
  ```
  `silence` is a first-class outcome from the start; it carries no spoken
  text but is recorded as a completed turn. `close_audio` is a control flag,
  not text.
- `utterance.quality_transcribe(utterance_id?, language?)` -> runs
  Qwen3-ASR on the stored raw clip, creates an immutable `quality_asr`
  revision, returns revision id/text/timings. Defaults to the current
  turn's utterance.
- `utterance.revise_transcript(utterance_id?, text?, from_revision?)` ->
  creates an `agent_correction` revision (inline local correction or by
  reference to a prior/quality revision) with provenance; returns revision
  id. Revisions never overwrite prior transcripts.
- `earcon.play(earcon_id)` -> structured side effect to user agents (could
  also be expressed in `turn.finish`; choose one canonical path).
- `session.switch(session_id)` -> request input-surface switch (applied at
  the defined boundary; see §6.4).

Voice directive is a typed nested object (voice id/preset, optional
instructions, speed, seed) resolved as **utterance override > session tweak >
Gabby/persona default**. TTS metadata is emitted in the final response event;
the actual synthesis/playback is off the model-turn critical path (see §6.4 and §7).

### 5.4 Loom cache/session/checkpoint usage

- **Session key:** each Gabby session maps to a Loom `X-Loom-Session` key
  derived from `session_id` (e.g. `gabby-<session_id>`), scoped to the
  deployment. Keep stable across turns so exact canonical prefix reuse works.
- **Last-good checkpoint:** before a turn, the canonical committed context is
  represented by a named checkpoint (pinned idle completed session) and known
  `context_rev`. During a turn the model may advance retained state with
  ephemeral instructions/tools/thinking; this state is *not* canonical.
  On interruption/barge-in Gabby rewinds/forks from the last-good checkpoint
  (`X-Loom-Checkpoint`) rather than trusting possibly partially advanced
  state. Checkpoint names follow Loom's 64-char identifier rules and are
  managed per session; old pins are deleted when a new canonical checkpoint is
  pinned (sizing must cover at least one/two pins per live session; deployment
  `checkpoint_capacity` will be tuned accordingly).
- **Prefix cache:** `prefix_cache_capacity` allows exact-token intermediate
  prefix reuse for common prefixes and edited suffixes; Gabby reports
  `usage.prompt_tokens_details.cached_tokens` and `timings.cache_n/prompt_n`
  per request so cache misses are visible.
- **Token budgeting:** call `/v1/chat/completions/input_tokens` with the exact
  candidate request shape (messages, tools, thinking options) to measure
  prompt size without activating weights or taking an execution row. This
  drives compaction thresholds and output-budget checks.
- **Context extension after response (important Loom gap):** after the final
  response is emitted to the user agent (and TTS/playback can begin), Gabby's
  canonical context becomes `last-good + corrected user transcript + final
  assistant response` (ephemeral instructions, thinking, tool traffic
  removed). Ideally Gabby prefills/pins that canonical extension in Loom
  during speech so the next turn starts warm. Current Loom HTTP has no
  prefill-only chat control (chat requires ≥1 output token; input_tokens is
  stateless; `/v1/sequences` is a separate token-level profile). Proposed
  minimal Loom delta (pending approval): a chat prefill/advance control from
  an existing checkpoint/session that applies the same template/tokenization
  and canonical transcript rules without sampling, returning token/cache
  stats and leaving the session ready to pin. Fallback if not added: perform
  the small canonical delta prefill lazily at the next turn (prefix cache
  still reuses the last-good prefix); Gabby's durable context commit still
  happens during speech. This is an explicit design decision to make before
  implementation.
- **Recovery:** Loom checkpoints/sessions are process-local. On any missing
  session/checkpoint (e.g. loom-serve restart), Gabby enters an explicit
  `RebuildingContext` state: rebuild from canonical `history.jsonl` with a
  full canonical request, pin a fresh checkpoint, emit an event; never
  silently continue from a mismatched cache.

### 5.5 ASR and TTS profiles

- **Quick ASR:** Granite deployment `default` via
  `POST /v1/audio/transcriptions` multipart with `model`, complete WAV/FLAC/MP3
  or raw PCM16 file and optional language hint. The raw clip is stored first
  in the persona artifact store; transcription consumes that stored file.
- **Quality ASR:** Qwen3-ASR deployment `cold` via the same endpoint on
  demand (model tool or explicit command). Full-context finite mode fits
  utterance-level requests (16 kHz mono, input up to 30 s per package
  constraint). All revisions record model/preset/timings.
- **TTS:** Qwen3-TTS deployment `custom` via `POST /v1/audio/speech` with
  `response_format:"pcm"` (24 kHz mono PCM16 chunks, `Loom-Request-Metrics`
  trailer) or SSE `stream_format:"sse"`; voice/instructions/speed/seed come
  from the resolved `VoiceDirective`. Final response event carries the speech
  plan; synthesis may be requested by the user agent through Gabby's speech
  endpoint/adapter or direct local Loom URL with the metadata, and playback
  is observed via `playback.started/finished/interrupted` events. Playback is
  not a prerequisite for context commit.

## 6. State machines and daemon behavior

### 6.1 Runtime and actor model (Erlang style in Rust)

- A small supervised actor runtime inside `gabbyd`: each actor has a typed
  mailbox, a current state, and a pure `step(state, event, env) ->
  (next_state, actions)` function. Actions are typed effects (`Persist`,
  `EmitEvent`, `CallLoom`, `StartTimer`, `Send`, `WriteFile`, `CancelJob`,
  `Speak?/Playback` etc.) executed by the actor runner; completion produces
  new events. Side effects are never hidden inside transition logic.
- **Sub-daemons / actors:**
  - `supervisor`: process lifecycle, config, child supervision, restart
    policy, clean shutdown.
  - `persona_store` / `store`: serialized SQLite writer, file transactions,
    event/log append, recovery; maybe one per persona owner.
  - `session` actor (one per active session, activated on demand from
    registry): owns `SessionState` (idle/turn/compaction), canonical context
    revision, checkpoint lease, turn/tool loop, live event publication;
    persists through store.
  - `surface`/`gateway` actors: one per user-agent connection and one per
    persistent input surface; owns subscription cursor, session lock/binding,
    capture upload, command dispatch; reconnect/replay.
  - `utterance`/`media` worker actors (bounded pool): quick/quality ASR jobs,
    TTS jobs, file finalize; explicit job state machines
    (`Queued -> Running -> Succeeded|Failed|Cancelled`).
  - `loom_io` adapter actor(s): outbound HTTP/SSE streams, cancellation
    tokens, health; converts transport errors into typed events.
  - `scheduler`/timer service: timeouts, compaction scheduling, future
    heartbeat turns; no business logic beyond timer events.
- Supervision/restart rules: actors can crash without corrupting durable
  state; on restart the actor rebuilds from SQLite/files/event log; pending
  ephemeral jobs are marked interrupted explicitly (never left half-open).
  Every daemon has exhaustive transition tests; invalid event/state pairs are
  explicit rejects, logged, not panics.

### 6.2 Surface / session binding state machine

States: `Unbound`, `Bound{session_id}`, `Switching{from,to,command_id}`.

- `Bind(session_id)` from `Unbound` -> validate session exists in persona
  dictionary, persist surface binding transactionally, emit
  `surface.bound`, -> `Bound`.
- `SwitchSession(to)` from `Bound`:
  - If an audio capture is open on this surface, transition through explicit
    capture cancel/finalize policy first (see §6.3); no silent drop.
  - `Switching` persists intent/log, asks old session to quiesce according to
    policy (explicit UI switch cancels active turn/generation; model-requested
    switch is applied at turn boundary — see §6.4), then atomically updates
    `surfaces.bound_session_id` and emits `surface.switched`; old session
    remains alive but unbound; -> `Bound{to}`. Failure transitions explicitly
    back to `Bound{from}` (or `Unbound` if session disappeared) with
    `switch_failed`; no half-bound state.
- Input capture events only accepted from the surface bound to that session;
  output/live events are available to agents subscribed to their locked
  session.

### 6.3 Capture, utterance, and ASR jobs

- Capture surface states: `Idle` -> `Capturing{utterance_id, session_id,
  started_at}` (begin creates an in-progress temp file and utterance draft;
  append whole PCM/WAV chunks; client may use tap-to-stop or simple local
  endpointing/timer) -> `Finalizing{utterance_id}` (end/commit; atomic file
  rename to canonical artifact path, checksum/size/geometry, SQLite insert
  with status `captured`, emit `utterance.captured`) -> `Idle`. `Abort` from
  `Capturing`/`Finalizing` -> explicit aborted record/event + cleanup/keep
  policy -> `Idle`; timeout/disconnect produces explicit abort event. No
  capture runs without a bound session.
- ASR job states: `Queued` -> `Running{model, request_id}` -> `Succeeded`
  (revision inserted, utterance updated, event emitted) | `Failed` (explicit
  error event/revision state; utterance remains usable) | `Cancelled`
  (barge-in/session switch/daemon shutdown). Quick Granite job auto-starts on
  capture commit; when `Succeeded`, selected revision defaults to it and the
  session receives `turn.request` (unless session is in a policy-forced
  state).
- Quality/agent revision commands create new immutable revisions; superseding
  selection updates `utterances.selected_revision_id`, emits
  `transcript.revised`, and if the utterance belongs to committed history
  marks context dirty (explicit rebuild/checkpoint invalidation path).
- Correlation: utterance id is assigned at capture begin and used for audio
  filename + all logs/events/revisions.

### 6.4 Session/turn/context state machine

Top-level `SessionState`:

- `Idle{context_rev, checkpoint, pending_barge_in?, maintenance?}`
- `TurnActive{turn_id, phase, ...}` with explicit `TurnPhase`:
  - `Preparing`: select utterance + selected transcript revision; build
    ephemeral turn messages/tools/turn signal; ensure last-good checkpoint;
    count input tokens; if token budget requires emergency compaction, route
    to forced compaction first (see §6.5).
  - `Generating{loom_request_id}`: stream model response; reasoning/content
    deltas handled as typed events; accumulate tool calls/response candidates.
  - `ToolPending{tool_call_batch}`: validate JSON schema, authorize, dispatch
    each typed tool (may spawn async jobs, e.g. quality ASR/TTS/earcon,
    session switch request); invalid calls produce tool error results.
  - `ToolRunning{call_id, job_kind}`: await job; on completion append
    structured tool result message and return to `Generating`; tool step cap
    and per-tool timeout enforced with explicit `TurnFailed`/continue policy.
  - `Finalizing`: model emitted valid `turn.finish` (or terminal outcome);
    validate schema/policy, assemble `FinalResponse` (speak/silence/voice/
    earcons/close_audio), emit `response.final` to user agent **before**
    context maintenance; -> `ExtendingContext`.
  - `ExtendingContext`: rewrite canonical history to `last-good + corrected
    user + final assistant response` (or silence outcome), atomically write
    `history.jsonl`, append `context.committed` event, request Loom canonical
    context extension/prefill and pin new checkpoint (if Loom restart or
    error -> `RebuildingContext` explicit state, never partial). On success
    -> `Idle{new context_rev, new checkpoint}`; playback may still be
    ongoing.
  - Interrupt/barge-in can arrive during `Preparing/Generating/ToolPending/
    ToolRunning/Finalizing/ExtendingContext`: cancel in-flight Loom request
    and tool jobs, emit cancellation, discard ephemeral state, rewind/ensure
    last-good checkpoint exists, and:
    - **Interrupt without new utterance** (stop/cancel): -> `Idle` on
      last-good context (no history response/turn committed; log `turn.interrupted`).
    - **Barge-in with utterance**: after quick transcript is ready, append a
      `barge_in` half-turn record to history (not a response-producing turn),
      reset context to last-good + barge-in record, emit `barge_in.recorded`,
      -> `Idle` awaiting the next normal turn. (Rendering and whether a
      barge-in ever auto-starts a response turn is an open question; initial
      draft follows the stated "not intended to produce a response" rule.)
    - If interruption happens during `ExtendingContext` before commit, the
      extension is cancelled/reverted; if after commit, the committed turn's
      checkpoint is the new last-good and the barge-in is appended after it.
    - All late/stale Loom/job events are rejected by turn/generation id.
  - Failure paths: model error -> explicit `TurnFailed`/`Idle` with error
    event and rollback to last-good; tool timeout -> tool error result or turn
    fail per policy; never half-committed history; if commit write fails,
    keep old history effective and surface error state.
- `Compacting{kind: Cooperative|StopTheWorld, stage}` — see §6.5.
- `RebuildingContext` — explicit state when canonical history/checkpoint must
  be re-established from disk after Loom restart/corruption/missed
  checkpoint; on success -> `Idle`. Invalid events in this state are rejected
  or queued per explicit queue policy.

**Session switch from model:** `session.switch` tool validates target session,
persists a `pending_switch` on the current session, returns tool result, lets
the turn finish normally (response delivered/committed) and then applies the
surface switch at `Idle` boundary; explicit UI switch is handled by surface
machine and cancels active turn first. (Could also allow immediate model
switch if desired; explicit boundary avoids losing the response.)

**Silence and close audio:** `turn.finish{outcome:"silence"}` commits a
canonical turn with no assistant speech text; user-agent receives
`response.final{outcome:"silence", close_audio}` and no speech plan; history
rendering of silence must be defined and tested (a structured outcome is
persisted; rendering must not inject control text into user/assistant free
text).

### 6.5 Compaction

Context management is explicit and scheduled, not accidental.

- **Policy:** configured soft/hard token thresholds relative to Qwen4 context
  (8192) and reserved output/tool budget. Counts use Loom
  `/v1/chat/completions/input_tokens` on the exact canonical history + planned
  ephemeral turn shape. Soft threshold schedules cooperative compaction after
  a turn; hard threshold or unexpected interaction during cooperative
  compaction forces stop-the-world compaction before the next turn.
- **Cooperative compaction (after response, overlapping playback):**
  1. Turn completes final response; `response.final` sent to user agent;
     context extension/commit proceeds.
  2. Session schedules `Compacting{Cooperative}` and sends a special
     compaction turn to the model: a separate structured instruction segment
     says the session is about to be compacted and asks it to save necessary
     context (tools may be used to persist artifacts/tool state); the turn
     must return a single context summary blob via a typed tool/schema
     (`compaction.commit` or validated final field).
  3. Commit transaction: archive old `history.jsonl` to
     `history-archive/<rev>.jsonl`, atomically replace `history.jsonl` with a
     single `context_blob` record containing typed metadata + the summary
     text, update SQLite context revision, rebuild/pin Loom checkpoint (or
     prefill summary context), emit `context.compacted`, -> `Idle`.
  4. If a new utterance arrives while compaction is running: cancel the
     cooperative compaction job, run **stop-the-world compaction**
     synchronously (visible state `Compacting{StopTheWorld}`; no new turn
     starts until it commits or explicitly fails), then process the pending
     utterance. If stop-the-world compaction fails, keep the old valid
     context and surface an explicit error/forced-turn policy decision (no
     half-compacted state).
- **Forced/emergency compaction:** triggered when token count would exceed
  hard budget before a turn, or after interrupted cooperative compaction;
  same compaction turn/blob transaction but blocking; final response/answer
  for the pending utterance is not started until context is bounded.
- Compaction never rewrites `system.txt`/`turn_suffix.txt`, never persists
  ephemeral compaction instructions/thinking/tool scratch, and emits live
  events (`context.compaction.scheduled/started/committed/failed`) to user
  agents.

### 6.6 Persistence consistency

- Each state-changing session transition writes a single durable record/event
  (append session `log.jsonl` + update SQLite transactionally as applicable,
  then atomic file rewrite for `history.jsonl`). Episode ordering uses
  `session_rev`; crash recovery loads the latest validated snapshot and
  replays/reconciles events, converting incomplete operations to explicit
  `interrupted`/`failed` states at startup.
- Events are appended before side effects are announced; side-effect results
  carry idempotency/correlation ids. File writes use temp+fsync+rename;
  SQLite uses WAL checkpoint policy documented in implementation.

## 7. User-agent protocol and live data model

- Transport: local Unix domain socket at `$GABBY_HOME/run/gabbyd.sock` with
  newline-delimited JSON (or framed JSON) for the first version; a WebSocket
  listener for remote/phone agents is a later transport adapter over the same
  typed protocol. All messages are typed envelopes; free text fields are
  never parsed for control.
- **Connection/session lock:** a user agent identifies itself, attaches to a
  session (`hello` + `attach {persona_id?, session_id, since_rev?}`) and is
  persistently locked to that session until an explicit `session.switch`
  succeeds. Multiple agents may attach (read/observe); input surfaces own
  capture/mic interaction per binding rules. Attach returns a `SessionView`
  snapshot (rev, bindings, active utterance/turn/compaction, last events);
  reconnect with `since_rev` replays from `session/log.jsonl` or returns a
  fresh snapshot + gap event.
- **Live updates:** the session actor publishes typed events to all attached
  agents; this is the primary way Gabby updates the user agent (utterance
  captured, transcript revisions, turn phase, tool activity, final response
  with speech metadata, context/compaction changes, barge-in). Streamed
  reasoning/content deltas are opt-in observability events, not canonical
  content and not persisted to history; canonical events are always emitted.
- **Commands (user agent -> Gabby):** capture begin/append/commit/abort,
  interrupt/cancel, barge-in, select transcript revision, explicit
  `session.switch`, playback state (`playback.started/finished/interrupted`),
  subscribe/unsubscribe cursor, admin/inspection commands via CLI. Every
  command has `request_id` and receives an explicit typed ack/result or error.
- **Session view/event schema (draft):** `SessionView {persona_id,
  session_id, display_name, rev, context_rev, active_turn?, active_capture?,
  compaction?, bindings[], recent_utterances[]}`; event envelope `{v:1,
  event_id, session_id, rev, time, type, data}`. Event types include
  `session.created/renamed`, `surface.bound/switched`, `utterance.captured`,
  `transcript.revised`, `turn.started`, `turn.phase`, `tool.started/finished`,
  `response.final`, `turn.completed/interrupted`, `barge_in.recorded`,
  `context.committed/compaction.*`, `playback.*`, `error`. Text fields are
  separate from control enums/ids; schema versioned.

## 8. Repository, Bazel layout, and Rust style

- **Fresh repo:** `stellarmuppet/gabby`, checked out at `sources/gabby` and
  registered in `workspace.toml` when implementation starts. Owned by us;
  normal owned-repo commit/push workflow. Design lives in this workspace doc
  until the repo is created, then docs may move/link.

Proposed unified Bazel layout (one Rust project, laid out like a C++ project,
not a Cargo workspace/crate farm):

```
gabby/
  MODULE.bazel / .bazelrc / BUILD.bazel
  docs/
  src/
    lib.rs / main.rs?          # single library + binaries
    core/                      # ids, typed events, state machines, policies (pure)
    protocol/                  # user-agent wire types/schema, JSONL records
    store/                     # SQLite, files, history/log, artifact store
    loom/                      # LoomBackend port + HTTP/SSE adapter
      inprocess/               # future in-process adapter behind same port/target
    daemons/                   # supervisor, session, surface, gateway, media, scheduler
    config/                    # config, home layout, logging
  bin/
    gabbyd.rs / gabby.rs       # daemon + CLI binaries (Bazel rust_binary)
  tests/                       # state-machine edge tests, protocol/goldens, integration
  scripts/                     # smoke/dev helpers
```

- Use canonical Bazel Rust support (`rules_rust`, bzlmod, pinned crate
  universe / minimal external crates), `BUILD.bazel` per directory like
  C++ targets (`//src/core`, `//src/loom`, `//src/store`, `//src/daemons`,
  `//bin:gabbyd`), not a Cargo workspace with many crates. A small number of
  `rust_library` targets enforce architectural layering: core state machines
  and protocol have no HTTP/file/DB dependencies; `loom` port defines traits;
  `loom_rpc` implements them; `loom/inprocess` can later be swapped in without
  touching core. `bazel test //...` covers all targets; CI script mirrors
  hrx-system formatting/test discipline.
- Initial dependency budget (to be finalized in tasking): `serde`,
  `serde_json`, async runtime (`tokio` or equivalent), HTTP/SSE client,
  `rusqlite` (or SQLite C API via Bazel), time/uuid/random; no agent framework,
  no LLM SDK, no regex dependency for transcript/control parsing. Prefer
  small, auditable crates pinned hermetically.
- Tests: every state machine transition/edge (including invalid events,
  cancellation races, Loom errors/timeouts, disk-full/write failure injection,
  crash/restart recovery, stale generation events) exercised by pure unit
  tests and fake Loom/ASR/TTS integration tests; fixtures for JSONL/SQLite
  schema and protocol golden events; optional live smoke against `:8080`.

## 9. Observability

- **Canonical logs:** `$GABBY_HOME/logs/gabbyd.jsonl` (structured JSONL; one
  event per state transition/action/error, with timestamp, daemon, severity,
  persona/session/turn/utterance ids, event type, structured fields) plus
  per-session `log.jsonl` (live-model event ledger) and systemd journal for
  stdout/stderr. No rotation in v0; logs are durable in Gabby home as
  required.
- **Correlation:** Loom request id (or generated client correlation id),
  model id, session/checkpoint names, token counts/usage, timings
  (`queue_ms`, `prompt_n`, `cache_n`, `prompt_ms`, `predicted_ms`, draft
  stats), ASR/TTS timings and model/preset, state transition from->to, and
  tool invocation args/results (bounded text fields; note privacy implication
  of transcript logs in home). User-agent events carry the same ids.
- **Human/agent access:** `gabby status` (daemon, Loom health, personas,
  sessions, active turns/bindings), `gabby session list/show <id>` (view from
  SQLite/files), `gabby log --session <id> --follow` / `gabby watch`, JSON
  outputs for agents; Loom `/v1/status`, `/logz`, `/metrics` remain available
  for backend diagnosis.
- **Failure observability:** every explicit state (`Failed`, `Cancelled`,
  `RebuildingContext`, compaction failure, Loom/ASR/TTS errors) emits a
  structured error event + log; no silent fallbacks. Secrets/credentials are
  not stored in logs (local models need none; future tool creds handled
  separately).

## 10. Milestones (tasking deferred until design is accepted)

No beads are being created yet; this is the shape to task out after review.
Each milestone should be independently testable and leave the system in
explicit, recoverable states.

- **M0 — Repo/bootstrap:** create `stellarmuppet/gabby` fresh repo, Bazel
  Rust workspace/layout, dependency/toolchain pins, config/home layout, JSONL
  structured logger, CLI skeleton, state-machine runtime/trait + exhaustive
  test harness, CI. Acceptance: `bazel test //...` passes; home/log files
  created with sane permissions; no Loom/GPU needed.
- **M1 — Persona/session store:** SQLite schema/migrations, session
  directory creation, `system.txt`/`turn_suffix.txt`, `history.jsonl`/
  `log.jsonl` records, artifact store (audio), persona/session CLI, atomic
  writes/recovery tests. Acceptance: schema round-trips, crash/restart
  preserves canonical state.
- **M2 — Loom port + Qwen4 session/checkpoint plumbing:** HTTP/SSE adapter
  for chat streaming/cancel/input_tokens/checkpoint pin-delete-suspend and
  status; fake Loom fixture server; Qwen4 model id/preset config; canonical
  history renderer; checkpoint pin/rewind/rebuild tests. Acceptance: fixture
  tests cover cache hits/checkpoint fork/rewind/errors; live `/v1/status`
  health check against persistent stack; no turn loop yet.
- **M3 — Utturn input + utterance/transcript model:** user-agent protocol and
  gateway (Unix socket, session lock/binding, snapshot/replay), surface
  capture state machine, raw audio artifact storage, Granite quick ASR job,
  Qwen3-ASR quality tool/command, transcript revisions/selection, live events
  and session log. Acceptance: scripted user agent captures WAV, gets quick
  Granite transcript live, triggers Qwen3-ASR revision; all state edges tested;
  GPU 0 media calls verified against `:8080`.
- **M4 — Turn loop, signalling, TTS metadata, context commit:** session turn
  state machine, ephemeral prompt assembly (system/turn suffix/TurnSignal/
  history), Qwen4 streaming with reasoning/tool calling, initial tool schemas
  (`turn.finish` speak/silence/voice/earcons/close_audio,
  `utterance.quality_transcribe`, `utterance.revise_transcript`,
  `session.switch`), final response event with speech plan, context extension
  after response (using approved Loom prefill control or lazy fallback),
  checkpoint pin/rewind, tests for all transitions. Acceptance: end-to-end
  text+speech-plan utturn loop against live Qwen4 on `:8080`; history excludes
  ephemeral instructions/thinking/tools; silence/voice/earcon outcome tested.
- **M5 — Barge-in/interrupt and session switching:** generation/tool
  cancellation, last-good rollback, barge-in half-turn preservation, explicit
  and model-requested session switching, stale-event rejection, race tests.
  Acceptance: scripted barge-in during generation/speaking stops work, resets
  context, records half-turn; switching binds surface atomically; recovery
  paths tested.
- **M6 — Compaction and token budgeting:** input-count-based thresholds,
  cooperative compaction turn during playback, stop-the-world compaction,
  history blob replacement/archive, checkpoint rebuild, live events, failure
  paths. Acceptance: long scripted conversation compacts without losing
  instructions; concurrent utterance preempts cooperative compaction with
  stop-the-world behavior; no half-compacted state.
- **M7 — Packaging/observability/runbook:** `gabbyd` user systemd unit,
  config example, CLI/log inspection polish, runbook/provenance, full smoke
  with real Qwen4/ASR/TTS stack, documentation. Acceptance: service restarts
  cleanly and rehydrates sessions; logs canonical; user can run a real voice
  utturn session through a minimal CLI/web agent.
- **Later (separate epics after M7):** multimodal artifacts and media tools
  (9a), search/computer-use/common tools (9b), voice selection UI/audition
  (9c), full earcon/silence UX (9d), external coding-agent delegation (9e),
  heartbeat/schedules (9f), streaming/hot-mic producer into utterance model,
  in-process Loom backend.

## 11. Extension seams (must not require rewriting the core)

- **Multi-modal input (9a):** persona `artifacts/` tree and `ArtifactRef`
  already support images/video/files; utterance/history records have typed
  attachment lists separate from transcript text; model receives references
  and decides to self-delegate or call a media-processing tool; text-based
  session model stays default. Session `system.txt`/tools can grow without
  changing turn state machine.
- **Tools (9b):** typed tool registry with schema/validation/authorization
  integration in `ToolPending`/`ToolRunning`; policy layer can add search,
  computer-use, coding-agent delegation as tool adapters with artifact/event
  observability. Permissions/confirmation rules are a policy module, not
  regex over text.
- **Voice selection (9c):** `VoiceDirective` at gabby/persona, session, and
  utterance-turn level; resolution order and validation live in pure core;
  TTS adapter maps to Qwen3-TTS voices/instructions or future providers.
- **Silence/close audio (9d):** first-class `turn.finish` outcome/flags from
  day one; live event and history rendering tests required.
- **Coding-agent delegation (9e):** just another tool backend; Gabby retains
  its own session context/turn state; sub-agent workspaces/artifacts handled
  as persona artifacts.
- **Heartbeat/schedules (9f):** scheduler actor emits synthetic turn
  requests (`origin: heartbeat`) into session state machine with structured
  signal; tools manage schedule state in `tool_state`; no changes to existing
  turn/context invariants beyond explicit origin handling.
- **Streaming/hot-mic recognition:** future streaming backend feeds
  utterance/transcript-revision records with higher-level evidence; utterance
  model and history contract remain canonical.

## 12. Open questions / decisions for review

1. **Context extension in Loom:** approve adding a narrow loom-serve
   prefill-only chat/checkpoint advance control for free-compute canonical
   context extension during TTS, or use lazy canonical prefill at next turn
   initially?
2. **Barge-in semantics:** confirm that a barge-in utterance is recorded as a
   non-responding half-turn and the next normal turn consumes it, vs.
   immediately auto-starting a response turn for the barge-in utterance; also
   exact representation of stop-only interrupts and barge-in without
   transcript text.
3. **Silence rendering in history:** how should a committed `silence` turn be
   rendered in future prompts (empty assistant message vs structured
   context segment), given Qwen4 template constraints?
4. **First user agent/client surface:** CLI (e.g. `gabby listen/say`) vs a
   minimal local web/phone surface for M3–M4; protocol transport (Unix
   socket JSONL first, WebSocket later) and whether multiple agents may
   attach read-only/input surfaces concurrently.
5. **Compaction policy specifics:** soft/hard token thresholds and output
   reserve for 8192 context; compaction tool schema (single blob returned via
   tool vs final field); behavior on stop-the-world compaction failure.
6. **Exact turn signal and tool vocabulary:** confirm `turn.finish`,
   `utterance.quality_transcribe`, `utterance.revise_transcript`,
   `earcon.play`, `session.switch` shapes/names, and which tools are allowed in
   v0.
7. **Session switch boundary:** model-requested switch applied after current
   turn finishes vs immediate; explicit UI switch cancels in-flight turn by
   default?
8. **Default `GABBY_HOME`** and service name/port for `gabbyd`; whether Gabby
   is a user systemd unit like the Loom service and whether phone/desktop
   surface will talk to Gabby directly later.
9. **Persona count/default persona** for initial bring-up (single default
   persona vs multiple from day one), and session naming/display-name UX.
10. **Qwen4 cache sizing:** tune `checkpoint_capacity`/session/prefix cache
    counts and confirm whether we add the prefill-only Loom control before M4.
11. **TTS ownership:** should Gabby synthesize and serve PCM streams to user
    agents, or should user agents call the local Loom TTS endpoint using the
    speech plan metadata (or both behind Gabby)?
12. **Turn-level maintenance timing:** exact commit ordering of
    `response.final`, history commit, Loom checkpoint pin/prefill, and
    playback events; desired observability of in-progress turns to user
    agents (deltas vs phase/tool events only).

## 13. Requirement traceability (quick map)

| Requirement | Design location |
|---|---|
| 1 Loom/Qwen4 tightly coupled + machine provisioned | §2, §5.1, §5.4 |
| 2 No real-time voice; utturn Granite/Qwen ASR + Qwen TTS | §1, §5.5, §6.3 |
| 3a Input tied to session; explicit/tool switch | §4.1, §6.2, §6.4 |
| 3b Session on-disk schema (jsonl history/log, system/turn suffix) | §4.2 |
| 3c Persona top-level SQLite dictionary/utterances/tool state | §4.1, §4.3 |
| 3d Utterance model, raw audio, quick + corrected revisions | §4.1, §5.3, §6.3 |
| 3e Ephemeral turn instructions/thinking/tools, rewrite, free-compute extension | §3.4, §5.2–§5.4, §6.4 |
| 3f Barge-in/interrupt rollback + prefix half-turn | §6.4, §12 |
| 3g Live session data model/event stream | §7 |
| 3h Cooperative/forced compaction transaction | §6.5 |
| 4 Typed tokenization/no regex/control separation | §3.2, §5.2 |
| 5 Rust unified Bazel layout, future in-process Loom | §8, §5.1 |
| 6 Observability/logs in Gabby home | §4.2, §9 |
| 7 Erlang-style sub-daemons + complete state machines/tests | §6, §8 |
| 8 Fresh stellarmuppet repo, owned | §8 |
| 9a–9f Extensions | §11 |

---

Draft 0.1 ends here. Review notes, corrections, and answers to §12 will be
folded into the next iteration before tasking.
