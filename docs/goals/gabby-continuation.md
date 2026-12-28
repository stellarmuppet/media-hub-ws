# Gabby status / continuation (after M7 — COMPLETE)

**Status: Gabby M0–M7 are complete, tested, packaged, documented and live-smoke
verified.** All child beads `sw-ec0.1`–`sw-ec0.8` and the epic `sw-ec0` are
closed.

- Workspace root: clean `main` @ `472679c` (pushed)
- Implementation repo: `sources/gabby` clean `main` @ `a151115` (pushed)
- CI: `cd /home/stella/media-hub-ws/sources/gabby && ./scripts/ci.sh`
  passes **16/16 Bazel test targets** + version smoke.
- Runtime service: user unit `~/.config/systemd/user/gabbyd.service`
  installed, **enabled and active** on `http://127.0.0.1:8090/`
  (`GABBY_HOME=~/.gabby`, config seeded from `config.example.toml`,
  `ExecStartPre=%h/.local/bin/gabbyd --check`, binaries in `~/.local/bin`).
- Persistent Loom stack: `loom-serve-live.service` untouched, active on
  `http://127.0.0.1:8080`; all four deployments (`chat` Qwen4 256K on GPU1,
  `quick-asr` Granite, `quality-asr` Qwen3-ASR, `tts` Qwen3-TTS on GPU0)
  report `ready`. Never stop/restart it for Gabby work; Gabby only calls it
  over HTTP using config aliases. No ad-hoc GPU1/`gpu-lock` work; media calls
  are GPU0 via aliases; keep 204 W cap.

## Commits (sources/gabby `main`)

| Bead | Milestone | Commit |
|---|---|---|
| `sw-ec0.1` | M0 foundation | `ea466e8` |
| `sw-ec0.2` | M1 persona/session store | `bb7730b` |
| `sw-ec0.3` | M2 Loom port/control codec | `73ecd9f` |
| `sw-ec0.4` | M3 gateway/utturn/UI shell | `43f9c63` |
| `sw-ec0.5` | M4 turn loop/feedback/TTS/extension/full UI | `47bf48f` |
| `sw-ec0.6` | M5 cancel/interrupt/barge-in/switch/fork/personas | `13a1a8b` |
| `sw-ec0.7` | M6 256K budgeting + compaction transaction | `17510d4` |
| `sw-ec0.8` | M7 packaging/CLI/schema runbook/full live smoke | `a151115` |

Root metadata commits: `46427a9` (M0), `231637a` (M1), `39a2b93` (M2),
`e7f7bc1` (M3), `311dfc4` (post-M3 continuation), `849fabc` (M4),
`0a4ce6f` (M5), `472679c` (M7 + epic closure; M6 landed with M7 root update).

## What is implemented

- Single unified Bazel/Rust codebase `//src:gabby`, `//bin:gabbyd`,
  `//bin:gabby`, `//tests:*`, embedded `web/`. Confirmed base crates only
  (recorded in `docs/build.md`); no frameworks/middleware; no new crates added
  after M3. No precise model names in `src/`, `bin/`, `tests/`, `web/`
  (aliases/config only; verified clean by grep each milestone).
- Persona/session SQLite v1 with in-database schema version/migrations/
  checksums, `gabby db upgrade` backups/transaction/refusal, daemon hard-fail
  on stale/newer/uninitialized/corrupt schemas; session files/history/log
  JSONL v1, immutable snapshots/context revisions, artifacts, utterances +
  immutable revisions/selection, durable queue/coalesce/cancel groups,
  fork-at-any-rev/bootstrap, recovery.
- `LoomBackend` port + HTTP/SSE adapter, logical aliases (`chat`,
  `quick-asr`, `quality-asr`, `tts`), persona-scoped Loom session keys/
  checkpoint cache (`gabby-<persona>--<session>`, hash-based checkpoint
  names), canonical renderer, `RebuildingContext`, inner-most schema-driven
  streaming control-channel codec (fail-closed, no regex), FakeLoom fixture.
- Public protocol v1 HTTP/WS/SSE `127.0.0.1:8090` + Unix socket
  `$GABBY_HOME/run/gabbyd.sock`; debug-quality web UI using only public
  protocol (personas/sessions/fork/bootstrap/switch, capture listen/stop/WAV
  upload, transcripts/revisions/quality/select, turn text send/cancel,
  barge-in, interrupt, feedback catalog editor, earcons, session voice/turn
  signal settings, TTS WebAudio playback + earcon tones + mute, queue,
  context stats/checkpoint/cache/compaction mode+trigger+status, daemon log
  tail, live events, raw protocol inspector).
