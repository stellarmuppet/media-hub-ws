# Gabby — dedicated real-time agent harness (design draft)

Status: **Draft 0.2 (2026-12-27) — updated with review clarifications; not tasked yet.**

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
- Multiple **personas** supported from early integration (one default persona
  suffices for bring-up, but multi-persona setup/selection is day-0.5 work) and
  long-running **sessions** backed by durable files plus a persona SQLite
  database. Sessions have fork/bootstrap plumbing for summaries and parallel
  sessions (see §4.1); full memory/vector retrieval is not designed yet.
- A **debug-quality local web UI** from the initial spike: functional, exposes
  all knobs/features (personas/sessions/switch/fork, capture/upload, transcript
  revisions, model/turn/tool/feedback/cache/compaction inspection and control),
  and talks **only through the public user-agent protocol** — no privileged
  backend endpoints. It may evolve into a real user agent later or be replaced.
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
- No WebRTC/Tailscale/phone production UI work in the backend; user agents
  (including the initial local debug web UI and a CLI/test agent) are clients
  of Gabby's public protocol. The debug web UI is a first-class user agent,
  not a hidden admin backdoor.
- No vision/multimodal input by default; no search/computer-use tools; no
  external coding-agent delegation; no heartbeat scheduler. Extension seams
  are defined in §11.
- No log rotation or archival policy for Gabby logs in v0 (keep canonical logs
  simple first; rotation can be added later).
- No generalization to multiple LLM providers; Qwen4 via local Loom is assumed
  tightly coupled for now. (Logical model aliases in Gabby config/code keep
  model names out of the application; see §5.5.)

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
  | `Qwen/Qwen4-35B-A3B` | `gpu1`/`qwen4` | `fp8-paged-dflash2` | primary LLM; DFlash2 speculative decoding, 8 rows, **262144 context (256K)**, prefill 384, default `max_tokens=32768` |
  | `ibm-granite/granite-speech-5.0-470m-turboctc` | `gpu0`/`media` | `default` | fast English/7-language utterance ASR |
  | `Qwen/Qwen3-ASR-1.7B` | `gpu0`/`media` | `cold` | quality/multilingual utterance ASR (full-context finite) |
  | `Qwen/Qwen3-TTS-12Hz-1.7B` | `gpu0`/`media` | `custom` | utterance-level TTS with stock Qwen voices/instructions |
- **Qwen4 model ownership update (`qwen4-loom@bf96191`, 2026-12-27):** the
  preview-card 8K context and small output defaults were bring-up artifacts.
  As model owner we corrected the card to production **256K context
  (`context_capacity=262144`)** on all presets (`paged-chat`,
  `paged-chat-longctx`, `fp8-paged-dflash2`) and raised default output limits
  to `max_tokens=32768` (`262144` on longctx); `/v1/models` now reports
  `context_length=262144`, `limits.max_output_tokens=262144`,
  `default_output_tokens=32768`. The persistent service was restarted and
  Qwen4 `smoke_chat.py` passed; further production tuning (prefill capacity,
  cache budgets) belongs to implementation/tuning.
- **Qwen4 cache overrides:** explicit deployment execution fields enable
  `checkpoint_capacity=16` (to be sized for live sessions; see §5.4),
  `session_cache_capacity=8`, `prefix_cache_capacity=4`,
  `cache_target_bytes=1 GiB`, `max_sessions=8`. Bindings and capacities are
  deployment facts and may be tuned before implementation lands.
- **Model aliases:** the Loom deployment ids in the table are backend routing
  details. Gabby config/code refer to logical aliases (`chat`, `quick-asr`,
  `quality-asr`, `tts`, etc.) mapped to deployment id/preset/endpoint in
  config; model names are never embedded in application code or session data
  schemas (see §5.5).
- **Verified 2026-12-27:** all four deployments reach `registration=ready`
  with correct device/pool placement; Qwen4 `test/smoke_chat.py` passes on
  `:8080` with the 256K context card; Granite and Qwen3-ASR return expected
  transcripts via `/v1/audio/transcriptions`; Qwen3-TTS `--quick` smoke
  passes. (The model packages' own multi-check smoke scripts assume a single
  deployment and fail at unscoped `/detokenize`; Gabby always addresses models
  by configured deployment alias/id and must not rely on single-deployment
  defaults.)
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
2. **Control is typed data decoded at the innermost boundary; free text is
   opaque data.** Transcripts, instructions from files, model content, tool
   text arguments, and summaries are typed text fields. Control is represented
   by typed events, enums, structured tool calls, message roles/segments, and
   optionally **XML-like control sequences written by the model in its
   response text** as instructed by line discipline (e.g.
   `<silent-response/>`). That is allowed, but `gabbyd` must separate the
   control channel **early and in a principled way at the inner-most boundary**
   — a schema-driven streaming control-channel decoder in the model adapter
   immediately after Loom's decoded content stream splits assistant content
   into typed `FreeText` and typed `ControlSignal` values. Control data is
   serialized/extracted together with free-text segments at that boundary and
   never leaks to higher layers as raw tagged text blobs; no later layer does
   regex/string extraction over mixed text. Transcripts (ASR/user text)
   never pass through the control parser. Loom's segment-aware chat
   template/tokenizer and structured `tool_calls` remain the underlying
   text-boundary machinery; the control codec is strict, fail-closed, and
   versioned (see §5.2–§5.3).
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
  transcript revision, and producing surface/session. An utterance can be
  **queued** as a session-owned pending item (see Session queue below); queue
  membership/order/coalesce/cancel groups are part of the data model and live
  session view.
- **Session queue / queued utterances**: pending utterance requests belong to
  the session and are durable records (`session_queue`), not just in-memory
  callbacks. A session processes its queue cooperatively; it may coalesce
  queued entries or cancel a queued group as a unit. Cancelling an active
  utterance can cancel that utterance and its queued group only when the
  active operation supports cancellation; non-cancellable operations such as
  compaction finish first and queued utterances wait (`§6.4–§6.5`).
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
- **Session fork/bootstrap plumbing**: every committed `context_rev` has an
  immutable history snapshot and metadata (archive/snapshot file + SQLite
  row), so any session can be forked from any context revision or seeded from
  a summary/context blob. `sessions` records `kind` (`chat` now; future
  `controller`), `seed_kind` (`empty`, `fork`, `context_blob`, future
  `summary`), `parent_session_id`, `fork_context_rev`, and (for a future
  controller) an owned/delegated chat `session_id`. Session creation has an
  explicit bootstrap procedure; switching binds surfaces to the new session
  (§6.2). Full memory/vector retrieval is out of scope now, but this plumbing
  makes parallel sessions and summary bootstraps possible without a schema
  rewrite later.
