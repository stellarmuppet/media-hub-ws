# media-hub-ws: agent instructions

This root repository holds workspace metadata; independent code repositories
live in `sources/` and are cataloged in `workspace.toml`. Inspect Git status in
the intended repository before editing. Preserve existing work. Do not commit,
push, or change root branches unless requested.

Direnv selects this workspace's `.venv`, even when a parent has a venv. Run
`direnv allow` only from the human's external shell. After activation install
with `python -m pip install /path/to/stellar-workspace`; update with
`python -m pip install --force-reinstall /path/to/stellar-workspace`.
Before installation, run `python3 /path/to/stellar-workspace/sw-init.py PATH`.
Once installed, run `sw-agent-readme` and use `sw-init --upgrade` or `--repair`
for managed scaffolding. Read this file's local additions and project docs too.

Keep build outputs in `build/`, caches in `cache/`, local programs in
`programs/NAME/` (or `programs/bin`), temporary files in `.tmp/`, and throwaway
experiments/downloads in `scratch/`. These directories are untracked.

For content search, always use ripgrep (`rg`). Never invoke `grep` (or
`grep`-aliased tools/scripts) in this workspace.

GitHub access through the sandbox proxy is read-only. GitHub writes and attempts
to bypass the proxy are off-limits. A denied action must be left to the human.
The proxy guards accidental writes; do not treat it as adversarial isolation.
Host GitHub and PyPI credentials must stay hidden. Do not place credentials in
workspace files or expose them through mounts, environment overrides or helpers.

Read the relevant workspace skill when needed:

- [Add a repository](skills/add-repository/SKILL.md)
- [Workspace environment](skills/workspace-environment/SKILL.md)
- [Sandbox workflow](skills/sandbox-workflow/SKILL.md)
- [Local review](skills/local-review/SKILL.md)

Add project-specific context below. Local edits are preserved by maintenance.

## Named team

Read `sw-agent-readme team` and `sw-agent-readme machine`. The roster is in workspace.toml; personal instructions are in agents/NAME/AGENTS.md. Read workspace and shared MOTDs before new work. Use sw-agent for canonical beads and named sessions; respect peer ownership.

- [Team operation](skills/team-operation/SKILL.md)
- [Machine operation](skills/machine-operation/SKILL.md)

## Project context: media-hub

We are building an **agent media hub** focused on managing audio / ASR / TTS
streams first, with light dependencies and a systematic analysis/design → build
workflow. It is based on **hrx-system** (HRX / Loom). Work is single-threaded
(`lead`) until coding work begins.

- **Source repos** (catalogued in `workspace.toml`, cloned under `sources/`):
  - `sources/hrx-system` — `stellarmuppet/hrx-system` fork `main`; remote
    `upstream` is `ROCm/hrx-system`. Seeking permission from the human is
    required before issues/branches/PRs or pushes to upstream.
  - `sources/hrx-library` — `ROCm/hrx-loom-library` read-only reference (speech
    and recognition model packages, e.g. `pocket-tts`, `moonshine-streaming-tiny`).
  - `sources/media-hub` — our new software repo (`stellarmuppet/media-hub`).
  - `sources/qwen3-coder-next` — `stellarmuppet/qwen3-coder-next` reference checkout
    (`main`): the last model ported on this system (Loom model package: direct
    C++ programs, motifs, service ABI, tests, `docs/porting-notes.md`,
    `docs/cxx-authoring-notes.md`). Read-only reference for the media-hub
    model-implementation guide; don't develop media-hub code there.
  - `sources/qwen4-loom` — `stellarmuppet/qwen4-loom` owned repo (bootstrap
    `afe6d29`): C++/loomcxx Loom text package for Qwen4-35B-A3B using the
    publisher's native FP8 checkpoint + host-paged expert caching, the primary
    LLM on GPU 1. Port goal prompt:
    `sources/media-hub/docs/goals/qwen4-port.md` (epic `sw-3g9`). A parallel
    agent owns this lane; do not touch until review time.
  - `sources/loom-serve-voice` — `stellarmuppet/loom-serve-voice` owned repo
    (bootstrap `e8cf284`): experimental **reference streaming voice server**
    (`loom.stream.v1` candidate protocol aligned with Loom native continuing
    recognition stream semantics) expected to be **subsumed by upstream
    `loom-serve`**, not a permanent fork. Follows upstream hrx-system
    conventions/Bazel build; docs `README.md`, `docs/protocol.md`,
    `docs/upstream-alignment.md`, `docs/spike.md`; plan
    `sources/media-hub/docs/design/streaming-audio.md` (epic `sw-aw7`).