- `SessionMachine` exhaustive state machine (`Idle`, `Preparing`,
  `Generating`, `ToolPending`, `ToolRunning`, `Finalizing`,
  `ExtendingContext`, `Cancelling`, `BargeInRecording`, `Compacting` with
  optional forced turn correlation, `RebuildingContext`, `Failed`), stale
  turn-id rejects, pure budget evaluation, feedback throttle/catalogs,
  surface/capture/job machines.
- Turn loop: queue consumption, ephemeral prompt assembly (system/
  turn_suffix/line discipline/typed TurnSignal/history/tools/current
  utterance, stateless exact `input_tokens`), control/tool outcomes, tools
  (`utterance.quality_transcribe`, `utterance.revise_transcript`,
  `session.switch`, `feedback.emit`, `earcon.play`, `turn.finish`) + structured
  tool error results, step caps/timeouts, cooperative cancel scopes,
  interrupt partial/rejected results, barge-in text/audio/existing utterance
  with pre/post-commit races + half-turn records, finish-turn session
  switching with surface `Switching` transaction + rollback + connection lock
  move, independent TTS speech actor with live-only `playback.*` events,
  canonical commit + caller-side `<context-ack/>` extension (line discipline
  + reworded instruction + user prompt for reliable model ack) + checkpoint
  pin/rebuild fallback, 256K budgeting (soft 80% 209,715 / hard 90% 235,929
  + output headroom 32,768 configurable) with soft cooperative and hard forced
  compaction, admin `context_compact {mode}`, compaction model turn using
  `compaction.commit`, candidate ack verification, archive (`history-archive/
  <old_rev>.jsonl`) + immutable snapshot + single `compaction` blob history
  replacement, non-cancellable/not-bargable Compacting with queued work
  waiting, cumulative stats/events.
- Packaging/ops: `packaging/gabbyd.service`, `scripts/install.sh`, CLI
  `status`, `health`, `db status/upgrade`, `persona`, `session`, `log
  [--follow]`, `watch`, `queue`, `compaction`, `--json`, read-only inspection
  via `open_persona_readonly` (no recovery side effects on live daemon), docs
  `docs/{operations,schema-upgrade,turn-loop,barge-in-switching,
  compaction-budgeting,protocol-gateway,store,loom,control-channel,build,
  state-machines}.md`.
- Live end-to-end utturn smoke through running `gabbyd.service` verified:
  WAV upload → quick Granite ASR + quality Qwen3-ASR revision selected →
  Qwen4 turn with automatic spoken feedback cue + `turn.finish` tool + TTS
  playback overlap + clean extension/checkpoint pin + corrected transcript in
  history; barge-in; fork/switch; admin forced compaction blob + follow-up
  memory answer; `systemctl --user restart gabbyd.service` rehydration +
  post-restart turn; CLI read-only diagnostics; service RSS ~20.9 MB / 65
  threads. Evidence in `docs/operations.md` and bead `sw-ec0.8`.

## If work resumes

Nothing is required to complete the epic. Useful follow-ups only if requested:

- Run `cd sources/gabby && ./scripts/ci.sh`; inspect service with
  `systemctl --user status gabbyd.service`, `~/.local/bin/gabby --home
  ~/.gabby status`, `curl http://127.0.0.1:8090/v1/health`; Loom stack with
  `curl http://127.0.0.1:8080/v1/status`.
- Logs: `~/.gabby/logs/gabbyd.jsonl` and per-session `log.jsonl`; CLI
  `gabby log --daemon --follow` or `--persona P --session S --follow`.
  Log rotation is intentionally deferred.
- `~/.gabby/personas/` currently holds live-smoke personas (`alice`, `final*`)
  from M7 verification; they are preserved service data, not required for
  correctness. Clean only if the user asks.
- Schema upgrades: `gabby db upgrade` with `gabbyd.service` stopped; see
  `docs/schema-upgrade.md`; never auto-upgrade; `gabbyd --check` hard-fails
  exit 2 on stale/newer/corrupt schemas.
- Restarting Gabby: `systemctl --user restart gabbyd.service` (never touch
  `loom-serve-live.service`); reinstall: `./scripts/install.sh --start`.
- Possible future extensions (design §11 seam backlog, not tasked): multimodal
  artifacts, extra tools/search, streaming/hot-mic controller session,
  in-process Loom adapter, log rotation.