- **Artifact**: a persona-scoped immutable (or content-addressed) file
  referenced by id/path from utterances, turns, history records, or tools.
  Utterance audio is the first artifact kind.
- **Event**: a typed, immutable record with `event_id`, `session_id`,
  optional `turn_id`/`utterance_id`, monotonic session `rev`, timestamp, type,
  and typed data. The same events feed the live user-agent stream and the
  session log.

### 4.2 Home directory layout

`GABBY_HOME` is the single canonical home (default `~/.gabby`, configurable
via config/env). Proposed layout:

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
          history-snapshots/
            <context_rev>.jsonl  # immutable snapshot per committed context rev
          history-archive/       # pre-compaction / rewritten history audits
            <context_rev>.jsonl
```

Session metadata/dictionary is in `persona.db`; `system.txt` and
`turn_suffix.txt` are the authoritative editable text files for a session
(DB stores paths/hashes/updated times). History/log are JSONL with a
`"v":1` schema version on each record so schema evolution is explicit.
Every committed `context_rev` also writes its immutable snapshot under
`history-snapshots/<context_rev>.jsonl` for fork/audit; `history.jsonl` is the
current canonical context. The local debug web UI static assets are bundled in
the Gabby repo/installation (not user data); runtime logs/config stay under
`$GABBY_HOME`.

### 4.3 Persona SQLite schema (minimum)

WAL mode, foreign keys on, 0700 directory permissions. **Schema version and
upgrades are explicit in-database state:** a `schema_meta`/`schema_migrations`
record stores the datastore schema version (identity in the DB, tied to the
persona database). Gabby ships an ordered migration set and a built-in
`gabby db upgrade` command (backup + transactional apply + version record).
At startup `gabbyd` reads the in-database version and **hard-fails with a
clear error if the datastore is older than the schema version the daemon
requires** (no silent best-effort or auto-upgrade); an unknown/newer version
also fails explicitly and asks for a matching daemon/upgrade path. Migrations
and pre/post-version refusal are tested on fixtures. Draft tables:

- `schema_meta` / `schema_migrations`: in-database schema version identity,
  applied migration ids/timestamps/checksums.
- `personas` (or metadata table): persona id, created/updated, defaults JSON.
- `sessions(session_id PK, display_name, created_at, updated_at,
  status, kind CHECK(kind IN ('chat','controller')) DEFAULT 'chat',
  seed_kind, parent_session_id REFERENCES sessions, fork_context_rev,
  owned_chat_session_id REFERENCES sessions, context_rev, system_path,
  turn_suffix_path, history_path, log_path, last_context_tokens,
  loom_checkpoint, metadata_json)` — session dictionary. `display_name` need
  not be unique; multiple personas live in separate persona DBs/roots.
- `surfaces(surface_id PK, kind/modality, owner_agent TEXT, bound_session_id
  REFERENCES sessions(session_id), bound_at, metadata_json)` — persistent
  session binding per input surface.
- `utterances(utterance_id PK, session_id REFERENCES sessions, surface_id,
  created_at, finalized_at, duration_ms, sample_rate, channels,
  audio_path, audio_sha256, audio_bytes, quick_asr_revision_id,
  selected_revision_id, status, metadata_json)` — global utterance database
  within the persona.
- `session_queue(entry_id PK, session_id REFERENCES sessions,
  utterance_id REFERENCES utterances, kind, state
  CHECK(state IN ('queued','active','done','cancelled','coalesced')),
  position, coalesce_group, cancel_group, created_at, updated_at,
  metadata_json)` — durable queued-utterance model; the session view exposes
  queue/order/groups and events for enqueue/dequeue/coalesce/cancel.
- `transcript_revisions(revision_id PK, utterance_id REFERENCES utterances,
  kind CHECK(kind IN ('quick_asr','quality_asr','agent_correction')),
  text NOT NULL, source_model, source_ref, created_at, metadata_json)` —
  multiple revisions per utterance; immutable.
- `context_revisions(context_rev PK per session, session_id, kind
  ('turn','barge_in','compaction'), history_sha256, snapshot_path,
  loom_checkpoint, token_count, created_at, parent_context_rev,
  metadata_json)` — index of immutable history snapshots for live data model,
  recovery, and fork-at-any-rev bootstrap. `context_blobs` or snapshot rows
  can also seed a new session from a summary/context blob.
- `turn_records(turn_id PK, session_id, origin, status, started_at,
  ended_at, utterance_id, final_response_rev?, metadata_json)` — queryable
  projection; detailed ephemeral trace goes to session log.
- `artifacts(artifact_id PK, kind, path, media_type, sha256, bytes,
  created_at, metadata_json)`.
- `tool_state(tool_name, key, value_json, updated_at, PRIMARY KEY(tool_name,
  key))` — extensible persona tooling state (future search/computer use/etc.).
- `feedback_catalog`/config (persona-level defaults; may live in config or DB):
  typed short spoken/displayed feedback cues (§5.3).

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

### 5.2 Structured message assembly and the innermost control boundary

Every model request is assembled as structured chat message segments and a
typed tool catalog; we never concatenate instructions and transcripts into
one string. Line discipline may instruct the model on how to express control
signals in its assistant text response (XML-like control sequences such as
`<silent-response/>`); the response path has a **single inner-most boundary
decoder** before any higher layer sees model text:

1. Loom HTTP/SSE adapter yields separated `reasoning_content`, content deltas,
   and structured `tool_calls`.
2. **ControlChannelDecoder** (schema-driven streaming state machine, not a
   regex) consumes assistant content deltas and emits typed `BoundaryOutput`:
   ordered `TextSegment`/`TextDelta` (opaque typed free text) and typed
   `ControlSignal` values (strict control-element grammar/attributes/enums).
   It holds partial tags across arbitrary stream chunk boundaries; it also
   validates/escapes literal markup per line discipline (e.g. `&lt;`/`&gt;`
   in free text). Unknown or malformed control syntax fails closed as a typed
   boundary/protocol error; control bytes are never passed up as text.
3. Tool calls are decoded/validated separately into typed tool invocations;
   reasoning remains a separate typed channel and is never mixed with answer
   text. Both control signals and tool invocations enter the session as typed
   `ModelOutput` channels; no session/history/protocol layer ever receives raw
   tagged model text or parses control structure out of free text.
4. User/ASR transcripts are never fed to the control decoder; they are
   opaque text stored in typed fields/messages and only rendered as separate
   user/context message segments. Control vocabulary/line discipline text is
   authored in session/turn instruction segments and mapped to the same typed
   schema.

- `system` message: contents of session `system.txt` (stable persona/session
  context).
- Committed history messages rendered from `history.jsonl` records:
  - `turn` -> `user` message (selected transcript text, plus structured
    attachment references as separate content parts/metadata in future) and
    `assistant` message (final response text if `speak`; for `silence`, the
    typed outcome is retained in history and rendered according to a
    validated policy (§6.4)).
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
- Tools: JSON schema catalog in the `tools` field
  (`utterance.quality_transcribe`, `utterance.revise_transcript`,
  `session.switch`, `earcon.play`/`feedback.emit`, `turn.finish` or its
  control-channel equivalent; future tools). Tool arguments are typed JSON
  validated by the harness; invalid arguments return a structured
  `role:"tool"` error result so the model can correct itself. Inline
  control-channel elements map onto the same typed `ControlSignal` set as
  relevant structured tools; the vocabulary is an open set (§5.3, §12).
- Loom's Qwen4 template handles role segments, developer->system mapping,
  tool-call formatting/parsing, thinking controls, `preserve_thinking`, and
  anti-injection segment tokenization. Gabby relies on that contract, keeps
  message boundaries intact, and applies its own control-channel boundary
  codec to model content only.

### 5.3 Turn signalling, inline control elements, and initial tools

Control signalling has a versioned, open vocabulary (implementation agents may
re-negotiate the initial set as the turn loop unfolds). Control may be carried
inline in assistant text as XML-like elements decoded at the innermost
boundary (§5.2), and/or via Loom structured `tool_calls` for tools needing
structured JSON arguments. Both decode to typed `ControlSignal` values before
reaching the session; history/logs/events store the types, never the raw tags.
Initial inline control elements (illustrative, closed grammar per version):

- `<silent-response/>` — final response outcome is **silence**; must be the
  sole non-whitespace control (no spoken/display free text). Recorded as a
  completed turn with no speech text.
- `<close-audio/>` — optional flag to close the audio channel / listening
  affordance; may accompany a response or silence. This is a control flag,
  not text.
- `<voice id="..." instructions="..." speed="..." seed="..."/>` —
  utterance-level `VoiceDirective` override (typed attributes, XML-escaped
  text fields validated by schema); stacked over session/persona defaults.
- `<earcon id="..."/>` — typed earcon id (catalog lookup, never an arbitrary
  path).
- `<feedback id="thinking" channels="spoken|displayed|both"/>` — short
  spoken and/or displayed feedback cue from the feedback catalog (§5.3).
- `<context-ack/>` — internal acknowledgement for caller-side turn-free
  context extension (§5.4); consumed at the boundary, never user-visible or
  persisted.
- Complex structured actions remain typed tools, e.g.
  `utterance.quality_transcribe(utterance_id?, language?)` (runs Qwen3-ASR on
  the stored clip, creates immutable `quality_asr` revision, returns
  id/text/timings), `utterance.revise_transcript(utterance_id?, text?,
  from_revision?)` (creates `agent_correction` revision; never overwrites
  prior revisions), `session.switch(session_id)` (finish current turn then
  switch; §6.4), `feedback.emit(...)` / `earcon.play(...)` /
  `turn.finish(...)` as structured equivalents. `turn.finish` or the inline
  final content path produces a final `ResponseOutcome {kind: speak|silence,
  text?, voice?, earcons?, feedback?, close_audio}`; the implementation keeps
  one canonical outcome model and may retire redundant spellings.

**Short spoken/displayed feedbacks (beyond earcons):** a typed `FeedbackCue`
catalog (persona defaults; e.g. `thinking` -> "Still thinking", `checking-heard`
-> "Making sure I heard that right", `working`/`one-moment`) maps cue id to
optional `spoken_text`, `display_text`, `channels` (`spoken`/`displayed`/`both`),
optional voice directive, and optional earcon. Either the model asks for a cue
via control/tool, or the session/interaction state machine emits automatic
progress cues (e.g. during long tool/quality-ASR/model waits) with rate
limiting. Cues are ephemeral live events (not in committed history), delivered
to the user-agent interaction actor which may speak via TTS and/or display;
they never use the transcript/control parser.

Voice directive is a typed nested object resolved as **utterance override >
session tweak > Gabby/persona default**. TTS metadata is emitted in the final
response event; actual synthesis/playback is owned by the user-agent
interaction actor, off the core session actor's critical path (§7).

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
- **Turn-free context extension — caller-side hack for now (no Loom change):**
  after the final response is emitted to the user agent (and TTS/playback can
  begin), Gabby's canonical context becomes `last-good + corrected user
  transcript + final assistant response` (ephemeral instructions, thinking,
  tool traffic removed). For the initial implementation, extend the line
  discipline to instruct the model that a context-extension turn should
  respond with an `<context-ack/>`-style control signal (or equivalent "OK /
  remembers final turn" acknowledgement) and nothing user-visible. Gabby
  issues that extension request from the last-good checkpoint/canonical delta
  during speech, decodes the ack at the innermost boundary as a control-only
  signal (`ContextAck`), discards it from user-visible output/history, and
  treats the ack as confirmation that the canonical turn is resident; it then
  pins/advances the session checkpoint opportunistically. Canonical history
  never contains the extension instruction or ack; if Loom's retained-state
  token identity cannot be validated exactly (e.g. restart/cache miss), fall
  back to `RebuildingContext` from the last-good checkpoint + canonical
  history. A future `loom-serve` pure extension/prefill API can replace the
  hack without changing Gabby's state/data model.
- **Recovery:** Loom checkpoints/sessions are process-local. On any missing
  session/checkpoint (e.g. loom-serve restart), Gabby enters an explicit
  `RebuildingContext` state: rebuild from canonical `history.jsonl` with a
  full canonical request, pin a fresh checkpoint, emit an event; never
  silently continue from a mismatched cache.

### 5.5 Model aliases, ASR, and TTS profiles

**Logical aliases only:** Gabby config defines aliases such as `chat`,
`quick-asr`, `quality-asr`, and `tts`, each mapped to a Loom backend
deployment id/preset/endpoint/attributes (e.g. the current persistent stack
maps `chat` -> Qwen4 `fp8-paged-dflash2`, `quick-asr` -> Granite `default`,
`quality-asr` -> Qwen3-ASR `cold`, `tts` -> Qwen3-TTS `custom`). Application
code, state machines, session/history schemas, and logs refer to aliases/roles
and configured model metadata; precise model names live only in deployment
configuration. Swapping models/presets is config/data, not code changes.

- **Quick ASR (`quick-asr` alias):** Granite deployment via
  `POST /v1/audio/transcriptions` multipart with `model`, complete WAV/FLAC/MP3
  or raw PCM16 file and optional language hint. The raw clip is stored first
  in the persona artifact store; transcription consumes that stored file.
- **Quality ASR (`quality-asr` alias):** Qwen3-ASR deployment via the same
  endpoint on demand (model control/tool or explicit command). Full-context
  finite mode fits utterance-level requests (16 kHz mono, input up to 30 s per
  package constraint). All revisions record resolved model/preset/timings.
- **TTS (`tts` alias):** Qwen3-TTS deployment via `POST /v1/audio/speech` with
  `response_format:"pcm"` (24 kHz mono PCM16 chunks, `Loom-Request-Metrics`
  trailer) or SSE `stream_format:"sse"`; voice/instructions/speed/seed come
  from the resolved `VoiceDirective`/`FeedbackCue`. **Gabby does TTS
  synthesis, not the core session actor:** the user-agent interaction/speech
  actor owns TTS jobs and streams PCM/audio events to the user agent, running
  concurrently with session context extension/compaction. The session actor
  emits `response.final` with the structured speech plan and never blocks on
  synthesis or playback; playback is observed via
  `playback.started/finished/interrupted` events. Playback is not a
  prerequisite for context commit.

## 6. State machines and daemon behavior

### 6.1 Runtime and concurrency model (tokio; event-driven where it matters)

We are deliberately pragmatic, not "Erlang everywhere". Gabby is built on a
tokio-based Rust runtime. **Truly event-driven state-machine components** are
represented as tokio tasks/actors with typed channels/mailboxes and an
explicit pure transition function `step(state, event, env) -> (next_state,
actions)`. Common utilities and assumed-reliable short blocking activities —
config, logging, SQLite/persona store access, file/artifact helpers,
tokenization, config/cache lookups, short CPU or model-preparation helpers —
are normal in-process APIs protected with appropriate serialization (e.g. a
serialized store writer/mutex, blocking pool for SQLite/IO) rather than being
wrapped in actors for their own sake. The delineation follows natural tokio
structure: long-lived concurrent state machines are actors; shared services
are APIs/ports.

- **Event-driven tasks/actors:**
  - `session` task (one per active session, activated on demand): owns
    `SessionState` (idle/queued/turn/compacting/recovering), canonical context
    revision, checkpoint lease, queue processing, turn/tool loop, live event
    publication; persists via the store API. Domain transitions are pure and
    exhaustively unit-tested.
  - `user-agent gateway` / connection + `input surface` tasks: connection
    read/write, subscription cursor/replay, persistent session lock/binding,
    capture upload, command dispatch, TTS/playback interaction (TTS synthesis
    runs here/owned speech worker, overlapping session maintenance).
  - `media` job tasks (bounded workers): quick/quality ASR jobs, file finalize,
    TTS jobs; explicit job state machines
    (`Queued -> Running -> Succeeded|Failed|Cancelled`).
  - `scheduler`/timer task: timeouts, compaction/feedback scheduling, future
    heartbeat turns; emits timer events only.
  - `supervisor` (minimal): startup/shutdown, child lifetime/restart policy,
    config; not a business-logic actor.
- Shared APIs/ports (not actors): persona store (serialized SQLite writer +
  file transactions/log append/recovery), `LoomBackend` adapter (HTTP/SSE
  streams with cancellation tokens; errors converted to typed events),
  config, logging/observability, control-channel decoder library, artifact
  helpers. The control-channel decoder/ports are pure synchronous utilities at
  the boundary and are tested directly.
- Side effects in actor transitions are explicit typed actions/effects
  (`Persist`, `EmitEvent`, `CallLoom`, `StartTimer`, `Send`, `WriteFile`,
  `CancelJob`, `TtsRequest`, ...) executed by the task; transition logic does
  not hide IO/callbacks. Supervision/restart rules: tasks can crash without
  corrupting durable state; on restart state is rebuilt from SQLite/files/event
  log; pending ephemeral jobs become explicit `interrupted`/`failed` states.
  Every state machine has exhaustive transition-edge tests; invalid
  event/state pairs are explicit typed rejects/logged errors, not panics.

### 6.2 Surface / session binding state machine

States: `Unbound`, `Bound{session_id}`, `Switching{from,to,command_id}`.

- `Bind(session_id)` from `Unbound` -> validate session exists in persona
  dictionary, persist surface binding transactionally, emit
  `surface.bound`, -> `Bound`.
- `SwitchSession(to)` from `Bound`:
  - If an audio capture is open on this surface, transition through explicit
    capture cancel/finalize policy first (see §6.3); no silent drop.
  - `Switching` persists intent/log, asks old session to quiesce cooperatively
    (finish the current turn cleanly, then signal switch — see §6.4; explicit
    cancel of the turn may precede switching if the user asks), then
    atomically updates `surfaces.bound_session_id` and emits
    `surface.switched`; old session remains alive but unbound; -> `Bound{to}`.
    Failure transitions explicitly back to `Bound{from}` (or `Unbound` if
    session disappeared) with `switch_failed`; no half-bound state.
- **Multiple personas / admin:** persona creation/list/inspection is an
  administrative console/CLI action (can start simple: `gabby persona ...`);
  the debug web UI presents persona/session selection (dropdown or equivalent)
  and uses only public protocol commands. Multiple personas are supported from
  early integration (day 0.5); one default persona suffices for initial
  bring-up. A future built-in operator persona for voice administration is an
  extension seam, not initial scope.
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
  (barge-in/session switch/daemon shutdown). Quick ASR job auto-starts on
  capture commit; when `Succeeded`, selected revision defaults to it and the
  session receives `turn.request`. If the session cannot start a turn yet
  (busy, `Compacting`, `RebuildingContext`), the request is recorded in the
  durable `session_queue` as `queued` and appears in the live session view;
  it is not dropped or held only in a channel. Queue entries may coalesce or
  cancel as groups (§6.4).
- Quality/agent revision commands create new immutable revisions; superseding
  selection updates `utterances.selected_revision_id`, emits
  `transcript.revised`, and if the utterance belongs to committed history
  marks context dirty (explicit rebuild/checkpoint invalidation path).
- Correlation: utterance id is assigned at capture begin and used for audio
  filename + all logs/events/revisions.

### 6.4 Session/turn/context state machine

Top-level `SessionState` (plus explicit durable `session_queue`):

- `Idle{context_rev, checkpoint, pending_barge_in?, pending_switch?}` — ready
  to dequeue the next queued utterance; events enqueue new work.
- `TurnActive{turn_id, phase, ...}` with explicit `TurnPhase`:
  - `Preparing`: select next queued utterance + selected transcript revision;
    consider coalescing policy for queued entries; build ephemeral turn
    messages/tools/turn signal; ensure last-good checkpoint; count input tokens
    with Loom input_tokens; if token budget requires emergency compaction,
    route to forced compaction first (context stays valid, queue unchanged; see
    §6.5).
  - `Generating{loom_request_id}`: stream model response; reasoning/content
    deltas are decoded at the innermost boundary into typed channels (§5.2);
    accumulate typed control signals/tool calls/response candidates.
  - `ToolPending{tool_call_batch}`: validate JSON schema, authorize, dispatch
    each typed tool (may spawn async jobs, e.g. quality ASR, feedback cue,
    session switch request); invalid calls produce tool error results.
  - `ToolRunning{call_id, job_kind}`: await job; on completion append
    structured tool result message and return to `Generating`; tool step cap
    and per-tool timeout enforced with explicit `TurnFailed`/continue policy.
  - `Finalizing`: boundary decoder produced a valid final outcome/control set
    (speak text / `<silent-response/>` silence, voice, earcons, feedback,
    close_audio); validate schema/policy, assemble `FinalResponse`, emit
    `response.final` to user-agent interaction actor (which owns TTS
    synthesis/playback **before** context maintenance completes); ->
    `ExtendingContext`.
  - `ExtendingContext`: rewrite canonical history to `last-good + corrected
    user + final assistant response` (or structured silence outcome),
    atomically write `history.jsonl` + immutable snapshot
    `history-snapshots/<rev>.jsonl`, append `context.committed` event, perform
    caller-side Loom context extension (line-discipline `<context-ack/>` hack,
    §5.4) and pin/advance checkpoint; if Loom restart/error -> explicit
    `RebuildingContext`, never partial. On success -> `Idle{new rev,
    checkpoint}` (playback/TTS may still be ongoing).
  - **Cooperative cancellation:** only operations that support cancellation
    can be cancelled. Model generation/streaming and cancellable tool jobs
    are cancelled (cancel Loom request/job); queue entries are durable and can
    be cancelled/coalesced as a group; non-cancellable steps (e.g. atomic
    commit/compaction) finish first. Cancellation never leaves a half-committed
    turn/context.
  - Interrupt/barge-in can arrive during `Preparing/Generating/ToolPending/
    ToolRunning/Finalizing/ExtendingContext`: cancel cancellable in-flight
    Loom request/tool jobs, emit cancellation, discard ephemeral state,
    rewind/ensure last-good checkpoint exists, and:
    - **Interrupt without new utterance** (stop/cancel): -> `Idle` on
      last-good context (no response committed; log `turn.interrupted`). The
      cancel scope may include queued utterances in the same cancel group.
    - **Barge-in with utterance**: after quick transcript is ready, append a
      `barge_in` half-turn record to history (not a response-producing turn),
      reset context to last-good + barge-in record, emit `barge_in.recorded`,
      -> `Idle` awaiting the next normal turn (or queued work). The barge-in
      utterance itself is also represented in `session_queue` while its
      quick transcript is pending; cancellation of the utterance/queue group
      applies cooperatively.
    - If interruption happens during `ExtendingContext` before commit, the
      extension is cancelled/reverted; if after commit, the committed turn's
      checkpoint is the new last-good and the barge-in is appended after it.
    - A barge-in/new utterance arriving while `Compacting` does **not** cancel
      compaction: it is queued and processed after compaction completes
      (§6.5). All late/stale Loom/job events are rejected by turn/generation
      id.
  - Failure paths: model error -> explicit `TurnFailed`/`Idle` with error
    event and rollback to last-good; tool timeout -> tool error result or turn
    fail per policy; boundary protocol error -> explicit typed error event
    (fail closed, no raw control leakage); never half-committed history; if
    commit write fails, keep old history effective and surface error state.
- `Compacting{kind: Cooperative|StopTheWorld, stage}` — non-cancellable
  cooperative transaction; new utterances queue without interrupting it
  (§6.5).
- `RebuildingContext` — explicit state when canonical history/checkpoint must
  be re-established from disk after Loom restart/corruption/missed
  checkpoint; queue is held; on success -> `Idle`, dequeue queued work.
  Invalid events in this state are rejected or queued per explicit policy.

**Session queue semantics:** queued utterances are first-class durable data
(`session_queue`) and part of `SessionView`. Commands `queue.coalesce` /
`queue.cancel_group` (and barge-in/interrupt cancel scopes) can act on queued
entries as a unit; the session decides coalescing/cancellation policy
(recorded as events). An active utterance cancellation may also cancel its
queued group when the active operation supports cancellation; compaction does
not, so queued work waits.

**Session switch (model and UI):** `session.switch` (model tool) validates the
target session, persists `pending_switch` on the current session, returns a
tool result, lets the current turn finish cleanly (response delivered and
context committed), then signals/applies the surface switch at the `Idle`
boundary. Explicit UI switch likewise requests cooperative switch: finish
current turn cleanly, then switch; if the user explicitly cancels first, the
cancellable turn is cancelled before switching. (Confirmed direction: finish
current turn, then signal switch.)

**Silence and close audio:** `<silent-response/>` (or structured equivalent)
commits a canonical turn with no assistant speech text; user-agent receives
`response.final{outcome:"silence", close_audio}` with no speech plan (TTS actor
emits only optional earcon/feedback). History rendering of silence is a
structured typed outcome mapped by the prompt renderer to a non-content
control/context segment or empty assistant turn per validated policy; it never
injects control markup into user/assistant free text.

### 6.5 Compaction

Context management is explicit, scheduled, cooperative, and **not
bargable/cancellable**.

- **Qwen4 contexts:** production Qwen4 context is **256K = 262,144 tokens**
  (model card `qwen4-loom@bf96191`). Default compaction policy (configurable,
  to be tuned from statistics): **soft threshold 80% of context
  (~209,715 tokens)** schedules cooperative compaction after a turn;
  **hard/emergency threshold 90% (~235,929 tokens)** forces stop-the-world
  compaction before admitting a turn. Counts use Loom
  `/v1/chat/completions/input_tokens` on the exact canonical history + planned
  ephemeral turn shape (including tools/thinking); leave output/tool headroom
  and check the exact output budget separately. Log/emit stats for emergency
  compaction frequency and post-compaction summary/blob token size so the
  ratios can be tuned empirically.
- **Cooperative compaction (after response, overlapping playback):**
  1. Turn completes final response; `response.final` goes to the interaction
     actor (TTS/playback may begin); context extension/commit proceeds.
  2. Session schedules `Compacting{Cooperative}` and sends a special
     compaction turn to the model: a separate structured instruction segment
     says the session is about to be compacted and asks it to save necessary
     context (tools may be used to persist artifacts/tool state); the turn
     must return a single context summary blob via a typed tool/schema
     (`compaction.commit` or validated final field). Instructions/thinking/
     tools remain ephemeral.
  3. Commit transaction: archive old history to
     `history-archive/<rev>.jsonl`, atomically replace `history.jsonl` with a
     single `context_blob` record containing typed metadata + summary text,
     write snapshot metadata/SQLite context revision, rebuild/pin Loom
     checkpoint (or extend via canonical blob), emit `context.compacted`, ->
     `Idle`.
  4. **Cooperative queue behavior:** if new utterances arrive while
     `Compacting`, they are enqueued in `session_queue`; compaction is **not
     cancelled or preempted** — it runs to completion, then the session
     dequeues/coalesces/processes queued utterances. Barge-in cannot cancel
     compaction (only cancellable operations can be cancelled); the user can
     cancel queued utterances as a group without affecting running compaction.
     If compaction fails, keep the old valid context, emit an explicit error
     event, and follow the explicit retry/forced-turn policy (no
     half-compacted state).
- **Forced/emergency compaction:** triggered when exact input count would
  exceed the hard budget before a turn (or explicit admin request); same
  compaction turn/blob transaction but blocking/synchronous before the
  pending turn starts; queued utterances wait. Do not preempt a running
  cooperative compaction with new interaction.
- Compaction never rewrites `system.txt`/`turn_suffix.txt`, never persists
  ephemeral compaction instructions/thinking/tool scratch, and emits live
  events (`context.compaction.scheduled/started/committed/failed`) to user
  agents. Non-cancellable status is reflected in `SessionView` and command
  results (e.g. cancel request rejected/queued with explicit reason).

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

## 7. User-agent protocol, debug web UI, and live data model

- **Transport (public protocol):** local HTTP + WebSocket/SSE listener for
  browser/debug agents (default `127.0.0.1:8090`, separate from Loom's 8080)
  plus a Unix domain socket at `$GABBY_HOME/run/gabbyd.sock` with
  newline-delimited/framed JSON. Both expose the same typed public protocol;
  all messages are typed envelopes, free text fields are never parsed for
  control. No hidden/internal-only API is required by the debug UI.
- **Debug-quality web UI (initial spike):** bundled static SPA served by
  `gabbyd` (or a tiny static server in the same binary) using **only** the
  public protocol; functional/rough is fine, but it must expose all knobs and
  features for bring-up: persona creation/list/selection and session
  list/create/fork/bootstrap/switch (dropdown or equivalent), capture/upload
  audio (listen/stop), transcript revisions/quality ASR/selection, session
  queue, text/turn controls, model aliases/config view, checkpoints/caches/
  token budget/compaction trigger status, live events/log tail, TTS playback
  and feedback cue display, barge-in/interrupt/cancel, raw protocol inspector.
  It may become a real user agent later or be replaced.
- **Connection/session lock:** a user agent identifies itself, attaches to a
  session (`hello` + `attach {persona_id?, session_id, since_rev?}`) and is
  persistently locked to that session until an explicit `session.switch`
  succeeds. Multiple agents may attach (read/observe); input surfaces own
  capture/mic interaction per binding rules. Attach returns a `SessionView`
  snapshot (rev, bindings, active capture/turn/compaction, queue, last
  events); reconnect with `since_rev` replays from `session/log.jsonl` or
  returns a fresh snapshot + gap event.
- **Live updates:** the session task publishes typed events to all attached
  agents; this is the primary way Gabby updates user agents (utterance
  captured, queue/transcript revisions, turn phase, tool activity, feedback
  cues, final response with speech metadata, context/compaction changes,
  barge-in). Streamed reasoning/content deltas are opt-in observability
  events, not canonical content and not persisted to history; canonical and
  boundary-decoded events are always emitted.
- **TTS interaction:** user-agent gateway/speech actor receives
  `response.final` with the resolved speech plan (and feedback cues), calls
  Loom through the configured `tts` alias, streams PCM/audio to the user
  agent, and emits `playback.started/finished/interrupted`; this overlaps
  session context extension/compaction (§5.5, §6.4).
- **Commands (user agent -> Gabby):** capture begin/append/commit/abort,
  interrupt/cancel, barge-in, select transcript revision, queue
  coalesce/cancel group, explicit `session.switch`, session
  create/fork/bootstrap, persona admin commands, playback state
  (`playback.started/finished/interrupted`), subscribe/unsubscribe cursor,
  inspection/diagnostic commands. Every command has `request_id` and receives
  an explicit typed ack/result or error.
- **Session view/event schema (draft):** `SessionView {persona_id,
  session_id, display_name, kind, parent_session_id?, seed_kind, rev,
  context_rev, active_turn?, active_capture?, queue[], compaction?,
  bindings[], recent_utterances[], schema_version}`; event envelope `{v:1,
  event_id, session_id, rev, time, type, data}`. Event types include
  `session.created/renamed/forked/bootstrapped`, `surface.bound/switched`,
  `utterance.captured/queued/dequeued/coalesced/cancelled`,
  `transcript.revised`, `turn.started`, `turn.phase`, `tool.started/finished`,
  `feedback.cue`, `response.final`, `turn.completed/interrupted`,
  `barge_in.recorded`, `context.committed/compaction.*`, `playback.*`,
  `schema.*`, `error`. Text fields are separate from control enums/ids;
  schema versioned.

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
    config/                    # config + logical model aliases, home layout, logging
    control/                   # line-discipline schema + inner-most control-channel codec
  web/                         # debug-quality SPA static assets (public protocol only)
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
- **Dependency policy:** base capabilities as dependencies, application ours.
  Implementers are encouraged to ask whether a dependency is readily available
  and should be taken rather than hand-coding boilerplate; the human is open
  to dependency additions (must confirm) especially for common boilerplate
  (serde/JSON, tokio/async, HTTP/WebSocket/SSE client+server, SQLite bindings,
  CLI, logging, UUID/time). Prefer small, auditable, well-maintained base
  libraries pinned hermetically via Bazel crate_universe. Avoid "middleware"
  /framework dependencies that own application behavior (agent orchestrators,
  LLM SDKs, state-machine/workflow frameworks, opinionated web backends);
  Gabby's state machines, protocol, control codec, storage semantics, and
  turn/context logic stay in our code. No regex-based parsing of transcripts
  or control channels. Proposed base set to confirm in tasking: `serde`,
  `serde_json`, `tokio`, HTTP/SSE client + HTTP/WS server primitives,
  `rusqlite` (or SQLite C API via Bazel), time/uuid/random, lightweight CLI
  and structured logging.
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
  `RebuildingContext`, compaction failure, control-channel boundary error,
  Loom/ASR/TTS errors, schema version refusal) emits a structured error event
  + log; no silent fallbacks. Schema upgrade/version checks log the
  in-database vs required version on hard failure. Secrets/credentials are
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
- **M1 — Persona/session store:** SQLite schema + in-database schema version
  identity, built-in `gabby db upgrade` ordered migrations, daemon hard-fail
  when datastore is older than daemon requires, session directory creation,
  `system.txt`/`turn_suffix.txt`, `history.jsonl`/`log.jsonl`/snapshot records,
  artifact store (audio), session queue table, fork/bootstrap plumbing fields,
  persona/session admin CLI, atomic writes/recovery tests. Acceptance: schema
  round-trips + upgrade tests; stale/newer schema refusal tested; crash/restart
  preserves canonical state; fork from an earlier context rev creates an
  independent session.
- **M2 — Loom port + Qwen4 session/checkpoint plumbing:** HTTP/SSE adapter
  for chat streaming/cancel/input_tokens/checkpoint pin-delete-suspend and
  status; fake Loom fixture server; logical model aliases config
  (`chat`/`quick-asr`/`quality-asr`/`tts` -> deployment id/preset/endpoint);
  canonical history renderer; inner-most control-channel decoder + line
  discipline schema/control signal types (tested with streaming chunks,
  escapes, malformed/unknown fail-closed); checkpoint pin/rewind/rebuild
  tests. Acceptance: fixture tests cover cache hits/checkpoint fork/rewind/
  errors and decoder edges; live `/v1/status` health check against persistent
  256K-context stack; no turn loop yet.
- **M3 — Utturn input, transcript model, debug web UI shell:** public
  user-agent protocol and gateway (HTTP/WS/SSE + Unix socket, session
  lock/binding, snapshot/replay, persona/session admin), debug web UI shell
  using only public protocol, surface capture + durable session queue state
  machines, raw audio artifact storage, `quick-asr` alias job, `quality-asr`
  alias tool/command, transcript revisions/selection, live events and session
  log. Acceptance: scripted user agent and browser debug UI capture WAV, get
  quick transcript live, trigger quality revision, queue/coalesce/cancel;
  all state edges tested; GPU 0 media calls verified through aliases against
  `:8080`.
- **M4 — Turn loop, control channel, feedback, TTS actor, context commit:**
  session turn state machine with session queue; ephemeral prompt assembly
  (system/turn suffix/TurnSignal/control line discipline/history); Qwen4
  streaming with reasoning/tool calling; control-channel codec for inline
  XML-like signals (`<silent-response/>`, `<close-audio/>`, voice, earcons,
  `<feedback .../>`, `<context-ack/>`) plus initial structured tools
  (`utterance.quality_transcribe`, `utterance.revise_transcript`,
  `session.switch`, feedback/earcon, optional `turn.finish`); feedback cue
  catalog + autonomic progress cues; final response event with speech plan to
  the user-agent interaction/TTS actor (overlapping session maintenance);
  caller-side context extension via `<context-ack/>` hack; checkpoint
  pin/rewind; context-extending/rebuilding states; tests for all transitions.
  Acceptance: end-to-end text+TTS utturn loop against live Qwen4/Qwen3-TTS on
  `:8080`; debug web UI exercises all features via public protocol; history
  excludes ephemeral instructions/thinking/tools/control markup; silence/
  voice/earcon/feedback outcomes tested; boundary parser tested against
  split chunks/escaped/unknown tags.
- **M5 — Barge-in/interrupt and session switching:** cooperative cancellation
  scopes (active utterance + queued group where cancellable), generation/tool
  cancellation, last-good rollback, barge-in half-turn preservation, explicit
  and model-requested session switching (finish current turn cleanly then
  switch), session fork/bootstrap creation, stale-event rejection, race tests.
  Acceptance: scripted barge-in during generation/speaking stops cancellable
  work, resets context, records half-turn; queued group cancel/coalesce
  works; switching binds surface atomically; fork creates independent session;
  recovery paths tested.
- **M6 — Compaction and token budgeting (256K context):** input-count-based
  80%/90% thresholds (configurable, stats logged), cooperative compaction turn
  during playback, stop-the-world compaction only on budget/admin need,
  non-cancellable compaction with queued utterances waiting, queue
  coalescing/cancel-after, history blob replacement/archive/snapshot,
  checkpoint rebuild, live events, failure paths. Acceptance: long scripted
  conversation compacts without losing instructions; new utterances during
  compaction queue and process afterward without cancelling compaction; no
  half-compacted state.
- **M7 — Packaging/observability/runbook:** `gabbyd` user systemd unit
  (default `gabbyd.service`), config/alias example, debug-quality web UI
  polish, CLI/log inspection polish, runbook/provenance, schema upgrade
  runbook/hard-fail test, full smoke with real 256K Qwen4/ASR/TTS stack,
  documentation. Acceptance: service restarts cleanly and rehydrates sessions;
  stale schema hard-fails as designed; logs canonical; user can run a real
  voice utturn session through the debug web UI.
- **Later (separate epics after M7):** multimodal artifacts and media tools
  (9a), search/computer-use/common tools (9b), voice selection UI/audition
  (9c), full earcon/silence UX (9d), external coding-agent delegation (9e),
  heartbeat/schedules (9f), controller/streaming-hot-mic session layering
  (§11), session summary/vector-memory bootstraps, in-process Loom backend,
  future pure loom-serve context-extension API.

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
- **Streaming/hot-mic controller session layering:** not designed in detail
  yet. Anticipated shape: a distinct `controller` session kind (e.g. hot-mic/
  streaming endpointing) owns its real-time capture/endpointing models and
  delegates committed utterances to an **owned chat session** that retains all
  core reasoning, tooling, context, history and interaction logic. The
  controller owns only real-time signal handling/delegation, not core
  reasoning/tools; its models are separate configured aliases/producers. The
  data model already carries `sessions.kind`, `owned_chat_session_id`/link
  fields, fork/bootstrap and queue plumbing, so this layering can be added
  later without rewriting core session state. Utterance/transcript-revision
  records stay canonical for both chat and future controller-fed recognition.

## 12. Review resolutions (2026-12-27) and remaining minor defaults

All Draft 0.1 questions were resolved or folded into the design; remaining
items are non-blocking implementation defaults and may be adjusted during
tasking.

| Topic | Resolution in this draft |
|---|---|
| 3.2 control channel | Line discipline may instruct XML-like control sequences in model text; schema-driven inner-most streaming decoder separates typed control/free text before any higher layer; transcripts never parsed; malformed/unknown fails closed (§3, §5.2). |
| 4.1 fork/bootstrap/parallel sessions | Immutable history snapshots per context rev, fork-at-any-rev + context blob/summary seed plumbing, session kind/ownership fields; no vector DB/memory design now (§4.1, §4.3). |
| Debug UI (misc) | Functional debug-quality local web UI from initial spike, exposes all knobs/features, public protocol only; local HTTP/WS/SSE + Unix socket; may evolve/replace later (§1, §7, milestones M3/M4/M7). |
| 4.3 schema upgrade | In-database schema version identity + built-in `gabby db upgrade` migrations; daemon hard-fails if datastore is older than daemon requires (and rejects unknown newer schema) (§4.3). |
| 5.3 feedbacks | Typed feedback cue catalog with short spoken and/or displayed feedbacks ("Still thinking", "Making sure I heard that right", ...) in addition to earcons; model-requested or state-machine progress cues; ephemeral, not in history (§5.3). |
| 5.4 context extension | Caller-side line-discipline hack for now: extension turn responds with `<context-ack/>` control signal confirming memory of final turn; discarded at boundary; no Loom change now; pure loom-serve extension later optional (§5.4). |
| 5.5 model aliases | Config/code use aliases `chat`, `quick-asr`, `quality-asr`, `tts`; precise deployment ids/presets live only in config mapping (§2, §5.5). |
| 6.1 runtime style | Tokio-based pragmatic layering: truly event-driven state machines as tasks/actors; datastore/config/logging/short blocking helpers as normal serialized in-process APIs; no Erlang overkill (§6.1). |
| 6.5 Qwen4 context | Qwen4 owned and corrected to production 256K context (`context_capacity=262144`) with output limits fixed (default `max_tokens=32768`, `262144` longctx); card update `qwen4-loom@bf96191`, service revalidated (§2, §6.5). |
| 6.5 compaction/cancel | Compaction cannot be barged in/cancelled; new utterances queue and process after. Durable `session_queue` is part of data model; cooperative cancellation only for cancellable operations; utterance cancellation can cancel its queued group as a unit (§4.1, §6.4–§6.5). |
| 8.1 dependencies | Base capabilities as pinned dependencies preferred for boilerplate; implementers ask/confirm additions; avoid middleware/framework deps that own app behavior (§8). |
| 11 hot-mic layering | Future controller-style session (streaming/hot-mic) owns realtime models/endpointing and delegates to an owned chat session; core chat session retains reasoning/tooling/history; data model fields laid out now, not implemented (§11). |
| 12.3 silence/control syntax | Chosen XML-like inline controls with `<silent-response/>` (plus `<close-audio/>`, `<voice>`, `<earcon>`, `<feedback>`, `<context-ack/>`); line discipline in session/turn instructions relates them; strict typed boundary codec; structured tool equivalents where needed (§5.2–§5.3). |
| 12.5 compaction thresholds | With 256K context: soft 80% (~209,715 tokens) cooperative after turn, hard 90% (~235,929 tokens) emergency stop-the-world before admitting a turn, configurable; tune from emergency-compaction frequency and post-summary size stats (§6.5). |
| 12.6 tool set | Initial set is open and re-negotiable by implementers as the loop unfolds; vocabulary versioned at the boundary (§5.3, §8). |
| 12.7 session switch | Finish current turn cleanly, then signal/apply switch (model or UI); explicit user cancel may cancel the cancellable turn first (§6.2, §6.4). |
| 12.9 personas | Multiple personas supported from day 0.5 (one default for bring-up); persona setup as admin CLI/console action; user agent shows persona/session selector; future operator persona seam (§6.2, §7). |
| 12.11 TTS ownership | Gabby synthesizes TTS, owned by user-agent interaction/speech actor (not core session actor), overlapping session context maintenance/compaction; streams audio to user agent (§5.5, §7). |
| 12.12 maintenance timing | Not blocking: chosen ordering is `response.final` -> context commit/extension (caller-side ack) while TTS/playback overlaps; in-progress observability = typed phase/tool/feedback events plus opt-in deltas (§6.4, §7). |

Non-blocking defaults chosen (easily changed): default `GABBY_HOME=~/.gabby`,
daemon user systemd unit `gabbyd.service`, local public protocol/debug UI
listen address `127.0.0.1:8090` (Loom stays `:8080`), default persona name
created at bring-up. No blocking open questions remain; implementation agents
should re-raise anything that turns out to be unimplementably ambiguous.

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
| 3f Barge-in/interrupt rollback + prefix half-turn; queue models | §4.1, §6.4 |
| 3g Live session data model/event stream | §7 |
| 3h Cooperative/forced compaction transaction | §6.5 |
| 4 Typed tokenization/no regex/control separation | §3.2, §5.2 |
| 5 Rust unified Bazel layout, future in-process Loom | §8, §5.1 |
| 6 Observability/logs in Gabby home | §4.2, §9 |
| 7 Event-driven sub-daemons/tasks + complete state machines/tests | §6, §8 |
| 8 Fresh stellarmuppet repo, owned | §8 |
| 9a–9f Extensions + future hot-mic controller layering | §11 |
| Clarifications 2026-12-27 (control channel, fork, debug UI, schema upgrade, feedbacks, aliases, compaction/cancel, Qwen4 256K, deps, personas, TTS, switch) | §12 |

---

Draft 0.2 ends here. Review notes, corrections, and any further refinements
will be folded in before tasking.