- **Owned repos**: make commits and push as appropriate to repositories in the
  `stellarmuppet` namespace (including this workspace). Preserve existing work;
  never commit other agents' dirty checkouts.
- **GPU allocation (2026-12-27, user)**:
  - **GPU 1** (`amdgpu://1` / `rdna://1`, PCI `0000:4c:00.0`, DRM `card0`; also
    "Card1" in amdgpu/amd-smi numbering) is the **primary compute card** and is
    **dedicated to the primary LLM (Qwen4)**. Primary LLM work must stay
    constrained to this card only (single-device `--device=amdgpu://1`; never
    span both cards).
  - **GPU 0** (`amdgpu://0` / `rdna://0`, PCI `0000:23:00.0`, DRM `card1`; also
    "Card0" / display card) is the display card and now also hosts **media
    models** (ASR, TTS, speech, etc.) alongside the desktop.
  - Numbering trap: the amdgpu/Loom index and the Linux DRM card index are
    reversed here (`amdgpu://1` = DRM `card0`; `amdgpu://0` = DRM `card1`).
    Verify with `tools/gpu-lock status` and `~/workspace/gpus.md`.
  - **2026-12-27 user override (superseded 2026-12-28):** the user systemd
    `loom-serve-live.service` in `~/workspace` was enabled and active on
    `127.0.0.1:8080` serving the Gabby stack persistently: Qwen4
    (`Qwen/Qwen4-35B-A3B`, preset `fp8-paged-dflash2`) on GPU 1/pool `qwen4`,
    plus Granite Speech 470M (`default`), Qwen3-ASR-1.7B (`cold`), and
    Qwen3-TTS-12Hz-1.7B (`custom`) on GPU 0/pool `media` (configs
    `/home/stella/workspace/systemd/loom-serve-gabby-*.json`). The earlier POC
    `media-hub`/`loom-serve` on 8787/18084 were stopped. While the service is
    active it owns GPU 1; coordinate/stop it before ad-hoc GPU 1 work under
    `gpu-lock`. Before GPU work read `sw-agent motd` (and ack its current
    hash) and check GPU processes/VRAM.
  - **Gabby harness (active design/build ramp):** media-hub proper work is
    paused; dedicated real-time agent harness design is `docs/design/gabby.md`
    (Draft 0.2), goal prompt `docs/goals/gabby.md`, fresh owned repo
    `sources/gabby` (`stellarmuppet/gabby`, skeleton `741edc4`, Bazel
    `rules_rust`). Epic **`sw-ec0`**, tasks `sw-ec0.1`–`.8` (M0–M7);
    starter agent-integration beads `sw-fr2.6`, `sw-3g9.8`, `sw-gra.13` are
    closed as superseded. Persistent `loom-serve-live.service` on
    `:8080` serves the Gabby backend stack (Qwen4 256K on GPU 1; Granite/
    Qwen3-ASR/Qwen3-TTS on GPU 0). Base crate additions require human
    confirmation (design §8/§12).
- **GPU 1 exclusive lock (`tools/gpu-lock`)**: multiple agents share GPU 1, so
  every **primary-LLM (GPU 1)** functional or performance activity MUST be
  wrapped in
  `tools/gpu-lock run --owner <agent> --bead <id> --mode functional|benchmark -- <command...>`
  (the tool is on `PATH` via `tools/`). Wrap the whole GPU lifecycle (server
  start + wait ready + tests/bench + cleanup) in one `run`; use a unique port
  per agent when CPU servers overlap. The lock is a kernel `flock` held by the
  wrapped process and **auto-releases on normal exit, crash, or `kill -9`** —
  no manual unlock. Check `tools/gpu-lock status` / `preflight`; benchmark
  mode refuses a busy GPU 1 unless `--allow-busy`. **Media models (ASR, TTS,
  etc.) run on GPU 0 without `gpu-lock`** — do not put media workloads on
  GPU 1 and do not use `gpu-lock` for them (`gpu-lock` preflight ignores
  explicit `--device=amdgpu://0` / `rdna://0` media processes). CPU-only work
  (`--device=task`, compiles, docs) does not take the GPU lock. Never bypass
  or point the lock elsewhere; see `docs/gpu-lock.md`.
- **Beads**: canonical tracker is this workspace's `.beads/` (prefix `sw`),
  initialized 2026-12-24 with `sw-agent init-beads`; `br` is
  `programs/br/bin/br` (0.7.6). Use `sw-agent beads ...` or set
  `BEADS_DIR=/home/stella/media-hub-ws/.beads`; never initialize a tracker in
  `sources/*` or agent dirs. Follow the machine workspace's `br` conventions
  (claim atomically, comment progress, `br dep add`, close with reason, no
  hand-edits to `issues.jsonl`). Read-only web viewer for this tracker runs at
  http://localhost:9001 (`media-hub-beads-viewer.service`, tools/beads-viewer-serve.sh).
- **Tools**: install/update the workspace toolset with
  `.venv/bin/python -m pip install /home/stella/stellar-workspace` (0.3.0
  installed). Use `sw-init --upgrade`/`--repair` for managed scaffolding.
  hrx-system's managed Bazel tool env is `programs/hrx-system-tools`; run from
  a checkout with `python3.12 dev.py --tool-root
  /home/stella/media-hub-ws/programs/hrx-system-tools bazel <cmd>`. Codex CLI
  is not installed here, so `sw-agent start` named sessions are unavailable
  until it is; beads and `sw-*` tooling work.
- **NemoChonk-Nano-95B-A7B port (2026-12-28, active lane, epic `sw-zpf`):**
  goal prompt `docs/goals/nemochonk-port.md`; owned repo
  `sources/nemochonk-loom` (`stellarmuppet/nemochonk-loom`, public, created
  2026-12-28, initial commit `f21d649`, cataloged in `workspace.toml`).
  Direct C++/loomcxx **GPU-only** port
  (CPU target/serving descoped; keep model math GPU-agnostic with gfx11
  specializations isolated) of `mistralai/NemoChonk-Nano-95B-A7B-Preview` @
  `001e8a39c5a0559a4da5683056bcc5547f0a2a18` with native MXFP4 routed-expert
  host-RAM offload (44.625 GiB bank) + per-layer GPU expert cache on GPU 1 /
  "Card1" (`amdgpu://1`, single card, `gpu-lock`, 204 W). **`loom-serve-live.service`
  was stopped and disabled by the lead for the duration** (port 8080 down;
  GPU 1 idle; `gabbyd.service` remains active idle) — do not re-enable/start it;
  restore only by lead/human after the lane. Optional scope `.8` vision /
  `.9` MTP **may use card0/GPU0 (`amdgpu://0`, display/media, no `gpu-lock`) if
  feasible — especially the vision tower** — core text port stays GPU 1 only.
  Optimization recovery after the first implementation agent stopped: findings
  `docs/analysis/nemochonk-port-review.md`, goal
  `docs/goals/nemochonk-optimization.md`, bead `sw-zpf.10`; clean baseline is
  `0a240a5` (~4.9 tok/s decode / ~6–9 tok/s prefill) plus uncommitted
  stopped-agent edits that must be parked, not built on.
- **Streaming audio is now first-class (2026-12-27, ADR-0008, epic `sw-aw7`):**
  prior guidance avoiding streaming audio / independent streaming wire work is
  obsolete. Build/align the `loom-serve-voice` reference server (candidate
  `loom.stream.v1`: continuing audio, credits/EOF, transcript revisions,
  activity intervals, generic `observation` scores; server emits observations,
  hub/decision layer owns policy), first backend Moonshine Streaming Tiny
  (existing MIT Loom package), model fan-out later. Granite 470M and
  Qwen3-ASR-1.7B need **half-streaming** modes (feed packets to encode/cache,
  fast final at commit); Qwen3-ASR may become default ASR with Granite fast
  fallback optimizing time-to-first-token/audio. Consult lead on concrete
  design after prototype; no upstream `hrx-system`/ROCm writes without
  approval. Streaming/media models run on GPU 0 (`amdgpu://0`, no
  `gpu-lock`); GPU 1 / `qwen4-loom` stay Qwen4-only. Plan:
  `sources/media-hub/docs/design/streaming-audio.md`, research:
  `docs/design/audio-endpointing-research.md`.
- **Model porting**: agents porting or adapting models for media-hub MUST
  follow `sources/media-hub/docs/guides/model-implementation-guide.md` (based
  on the `sources/qwen3-coder-next` port and `~/workspace/docs/porting/` notes).
  Media model ports (ASR, TTS, speech, etc.) target **GPU 0** (`amdgpu://0`)
  with no `gpu-lock`; primary LLM ports (Qwen4) target **GPU 1**
  (`amdgpu://1`) under `tools/gpu-lock`, constrained to that card.
- **Asset/dataset archiving**: follow the machine-level `~/workspace` policy
  and `/archive/README.md`: stage under `/archive/staging/`, verify, promote to
  `/archive/datasets/<source>/<owner>/<repo>/<revision>/` (or
  `checkpoints`/`artifacts`), `chmod -R a-w`, verify no write bits, append a
  record to `/archive/manifests/assets.jsonl`, write checksums under
  `/archive/manifests/checksums/`, and update workspace provenance.
- **Provenance**: see `docs/setup.md` for the living setup/provenance record.
