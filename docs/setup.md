# media-hub-ws setup and provenance

Living record of this workspace's repositories, tools, machine allocation, and
asset policy. Update it when any of those change.

## Project

We are building an **agent media hub** focused on managing audio / ASR / TTS
streams first, with relatively light dependencies and a systematic
analysis/design → build workflow. It is based on `hrx-system` (HRX / Loom).

## Repositories (`sources/`, catalogued in `workspace.toml`)

| name | remote | branch @ commit | notes |
|------|--------|-----------------|-------|
| `hrx-system` | `https://github.com/stellarmuppet/hrx-system.git` (origin), `https://github.com/ROCm/hrx-system.git` (upstream) | `main` @ `ad1e21cf40` | Our fork (adds C++ facades on top of upstream `ca2bea57ff`). Loom compiler/runtime/server (`loom-serve`) with speech synthesis and audio transcription services. Upstream changes (issues/branches/PRs in `ROCm/hrx-system`) require explicit human permission. |
| `hrx-library` | `https://github.com/ROCm/hrx-loom-library.git` | `main` @ `8966651c` | Read-only upstream reference of Loom model packages; includes speech synthesis (`model/kyutai/pocket-tts`) and speech recognition (`model/moonshine-ai/moonshine-streaming-tiny`) packages. Do not push here without permission. |
| `media-hub` | `https://github.com/stellarmuppet/media-hub.git` | `main` @ `6ca5f10` | New software repository owned by `stellarmuppet/media-hub`: design docs + v0 implementation (Rust workspace: M0 foundations, M1 audio plane closed; M2 model plane in progress — Loom HTTP clients, role registry, `models.*` RPC, `talk` voice POC spike with OpenCode/OpenRouter chat + Granite live ASR + Qwen3-TTS; primary web surface epic `sw-0jb`: `.1` shared voice pipeline, `.2` hub web listener/embedded SPA+WS `mh.surface.v1` subset, `.3` mobile-first multimodal SPA/PWA shell, `.4` Web Audio/AudioWorklet engine/waveforms/controls/PTT·cancel, `.5` multimodal attachment store/upload API/SPA capture+preview+chips, `.8` Tailscale Serve HTTPS runbook/helper + desktop HTTPS/WSS validation + **user-validated desktop/mobile direct and installed PWA** all closed 2026-12-27; slight TTS mispronunciations deferred as model/voice quality follow-up `sw-tts-nlt.3`; `.6` Opus-over-WS + `.7` deferred WebRTC remain. **Streaming audio back-plane is now active (ADR-0008, epic `sw-aw7`, plan `docs/design/streaming-audio.md`):** reference `loom-serve-voice` server (new repo) + candidate `loom.stream.v1`, Moonshine Streaming Tiny bring-up, media-hub streaming role/Tap-to-Start spike, Granite/Qwen3-ASR half-streaming modes, upstream alignment consult; obsolete no-streaming guidance updated; M3–M6 after). Sibling model repos Qwen3-ASR, Granite and Qwen3-TTS are complete. |
| `qwen3-coder-next` | `https://github.com/stellarmuppet/qwen3-coder-next.git` | `main` @ `225f4e2` | Reference: the last model ported on this system (Loom/HRX model package with direct-C++ programs, motifs, service ABI, tests, porting + C++ authoring notes). Read-only reference for the media-hub model-implementation guide; has an additional remote branch `origin/live`. |
| `qwen3-asr-loom` | `https://github.com/stellarmuppet/qwen3-asr-loom.git` | `main` @ `46651fc` (half-streaming + direct A/B docs) | Wave-1 ASR ladder port + optimization pass: `Qwen/Qwen3-ASR-1.7B` Loom recognition package validated on gfx11 (`amdgpu://1`) and CPU (`task`/`x86:avx2`); `x86:scalar` blocked by compiler gap LOWERING/034 (accepted by human 2026-12-25; no scalar path needed). Baseline code `76865c2`, benchmarks/Vulkan `44356f3`; optimization pass `52d2475` (WMMA tiled projections/conv, GEMV decode, flash decode attention, vectorized norms, parallel argmax) + docs/benchmarks `af9ede7` now meets W7900 2/8/20 s TTFS targets (`49.4/232.2/423.6 ms` p50) with unchanged WER; GPU/CPU/Vulkan validation under `gpu-lock`. See package `docs/porting-notes.md`/`README.md`; README "Generated with" attestation (DeepSeek V4.1 Flash 1214 via OpenRouter, session cost $1.38) at `91ad1cb`. **Half-streaming `sw-aw7.6` closed @ `508c5b7`**: `default`/`cpu` presets cached 1 s mel/AuT windows + decoder KV prefill (16,320-frame input window), `cold` preset preserves legacy full-context; fixed shared WMMA duplicate-tile residual aliasing; 26/26 HTTP stream==cold parity, 14/14 native continuing-stream tests; GPU 0 paced commit-final 51.2/235.5/395.7 ms (2/8/20 s), active RTF 0.032–0.035; **heavy CPU performance sweeps descoped per user direction**; recommendation Granite fast English default/fallback, Qwen multilingual/quality default/fidelity fallback. |
| `granite-speech-loom` | `https://github.com/stellarmuppet/granite-speech-loom.git` | `main` @ `51f683a` (half-streaming; earlier port `bbce007`/`6b99a39` + opt `.12.2` `5f967a9`, `.12.1` `087206a`, `.12.3` `2b51e14`, `.12.4` `8f2627e` + README benchmarks/Generated-with `47fed02`) | Wave-2 fast/small ASR companion port (`sw-gra.6`, closed; optimization `.12.1`–`.12.4` closed; lead re-ran under `gpu-lock`), P3 micro-fusions `.12.5`–`.12.8` deferred: `ibm-granite/granite-speech-5.0-470m-turboctc` (7 languages En/Fr/De/Es/Pt/It/Ja, Apache-2.0, CTC non-autoregressive) Loom recognition package validated on gfx11 (`amdgpu://1`) and CPU (`task`/`x86:avx2`); `x86:scalar` blocked by compiler gap LOWERING/034 (same accepted wave-1 exception). 13 kernel unit cases + GPU access sanitizer pass; final GPU warm TTFS p50/p95 7.9/8.2 (1 s), 14.3/14.7 (8 s), 30.2/32.4 (15 s), 21.9/23.1 ms (20 s); CPU RTF 0.178–0.182; weighted WER 0.0430 (4 English clips, med_8s 0.10 BF16 near-tie); ~0.95 GB weights; workgroup FFT log-mel (2.93 ms → 28.8 µs). README "Generated with" attestation (DeepSeek V4.1 Flash 1214 via OpenRouter, session cost $1.31) at `47fed02`. **Half-streaming `sw-aw7.5` closed @ `51f683a` (code `22e2a82`)**: `streaming`/`streaming_cpu` presets (half_streaming option) encode complete 128-token blocks/cache greedy CTC ids while speech streams, EOF finalizes trailing partial block once, cold default unchanged; GPU 0 commit-final ~17.1 ms vs cold ~38.7 ms (20 s), CPU ~1.72 s vs ~4.40 s; full golden/chunk/boundary/guard/reset/cancel tests; 10.24 s block non-causality architectural limit documented. See package `docs/porting-notes.md`/`README.md`; goal prompt `sources/media-hub/docs/goals/granite-speech-470m-port.md`. |
| `qwen3-tts-loom` | `https://github.com/stellarmuppet/qwen3-tts-loom.git` | `main` @ `c0f35bd` (implementation `b704c36` + benchmark/docs `714ccc1` + opt pass 1 `0efa43b` + opt pass 2 `388daec` + opt pass 3 `7e5977c` + README benchmarks/generated `c0f35bd`; pushed to origin/main 2026-12-25 @ `c0f35bd`) | TTS provider ladder first port (`sw-tts-nlt.1`, D19): Qwen3-TTS-12Hz 1.7B CustomVoice/VoiceDesign/Base (x-vector) Loom speech ABI 2 package on gfx11 + `x86:avx2`. Implemented and validated V1–V5: tokenizer exact, codec 76.01 dB native-F32 SNR, Base x-vector corr 0.999998; compile 325/325 (159 roots) + isolated bench 16/16 + unit/sanitizer 4/4 + smoke/boundary + loom-fetch serving; V3 GPU clean WER 0.0/stressed 0.0106/Chinese CER 0.0 (numbers/names review set documented), CPU subset parity 0.0; V4 35-clip blind bake-off incl. Pocket TTS baseline at `scratch/bakeoff/` (lead reviewed: no obvious quality issues; formal ratings deferred); V5 GPU TTFA p50 372–392 ms, baseline RTF 1.38/1.79/2.39; opt pass 1 (`sw-tts-nlt.2.1` compact decoder context, `0efa43b`) -> RTF 0.812/0.828/0.866; opt pass 2 (`sw-tts-nlt.2.2` common fusions, `388daec`) -> RTF 0.772/0.786/0.819; opt pass 3 (`sw-tts-nlt.2.3` tiled F32 conv/linear kernels, `7e5977c`) -> RTF 0.525/0.529/0.551 short/medium/long with bit-exact PCM (28/28 V3 WAVs) and TTFA p50 289–299 ms, CPU RTF ~15.1–15.7; optimization passes 1–3 (`sw-tts-nlt.2.1/.2.2/.2.3`) complete/closed; architecture follow-up `sw-tts-nlt.2.4` open (P2 future). Six checkpoints archived read-only; README "Generated with" attestation (DeepSeek V4.1 Flash 1214 via OpenRouter, session cost $1.33) at `c0f35bd`; goal prompt `sources/media-hub/docs/goals/qwen3-tts-port.md`. |
| `qwen4-loom` | `https://github.com/stellarmuppet/qwen4-loom.git` | `main` @ `bf96191` (production 256K-context presets; core port/optimization/DFlash2 `febb8b4`) | Owned primary-LLM port repo (`sw-3g9` epic): `Qwen/Qwen4-35B-A3B` native E4M3FN block-scaled FP8 + host expert caching/PLE file-window paging, direct C++/loomcxx Loom text ABI 2 package on GPU 1 (`amdgpu://1`) + x86-64 CPU (`task`/`x86:avx2`). Port/optimization/DFlash2 validated (`febb8b4`); **production card update `bf96191`**: `context_capacity=262144` (256K) on all presets, default `max_tokens=32768` (`262144` longctx); model is owned for Gabby integration (persistent `loom-serve-live.service` serves `fp8-paged-dflash2` on GPU1; see `docs/design/gabby.md`). Checkpoints verified/archived read-only (below); goal prompt `sources/media-hub/docs/goals/qwen4-port.md`. |
| `nemochonk-loom` | `https://github.com/stellarmuppet/nemochonk-loom.git` | `main` @ `f21d649` (initial README commit, 2026-12-28) | New owned GPU-only C++/loomcxx port repo for `mistralai/NemoChonk-Nano-95B-A7B-Preview` (epic `sw-zpf`, goal `docs/goals/nemochonk-port.md`): native MXFP4 routed-expert host offload + GPU MRU cache on GPU 1 (`amdgpu://1`), GPU-agnostic code with gfx11 specializations; CPU target/serving descoped; optional `.8` vision / `.9` MTP may use card0/GPU0 (`amdgpu://0`). Tokenizer config ported to Loom `huggingface-json` without Loom changes. |
| `gabby` | `https://github.com/stellarmuppet/gabby.git` | `main` @ `a151115` (M7 complete) | Owned dedicated real-time agent harness repo (epic `sw-ec0`, tasks `.1`–`.8`; design `docs/design/gabby.md` Draft 0.2, goal prompt `docs/goals/gabby.md`): unified Rust/Bazel `rules_rust` codebase laid out like a C++ project (not crate farm), placeholder modules `src/{core,control,protocol,store,loom,daemons,config}`, `bin/{gabbyd,gabby}`, `tests`, `web/` debug UI skeleton, design snapshot; `./scripts/ci.sh` passes `//tests:skeleton_test`. Qwen4 256K on GPU1 + Granite/Qwen3-ASR/Qwen3-TTS on GPU0 persistent via `loom-serve-live.service` (:8080); base crate additions require human confirmation. |
| `loom-serve-voice` | `https://github.com/stellarmuppet/loom-serve-voice.git` | `main` @ `7591e62` (protocol shell + fixture server + Moonshine backend + C++ importer/cancel lifecycle fixes) | Owned **reference streaming voice server** (`sw-aw7` epic, ADR-0008): upstream-aligned `loom.stream.v1` candidate (continuing audio credits/EOF, transcript revisions, activity intervals, generic `observation` scores), Apache-2.0 WITH LLVM-exception + upstream Bazel/format conventions; expected to be **subsumed by upstream `loom-serve`** (not a permanent fork). `sw-aw7.1` @ `aaae625`: fixture protocol shell + RFC6455 `/v1/stream` server + conformance tests (`./scripts/ci.sh` 5 tests). `sw-aw7.2` @ `1f2b3b1`: Moonshine Streaming Tiny continuing-input backend over upstream native recognition stream service on GPU 0 `amdgpu://0` (no `gpu-lock`), transcript-only wire profile (`input_credit_frames=320`, `max_input_frames=655360`, 4 resident slots), native `native_*_ms` stats, `scripts/moonshine_smoke.py` client; GPU 0 evidence: exact reference transcript on 3.84 s `short.pcm`, open->complete ~1.29–1.35 s, first transcript ~0.09–0.17 s, concurrent/partial/silence/fixture coexistence, SIGTERM exit 0. Prototype host links upstream `@hrx` implementation targets via local override + temporary `--nocheck_visibility` (input to `.4` upstream alignment; no `hrx-system` edits). **`.3` closed @ `4732e73`** (media-hub `[models.roles.asr_stream]` client/policy + web Tap-to-Start worker, tests + GPU0 live smoke); **`.5`/`.6` closed** (`granite-speech-loom@51f683a`, `qwen3-asr-loom@508c5b7`; CPU performance sweeps for `.6` descoped per user direction); **`@7591e62` host fixes**: links C++ importer (`--@hrx//loom/config/import:enable=cxx`) so `.cxx` cards work directly (Granite `streaming` verified ~117 ms open→complete exact transcript on GPU0) and retires cancelled/errored native rows via owner pump (6 sequential cancel/reopen cycles). Next: `.4` upstream alignment consult and `.7` EOU/activity fan-out. Docs `README.md`, `docs/protocol.md`, `docs/upstream-alignment.md`, `docs/spike.md`; plan `sources/media-hub/docs/design/streaming-audio.md`. |

Clone commands:

```sh
git clone https://github.com/stellarmuppet/hrx-system.git sources/hrx-system
git -C sources/hrx-system remote add upstream https://github.com/ROCm/hrx-system.git
git clone https://github.com/ROCm/hrx-loom-library.git sources/hrx-library
git clone https://github.com/stellarmuppet/media-hub.git sources/media-hub
git clone https://github.com/stellarmuppet/qwen3-coder-next.git sources/qwen3-coder-next
```

The root `.gitignore` excludes `sources/*`, so checkouts stay independent and
are not committed from the workspace root.

## Tools

| tool | location | version / source | notes |
|------|----------|------------------|-------|
| stellar-workspace (`sw-init`, `sw-agent`, `sw-agent-readme`, `sw-sandbox`, `sw-review`) | `.venv` (installed from `/home/stella/stellar-workspace`) | 0.3.0 | Workspace venv is Python 3.15.3 selected by `.envrc`; reinstall with `.venv/bin/python -m pip install --force-reinstall /home/stella/stellar-workspace`. |
| `br` (beads_rust) | `programs/br/bin/br` (also `~/.local/bin/br`) | 0.7.6, checksum-verified via `sw-agent install-br` | Canonical tracker is `.beads/` in this workspace root. |
| `bv` (beads_viewer) | `~/.local/bin/bv` | v0.30.0 | Optional TUI/dashboard reader for the same tracker. |
| `hf` (huggingface_hub + hf-xet) | `.venv` | 2.8.0 | `hf download REPO` fills `~/.cache/huggingface/hub`; `hf auth login` (or `HF_TOKEN`) for gated repos such as `kyutai/pocket-tts`. |
| `hrx-loom` SDK (`loom-serve`, `loom-fetch`, …) | `.venv` | 0.3.0 (with `[hf]` extra) | Fetches Loom model packages + weights (`loom-fetch`); model prefetch helper: `tools/prefetch-models.sh`. |
| hrx-system developer tool env | `programs/hrx-system-tools` | created by `python3.12 dev.py --tool-root ... bazel setup` | Managed Bazel/bazelisk, buildifier, buildozer, clang-format, cmake, ninja, ruff, lefthook, zizmor. Invoke from a checkout as `python3.12 dev.py --tool-root /home/stella/media-hub-ws/programs/hrx-system-tools bazel <cmd>`. |
| System toolchain | host dnf packages | clang 23.1.6, lld, cmake 4.3.0, ninja 1.13.2, python3.12.16, gcc-c++ | Installed machine-wide; see `~/workspace/programs.md`. |

`sw-agent doctor` currently reports the Codex CLI is not installed (only
OpenCode is on this machine). Named team sessions via `sw-agent start NAME`
require Codex; beads work directly through `sw-agent beads` / `br`.

## Machine / GPU allocation

- Physical GPU ledger: `~/workspace/gpus.md`.
- **GPU allocation (2026-12-27, user):**
  - **GPU 1** (`amdgpu://1` / `rdna://1` / PCI `0000:4c:00.0`, DRM `card0`;
    "Card1") is the primary compute card and is dedicated to the **primary LLM
    (Qwen4)**, constrained to that card; agent LLM development uses
    `tools/gpu-lock`.
  - **GPU 0** (`amdgpu://0` / `rdna://0` / PCI `0000:23:00.0`, DRM `card1`;
    "Card0"/display card) hosts the desktop and **media models** (ASR, TTS,
    speech, etc.) alongside it; media workloads use `--device=amdgpu://0`
    without `gpu-lock` and must not use GPU 1. (Loom/amdgpu index and DRM card
    index are reversed on this host; verify with `tools/gpu-lock status` and
    `~/workspace/gpus.md`.)
  - Historical media validations recorded below (2026-12-25/26) were run on
    GPU 1 before this split; they remain same-card W7900 measurements.
- **2026-12-27 (user direction — overrides ~/workspace-level advice):** the
  per-user systemd `loom-serve-live.service` (source
  `/home/stella/workspace/systemd/loom-serve-live.service`) is **enabled and
  active** on `127.0.0.1:8080` with grants
  `conversation+management+telemetry`, serving the persistent **Gabby** model
  stack with two device groups/pools:
  `/home/stella/workspace/systemd/loom-serve-gabby-devices.json` (`gpu1` ->
  `amdgpu://1`, pool `qwen4` 44 GiB; `gpu0` -> `amdgpu://0`, pool `media`
  16 GiB; `cpu` -> `task`). Deployments
  `/home/stella/workspace/systemd/loom-serve-gabby-*.json`:
  `Qwen/Qwen4-35B-A3B` (`fp8-paged-dflash2`, production 256K context,
  `sources/qwen4-loom/model.json`, `checkpoint_capacity=16`, `session_cache_capacity=8`,
  `prefix_cache_capacity=4`, `cache_target_bytes=1 GiB`, `max_sessions=8`,
  GPU1), Granite Speech 470M (`default`, GPU0), Qwen3-ASR-1.7B (`cold`, GPU0),
  Qwen3-TTS-12Hz-1.7B (`custom`, GPU0). The old manually started POC
  `media-hub` (8787) and POC `loom-serve` (18084) were stopped; the legacy
  `loom-serve-live-deployment.json` Qwen3-Coder-Next deployment is not
  mounted. Machine ledger updated in `~/workspace/loom-serving.md` and
  `~/workspace/live.md`.
- While `loom-serve-live.service` is running it owns GPU 1 (Qwen4 stays
  resident; `tools/gpu-lock status` will show GPU 1 in use). Ad-hoc GPU 1
  development/benchmarks must coordinate or stop the service and use
  `tools/gpu-lock`; media models stay on GPU 0 without `gpu-lock`.
- `amdgpu.runpm=0`, 90 GiB GTT/TTM limits, and 204 W power caps remain as
  documented in `~/workspace/gpus.md`.

## Local audio device

Early media-hub development uses a CORSAIR VOID WIRELESS v2 headset (dongle
`1b1c:2a08` = ALSA card 5 and the PipeWire default sink/source; charging USB
`1b1c:2a09` is HID-only). LED/button meanings, Linux notes, and the local
HeadsetControl helper are documented in
[`docs/devices/corsair-void-wireless-v2.md`](devices/corsair-void-wireless-v2.md).

## Beads workflow (workspace tracker)

- Canonical tracker: `/home/stella/media-hub-ws/.beads` (prefix `sw`),
  independent from the machine workspace tracker (`~/workspace/.beads`).
  Never initialize trackers inside `sources/*`.
- Use `.venv/bin/sw-agent beads ...` (canonical selection and actor) or
  `BEADS_DIR=/home/stella/media-hub-ws/.beads RUST_LOG=error programs/br/bin/br ...`.
- Workflow: `br ready --json --brief`; atomic claim `br update <id> --claim --actor "<name>"`;
  record progress in comments; express ordering with `br dep add <child> <parent>`;
  verify with `br dep cycles`; close with `br close <id> --reason "..."`.
- Named team roster is in `workspace.toml` (`lead`, `ada`, `grace`, `lin`, `it`).
  We are single-threaded (lead) until coding work begins.
- `issues.jsonl` and `.beads/` metadata are tracked in the workspace root repo;
  SQLite/WAL/lock files are ignored. Do not hand-edit `issues.jsonl`.

### Beads viewer (web)

- **http://localhost:9001** — read-only beads_viewer dashboard for this
  workspace's `.beads/` (`media-hub-beads-viewer.service`, enabled for user
  `stella`; script `tools/beads-viewer-serve.sh`; static bundle in ignored
  `scratch/beads-pages`).
- Implemented like the machine-level viewer on port 9000 (`~/workspace`),
  using the same `~/.local/bin/bv` binary. `bv --preview-pages` binds the first
  free port from 9000 upward, so with the 9000 service running it binds 9001.
- Manage with `systemctl --user status|restart media-hub-beads-viewer.service`.

## Archived ASR checkpoints (media-hub wave 1)

- `Qwen/Qwen3-ASR-1.7B` revision `7278e1e70fe206f11671096ffdd38061171dd6e5`
  (12 files, 4,703,114,308 bytes, Apache-2.0) archived read-only at
  `/archive/checkpoints/huggingface/Qwen/Qwen3-ASR-1.7B/7278e1e70fe206f11671096ffdd38061171dd6e5/`
  on 2026-12-24; manifest record
  `huggingface/Qwen/Qwen3-ASR-1.7B@7278e1e70fe206f11671096ffdd38061171dd6e5`,
  checksums `Qwen__Qwen3-ASR-1.7B__7278e1e7.sha256`; verified local NVMe copy
  at `checkpoints/huggingface/Qwen/Qwen3-ASR-1.7B/7278e1e70fe206f11671096ffdd38061171dd6e5/`
  (workspace-local `checkpoints/` is gitignored; weights never checked in).
- Tokenizer asset for the Loom `huggingface-json` loader is sourced from
  `Qwen/Qwen3-ASR-1.7B-hf` revision
  `bcd2b5b7f32b480ab5790554cfa8347f246a14f3` (`tokenizer.json`, sha256
  `fe1fad59be22a41ee293363fcf95fdedbc7c93f3b49270b1d2e18bd1399a7a05`).
- `ibm-granite/granite-speech-5.0-470m-turboctc` revision
  `b8e0718e5b6d70b2e079add8a07c7689c95b89f1` (14 files, 949,344,542 bytes,
  Apache-2.0, 2026-10-21 multilingual 7-language release; `model.safetensors`
  sha256 `5b569c3744c42a9172ac976881539926b66176d03fbaaa3c51b5d2960067f6fc`,
  `tokenizer.json` sha256
  `a1c3ca763ce0690faf0df3456365358547acfdf766122c9e4a69be8e8708042e`)
  archived read-only at
  `/archive/checkpoints/huggingface/ibm-granite/granite-speech-5.0-470m-turboctc/b8e0718e5b6d70b2e079add8a07c7689c95b89f1/`
  on 2026-12-25; manifest record
  `huggingface/ibm-granite/granite-speech-5.0-470m-turboctc@b8e0718e5b6d70b2e079add8a07c7689c95b89f1`,
  checksums `ibm-granite__granite-speech-5.0-470m-turboctc__b8e0718e.sha256`;
  verified local NVMe copy at
  `checkpoints/huggingface/ibm-granite/granite-speech-5.0-470m-turboctc/b8e0718e5b6d70b2e079add8a07c7689c95b89f1/`.
  Package: `sources/granite-speech-loom` (`stellarmuppet/granite-speech-loom`
  `main` @ `47fed02`).

## Archived Qwen4 checkpoints (primary LLM port, sw-3g9)

Verified 2026-12-27 against the Qwen4 preview `fp8-paged-dflash2`
`model.json.lock` (36 files, 83,827,704,570 bytes; SHA-256 checked before and
after staging) and archived read-only under `/archive` (manifest records +
per-file checksums `Qwen__Qwen4-35B-A3B__c93e56b8.sha256`,
`Qwen__Qwen4-35B-A3B-FP8__96ea0a85.sha256`,
`RadixArk__Qwen4-35B-A3B-Dflash2__162f0a55.sha256`):

- `Qwen/Qwen4-35B-A3B` @ `c93e56b88723044caa5fb44d752795e41f7a0cc8`
  (Apache-2.0; package-required BF16 subset: shards `model-00001`–`model-00011`
  + `tokenizer-compat/tokenizer.json`, 12 files, 42,072,048,010 bytes;
  package's PLE shard `@checkpoint/model-00011` is stored at top level in the
  archive, locally under `ple/`):
  `/archive/checkpoints/huggingface/Qwen/Qwen4-35B-A3B/c93e56b88723044caa5fb44d752795e41f7a0cc8/`
- `Qwen/Qwen4-35B-A3B-FP8` @ `96ea0a8503cae69ab63ba4710bce595e50d2998e`
  (Apache-2.0; native E4M3FN 128×128 block-scaled FP8 with F32 scales, 23
  shards `model-00011`–`model-00033`, 40,965,330,208 bytes):
  `/archive/checkpoints/huggingface/Qwen/Qwen4-35B-A3B-FP8/96ea0a8503cae69ab63ba4710bce595e50d2998e/`
- `RadixArk/Qwen4-35B-A3B-Dflash2` @ `162f0a55c9d0649a91eaf7d4514df15f6c5c95c8`
  (Apache-2.0; `model.safetensors` draft, 790,326,352 bytes):
  `/archive/checkpoints/huggingface/RadixArk/Qwen4-35B-A3B-Dflash2/162f0a55c9d0649a91eaf7d4514df15f6c5c95c8/`
- Reference Loom preview package documents/programs (materialized from
  `ROCm/hrx-loom-library` `users/benvanik/qwen-sparse-preview` @
  `3ba5ed1d`; original fetch env `hrx-system` @ `f04968a93c`, `hrx-library` @
  `bb410fcb`; 114 files, 1,493,483 bytes) archived read-only at
  `/archive/artifacts/qwen4-35b-a3b-loom-preview/3ba5ed1db46998eb75c963b125515dfdd6132a08/`
  (checksums `qwen4-35b-a3b-loom-preview__3ba5ed1d.sha256`). Local fetched
  package (weights + package) remains at
  `/home/stella/workspace/models/qwen4-35b-a3b/fp8-paged-dflash2/`.
  Package: `sources/qwen4-loom` (`stellarmuppet/qwen4-loom` `main` @
  `afe6d29` scaffold); goal prompt
  `sources/media-hub/docs/goals/qwen4-port.md`.

## Streaming audio back-plane (sw-aw7, ADR-0008, 2026-12-27)

- `sw-aw7.3` media-hub streaming role + Tap-to-Start policy landed @
  `4732e73`: `[models.roles.asr_stream]` `loom.stream.v1` WS client +
  resampler + deterministic policy (`crates/models/src/stream.rs`), web
  Tap-to-Start worker (`crates/web/src/streaming.rs`, existing toggle PTT,
  no partial captions/UI options), doctor/status stream role health,
  tests + GPU 0 live smoke (Moonshine tap_done final Granite transcript
  ~2.43 s; fixture auto `fallback_timeout` commit at 733 ms with 19
  activity / 19 observation / 28 transcript events, final Granite transcript
  ~0.75 s). `sw-aw7.5` Granite half-streaming @ `51f683a` (GPU0 commit-final
  ~17.1 ms vs cold ~38.7 ms for 20 s; CPU ~1.72 s vs ~4.40 s; 10.24 s block
  non-causality limit) and `sw-aw7.6` Qwen3-ASR half-streaming @ `508c5b7`
  (GPU0 paced commit-final 51.2/235.5/395.7 ms for 2/8/20 s; CPU performance
  sweeps descoped per user direction; recommendation Granite fast English
  default/fallback, Qwen multilingual/quality default/fidelity fallback).
  Host follow-up `loom-serve-voice@7591e62` adds C++ importer for `.cxx`
  cards (Granite `streaming` WS verified ~117 ms exact transcript) and fixes
  cancel/error row retirement. Findings/questions for `.4` in
  `sources/media-hub/docs/design/streaming-audio.md`.

User decision 2026-12-27: media-hub is in streaming-audio territory; prior
guidance avoiding streaming audio / independent wire work is obsolete
(ADR-0008 amends D4/D11/D15). Reference server repo
`sources/loom-serve-voice` (`stellarmuppet/loom-serve-voice`, bootstrap
`e8cf284`) follows upstream `hrx-system` conventions (Apache-2.0 WITH LLVM
exceptions, SPDX headers, Bazel 9 + `rules_cc` 0.2.26, clang-format,
editorconfig, Bazel test scaffold/`scripts/ci.sh`) and states in its README
that it is expected to be subsumed by upstream `loom-serve`. Candidate
`loom.stream.v1` is documented in repo `docs/protocol.md` and aligned with
Loom native continuing recognition stream semantics (`docs/upstream-alignment.md`);
the plan/task map is `sources/media-hub/docs/design/streaming-audio.md` (epic
`sw-aw7`). First backend: existing `hrx-library` Moonshine Streaming Tiny
package (MIT); Granite Speech 470M and Qwen3-ASR-1.7B need half-streaming
modes (`sw-aw7.5`/`.6`). Media/streaming models use GPU 0 (`amdgpu://0`, no
`gpu-lock`); GPU 1/qwen4-loom remain Qwen4-only.

## Archived TTS checkpoints (media-hub Qwen3-TTS-12Hz port, sw-tts-nlt.1)

- Archived read-only 2026-12-25 under `/archive/checkpoints/huggingface/Qwen/`
  with per-file checksums in `/archive/manifests/checksums/` and manifest
  records in `/archive/manifests/assets.jsonl` (verified zero write bits):
  - `Qwen/Qwen3-TTS-12Hz-1.7B-CustomVoice` @
    `0c0e3051f131929182e2c023b9537f8b1c68adfe` (checksums
    `Qwen__Qwen3-TTS-12Hz-1.7B-CustomVoice__0c0e3051.sha256`)
  - `Qwen/Qwen3-TTS-12Hz-1.7B-VoiceDesign` @
    `5ecdb67327fd37bb2e042aab12ff7391903235d3` (checksums
    `Qwen__Qwen3-TTS-12Hz-1.7B-VoiceDesign__5ecdb673.sha256`)
  - `Qwen/Qwen3-TTS-12Hz-1.7B-Base` @
    `fd4b254389122332181a7c3db7f27e918eec64e3` (checksums
    `Qwen__Qwen3-TTS-12Hz-1.7B-Base__fd4b2543.sha256`)
  - `Qwen/Qwen3-TTS-12Hz-0.6B-CustomVoice` @
    `85e237c12c027371202489a0ec509ded67b5e4b5` (checksums
    `Qwen__Qwen3-TTS-12Hz-0.6B-CustomVoice__85e237c1.sha256`)
  - `Qwen/Qwen3-TTS-12Hz-0.6B-Base` @
    `5d83992436eae1d760afd27aff78a71d676296fc` (checksums
    `Qwen__Qwen3-TTS-12Hz-0.6B-Base__5d839924.sha256`)
  - `Qwen/Qwen3-TTS-Tokenizer-12Hz` @
    `7dd38ad4e9bad454aae9cd937d0cd577604fe229` (checksums
    `Qwen__Qwen3-TTS-Tokenizer-12Hz__7dd38ad4.sha256`)
  All six repos are Apache-2.0/ungated, sourced from the verified HF cache
  snapshots; weights/tokenizers are never committed to `qwen3-tts-loom`.
  Package: `sources/qwen3-tts-loom` (`stellarmuppet/qwen3-tts-loom`, registered
  in `workspace.toml`); tokenizer asset for the Loom `huggingface-json` loader
  comes from `Qwen/Qwen3-ASR-1.7B-hf` @
  `bcd2b5b7f32b480ab5790554cfa8347f246a14f3` (`tokenizer.json`, sha256
  `fe1fad59be22a41ee293363fcf95fdedbc7c93f3b49270b1d2e18bd1399a7a05`).
  Verification helper: `sources/qwen3-tts-loom/tools/verify_checkpoint.py`.

## Archived NemoChonk checkpoint (new port, 2026-12-28)

- Archived read-only 2026-12-28 under
  `/archive/checkpoints/huggingface/mistralai/NemoChonk-Nano-95B-A7B-Preview/001e8a39c5a0559a4da5683056bcc5547f0a2a18/`
  (10 files, 63,329,304,222 bytes, `other` — Mistral 5 Ecosystem Open-Weight
  License, see `LICENSE.md`); manifest record
  `huggingface/mistralai/NemoChonk-Nano-95B-A7B-Preview@001e8a39c5a0559a4da5683056bcc5547f0a2a18`,
  checksums `mistralai__NemoChonk-Nano-95B-A7B-Preview__001e8a39.sha256`.
  Verified with `hf cache verify --fail-on-missing-files --fail-on-extra-files`
  (10 checked), staged SHA-256/git-blob comparison against publisher metadata,
  and `sha256sum -c`; zero write bits after promotion. HF cache snapshot
  `models--mistralai--NemoChonk-Nano-95B-A7B-Preview/snapshots/001e8a39c5a0559a4da5683056bcc5547f0a2a18`
  (with `refs/main` pinned). Publisher-original native MXFP4 Mistral 5 Nano
  (NemoChonk) 95B-A7B Preview checkpoint: 4 consolidated safetensors shards
  (U8 packed weights + F32 qscales; 95.2B total / 6.7B active, 1M context,
  text+image), `params.json`, `consolidated.safetensors.index.json`,
  `tekken.json`, README/LICENSE. This session's port targets the native
  checkpoint as published.
- Port lane (2026-12-28): epic **`sw-zpf`**, goal prompt
  `docs/goals/nemochonk-port.md`, new owned repo `sources/nemochonk-loom`
  (`stellarmuppet/nemochonk-loom`, public, created 2026-12-28 via `gh`,
  initial commit `f21d649`, cataloged in `workspace.toml`). GPU-only scope (CPU descoped; GPU-agnostic code with gfx11
  specializations isolated); core port targets GPU 1 / "Card1"
  (`amdgpu://1`, single card, `gpu-lock`, 204 W) with native MXFP4 routed
  expert host offload (44.625 GiB bank). Optional tasks `.8` vision / `.9`
  MTP may use card0/GPU0 (`amdgpu://0`, display/media, no `gpu-lock`) if
  feasible, especially the vision tower.
- Optimization recovery (2026-12-28, after the first implementation agent was
  stopped): findings/evidence `docs/analysis/nemochonk-port-review.md`,
  executable goal `docs/goals/nemochonk-optimization.md`, recovery bead
  `sw-zpf.10`. Baseline `0a240a5` achieves only ~4.9 tok/s decode / ~6–9 tok/s
  prefill on GPU 1; dirty stopped-agent experiments are uncommitted and must be
  parked, not built on. Minimum target: ≥25 tok/s decode (≤2K warm), ≥300 tok/s
  1K prefill, ≥20 tok/s 32K decode with parity/memory gates.
- **`loom-serve-live.service` was stopped and disabled by the lead on
  2026-12-28 for the NemoChonk port lane** (GPU 1 VRAM ~0.04 GiB, port 8080
  down; `gabbyd.service` remains active idle). Do not re-enable/start it
  during the lane; restore after by lead/human:
  `ln -sfn /home/stella/workspace/systemd/loom-serve-live.service ~/.config/systemd/user/loom-serve-live.service && systemctl --user daemon-reload && systemctl --user enable --now loom-serve-live.service`.

## Gabby harness (2026-12-28, M7 packaging/CLI/schema runbook/full live smoke landed — all M0–M7 complete)

- Media-hub proper work (including streaming/voice/surface follow-ups) is
  **paused** while we build the dedicated real-time agent harness **Gabby** in
  the fresh owned repo `stellarmuppet/gabby` (`sources/gabby`, skeleton
  `741edc4`, public; Bazel `rules_rust`, unified Rust layout, design snapshot,
  placeholder modules/web/CI; `./scripts/ci.sh` passes `//tests:skeleton_test`).
- Design of record: [`docs/design/gabby.md`](design/gabby.md) (Draft 0.2,
  review clarifications folded in). Goal prompt for kickoff:
  [`docs/goals/gabby.md`](goals/gabby.md). It specifies `utturn`
  utterance-level ASR (Granite fast `quick-asr` + Qwen3-ASR quality
  `quality-asr`) and Qwen3-TTS (`tts`), Qwen4 (`chat`, production 256K context
  on GPU1) via local `loom-serve` named checkpoints/cache hints, persona/
  session storage with schema upgrades/fork/queue plumbing, inner-most
  control-channel codec, event-driven tokio tasks + state machines, public
  protocol/debug web UI, compaction/feedback/TTS actor, and observability.
- Task tracker: epic **`sw-ec0`**, children **`sw-ec0.1`–`.8`** (M0–M7:
  foundation, store, Loom/control codec, utturn/protocol/debug UI shell, turn
  loop/TTS/full UI, barge-in/cancel/switch/fork, 256K compaction, packaging/
  runbook/live smoke).
- **M0 foundation landed** (`sw-ec0.1` closed; `sources/gabby` `ea466e8`,
  pushed `main`): base dependency list confirmed by human (serde/serde_json/
  toml/thiserror/time/clap/tracing/tracing-subscriber/tempfile wired via
  `crate_universe` from_specs + `Cargo.Bazel.lock`/`MODULE.bazel.lock`;
  tokio/rusqlite/reqwest/hyper/etc. approved for later milestones; recorded in
  `sources/gabby/docs/build.md`). Config/home layout (`config.example.toml`
  aliases `chat`/`quick-asr`/`quality-asr`/`tts`, `$GABBY_HOME` default
  `~/.gabby`, 0700 dirs/0600 files, validation), canonical JSONL logger
  (`logs/gabbyd.jsonl` `v:1` schema, correlation ids, append-safe), CLI/daemon
  skeletons (`gabby`/`gabbyd` `--version` 0.1.0, `gabbyd --check`, `gabby
  status [--json]`, M1 stubs exit 3), and pure state-machine trait/harness +
  reference `JobMachine` (`src/core`, `docs/state-machines.md`).
  `./scripts/ci.sh` passes 4/4 tests + version smoke.
- **M1 persona/session store landed** (`sw-ec0.2` closed; `sources/gabby`
  `bb7730b`, pushed `main`): approved `rusqlite` (bundled SQLite), `uuid`,
  `sha2` wired. `src/store` + `src/protocol/records.rs`: in-database schema
  version (`schema_meta`/`schema_migrations`, checksum identity) + migration
  `001_initial_schema`, transactional `gabby db upgrade` with backup and
  `db status`, hard-fail on older/uninitialized/unknown-newer schemas in
  `open_required`/`gabbyd --check` (structured `daemon.schema_invalid`, exit
  2; manual v0 fixture refusal->upgrade->ok verified). Per-persona/session
  layout (`persona.db` WAL/FK, 0700/0600, `system.txt`/`turn_suffix.txt`/
  `history.jsonl`/`log.jsonl`/`history-snapshots`/`history-archive`),
  `HistoryRecord`/`SessionEvent` v1 schemas, immutable snapshots + context
  revisions, compaction history archive, fork-at-any-context-rev +
  `SessionCheckpointHook` fork/rebuild seam, bootstrap from context blob/
  summary, utterances/audio artifacts/immutable transcript revisions with
  selection `context_dirty`, durable `session_queue` coalesce/cancel groups,
  turn records, surfaces, tool_state, feedback cue catalog, crash/restart
  recovery (running turn/transcribing utterance/active queue -> explicit
  interrupted/requeued, idempotent). CLI `gabby persona|session|db ...`
  (`--json`); docs `sources/gabby/docs/store.md`. `./scripts/ci.sh` passes
  7/7 test targets fresh + version smoke.
- **M2 Loom backend + control-channel codec landed** (`sw-ec0.3` closed;
  `sources/gabby` `73ecd9f`, pushed `main`): approved `tokio`, `reqwest`
  (default-features=false json/stream/multipart, local HTTP no TLS),
  `futures-util`, `base64` wired. `src/loom`: object-safe `LoomBackend` port +
  `LoomHttpClient` HTTP/SSE adapter (chat streaming with reasoning/content/
  tool_calls/finish/usage/timings, cancel closes stream and emits Cancelled,
  input_tokens, checkpoint pin/suspend/delete/headers, multipart
  transcription, speech SSE+PCM, health/status), typed `LoomError` mapping,
  `ModelRegistry` alias resolution from config only, `SessionCacheManager`
  with stable `gabby-<session_id>` keys + deterministic last-good checkpoint
  lease/delete + fork/rewind routes + explicit `RebuildingContext` recovery
  events, `CanonicalHistoryRenderer` structured message renderer (system/
  turn/silence/barge-in/compaction/ephemeral TurnSignal+line discipline),
  `SseParser`, and deterministic `FakeLoom` fixture server. `src/control`:
  schema-driven streaming v1 control-channel decoder (no regex; strict
  self-closing elements, attrs, entities, chunk-split tags/entities, fail-closed
  typed errors/poison) + `LINE_DISCIPLINE_V1`. CLI `gabby health` checks all
  aliases via Loom `/v1/status`. `./scripts/ci.sh` passes 11/11 test targets
  fresh + version smoke; live health against persistent `:8080` reports all 4
  aliases/deployments `ready` (service untouched). Docs
  `sources/gabby/docs/{loom,control-channel}.md`.
- **M3 protocol gateway + utturn capture/ASR + debug UI shell landed**
  (`sw-ec0.4` closed; `sources/gabby` `43f9c63`, pushed `main`): approved
  `hyper`/`hyper-util`/`http-body-util`/`tokio-tungstenite`/`bytes` wired.
  Public protocol v1 over HTTP/WS/SSE (default `127.0.0.1:8090`) and Unix
  socket `$GABBY_HOME/run/gabbyd.sock`: hello/attach+SessionView replay/gap,
  persistent session lock + multi-attach observe, persona/session/surface/
  capture/transcript/queue/asr commands with typed request_id results/errors,
  live event broadcast; debug-quality web UI shell embedded in gabbyd using
  only the public protocol (personas/sessions, listen/stop capture + WAV
  upload, transcripts/revisions/quality ASR/select, queue coalesce/cancel,
  live events, raw inspector). `SurfaceBindingMachine` + `CaptureMachine`
  pure state machines with exhaustive edge tests; capture begin/append/commit
  produces atomic PCM16 WAV artifacts, utterance, durable queue entry, and
  auto-starts `quick-asr` (Granite) job; `transcript_quality` starts
  `quality-asr` (Qwen3-ASR) job; `JobMachine` jobs with timeouts/cancel/
  stale-event rejection; immutable revisions + selection context_dirty;
  abort/timeout/disconnect explicit events. `gabbyd` now runs the gateway
  (HTTP + Unix + pid + SIGINT/SIGTERM cleanup) while `--check` preserved.
  `./scripts/ci.sh` passes 13/13 test targets fresh + version smoke. Live
  GPU0 smoke verified gabbyd + espeak WAV upload -> quick Granite transcript
  -> quality Qwen3-ASR revision -> selection on persistent `:8080` (no Qwen4
  call; service untouched active all 4 ready). Docs
  `sources/gabby/docs/protocol-gateway.md`.
- **M4 turn loop + control/tool integration + feedback + TTS actor + context
  commit/extension + full debug UI landed** (`sw-ec0.5` closed;
  `sources/gabby` `47bf48f`, pushed `main`): `SessionMachine` pure FSM
  (`Idle/Preparing/Generating↔ToolPending/ToolRunning/Finalizing/
  ExtendingContext/RebuildingContext/Failed`) with exhaustive state×event
  tests and stale-turn-id rejects; final-outcome validation fail-closed
  (speak/silence/voice/earcon/feedback/close-audio); durable queue consumption
  (auto-start on quick ASR completion/text/select/turn end, head transcript
  readiness, coalesce group at dequeue); ephemeral prompt assembly
  (system.txt/turn_suffix.txt/line discipline/TurnSignal JSON/history/tools/
  current utterance, preserved boundaries, stateless `input_tokens`);
  streaming chat via `LoomBackend` through the inner-most control codec;
  typed tools (`utterance.quality_transcribe` → `quality-asr` job + select,
  `utterance.revise_transcript`, `session.switch` applied after turn,
  `feedback.emit`, `earcon.play`, `turn.finish`) with structured tool error
  results + step cap; feedback cue/earcon catalogs + automatic rate-limited
  progress cues + spoken TTS; independent TTS interaction actor owning `tts`
  SSE PCM synthesis with live-only `playback.*` events overlapping context
  maintenance; canonical turn commit/snapshot excluding ephemeral/control/
  reasoning/tool scratch; caller-side `<context-ack/>` extension request +
  checkpoint pin/delete-old + explicit `RebuildingContext` rebuild fallback +
  pre-commit cache-loss rebuild/one retry; cooperative `turn_cancel`;
  `turn_text`, feedback/settings/context_stats/log_tail commands; full
  debug-quality web UI over public protocol only (turn send/cancel, active
  turn, final response details, WebAudio TTS playback + earcon tones + mute,
  cue display, session voice/turn-signal settings, feedback catalog editor,
  fork/bootstrap/switch, context stats/checkpoint/cache/compaction status,
  log tail, events/raw inspector). `./scripts/ci.sh` passes 15/15 test
  targets fresh + version smoke. Live smoke via `gabbyd` temp home `:18091`
  against persistent `:8080` (service untouched active all 4 ready): espeak
  WAV upload → `quick-asr` → automatic `chat` turn (model called
  `turn.finish` → "Hello! It's lovely to hear your voice.") → automatic
  thinking cue spoken TTS (120960 frames) → response TTS 69120 frames →
  `context.committed` rev 1 (1235 tokens) → extension `<context-ack/>` →
  `checkpoint.pinned` → `turn.completed`; canonical history 318 bytes with
  only transcript + speak text, no markup/ephemeral leakage. Docs
  `sources/gabby/docs/turn-loop.md`.
- **M5 barge-in/cancel/switch/fork landed** (`sw-ec0.6` closed;
  `sources/gabby` `13a1a8b`, pushed `main`): `SessionMachine` adds
  `Cancelling` (cancel from cancellable phases only; typed `NotCancellable`
  rejects from finalizing/extending/rebuilding/barge-in/compacting),
  `BargeInRecording`, and a `Compacting` seam; `turn_cancel` with durable
  `cancel_queued_group` scope, `interrupt` with explicit accepted/partial/
  rejected results + playback interruption, tool-job cancel discarding stale
  results; `barge_in` text/existing-utterance/audio-upload (quick ASR) with
  explicit pre-commit-cancel vs after-commit vs idle race, preserved
  `barge_in` half-turn records, extension/pin/rebuild fallback, cancel-group
  cancellation of pending barge-ins; model + UI `session_switch` pending
  transaction persisted in session metadata, pure surface `Switching` →
  atomic bind/rollback, connection lock move, observer events, explicit
  cancel-before-switch; fork-at-any-context-rev + context-blob/summary
  bootstrap wired through protocol/CLI/UI with instruction overrides and
  independent histories/checkpoints; multi-persona attach/switching; debug UI
  interrupt/barge-in/cancel-group/pending display/auto re-attach. Tests 15/15
  fresh (M5 exhaustive states and 22 turn_gateway tests incl. race/switching/
  fork/bootstrap/multi-persona); live smoke temp `gabbyd` `:18093` against
  persistent `:8080` (service untouched all 4 ready): turn speak "ready" rev1,
  pre-commit barge-in during long-story turn → `barge_in.recorded` rev2, fork
  rev2, switch `mic1` to fork, fork reply "You asked me to say hello again —
  hello!" rev3, bootstrap context_blob rev1; histories `[turn,barge_in]` /
  `[turn,barge_in,turn]` / `[compaction]`. Docs
  `sources/gabby/docs/barge-in-switching.md`.
- **M6 compaction + 256K token budgeting landed** (`sw-ec0.7` closed;
  `sources/gabby` `17510d4`, pushed `main`): pure `evaluate_budget` against
  exact Loom `input_tokens` (defaults soft 80% 209,715 / hard 90% 235,929 +
  output headroom 32,768 configurable); before-turn/after-commit
  `context.budget` events/logs; soft-threshold cooperative compaction after
  turn commit overlapping TTS playback; hard-budget forced compaction blocking
  before turn then retrying the same turn against the compacted blob; admin/
  test `context_compact {mode}` trigger; compaction model turn with separate
  ephemeral instruction + typed `compaction.commit` summary tool; candidate
  `<context-ack/>` verification before commit; atomic archive
  (`history-archive/<old_rev>.jsonl`), immutable snapshot, single `compaction`
  context blob replacing history with `system.txt`/`turn_suffix.txt`
  unchanged; checkpoint pin + `RebuildingContext` rebuild fallback with
  explicit `cache_rebuilt`/`cache_error`; non-cancellable/not-bargable
  `Compacting` with queued utterances waiting/coalesce/cancel-group, pending
  barge-in recorded after commit; cumulative compaction stats/events,
  `SessionView.compaction`, `ContextStats` thresholds/headroom/stats, UI mode
  selector/trigger/status. Tests 15/15; live smoke temp `gabbyd` `:18095`
  against persistent `:8080` (service untouched all 4 ready): turns rev1/rev2,
  admin forced compaction rev3 post_tokens 1223 archive
  `history-archive/2.jsonl` summary preserved green tea/seven, follow-up
  correct answer rev4; instructions identical. Docs
  `sources/gabby/docs/compaction-budgeting.md`. Next: `sw-ec0.8` (M7).
- **M7 packaging/CLI/schema runbook/full live smoke landed** (`sw-ec0.8`
  closed; `sources/gabby` `a151115`, pushed `main`): `packaging/gabbyd.service`
  + `scripts/install.sh` installed/enabled/started user service
  `~/.config/systemd/user/gabbyd.service` (active, `127.0.0.1:8090`,
  `GABBY_HOME=~/.gabby`, config preserved/seeded from example, ExecStartPre
  `gabbyd --check`; only Gabby paths, never touches `loom-serve-live.service`
  or `~/workspace` configs). `store::open_persona_readonly` +
  `gabby status/log --follow/watch/queue/compaction` JSON diagnostics without
  mutating live daemon active turns; schema upgrade runbook
  `docs/schema-upgrade.md` + `schema_upgrade_test` exercising real built
  binaries on v0/v99 fixtures (hard-fail exit 2 + `daemon.schema_invalid`,
  backup/transactional/idempotent upgrade, newer-schema refusal, read-only
  inspection safety); sanitized control markup from error events;
  persona-scoped Loom session/checkpoint keys (`gabby-<persona>--<session>`)
  fixing cross-persona collisions; extension ack requests include line
  discipline + reworded prompt for reliable Qwen4 `<context-ack/>`; CLI/UI
  docs `docs/operations.md`. Full live E2E smoke through the running service
  (loom untouched active all 4 ready): espeak WAV upload → quick Granite ASR +
  quality Qwen3-ASR revision selected before commit → automatic Qwen4 turn
  with automatic thinking cue spoken via TTS, `turn.finish` tool,
  `response.final` "Got it — green tea is your favorite drink!" voice `ryan`,
  context commit 7 ms after final, response TTS playback overlap, clean
  extension ack/checkpoint pin, corrected quality transcript in history;
  pre-commit barge-in rev2 recorded; fork/switch + memory turn "Your favorite
  drink is green tea."; admin forced compaction rev4 (post 1230 tokens,
  summary 169 bytes, archive `history-archive/3.jsonl`, cache ok) + follow-up
  correct answer; `systemctl --user restart gabbyd.service` rehydrated session
  history/checkpoint and answered "Ok!"; CLI read-only show/watch/compaction;
  service RSS ~20.9 MB / 65 threads; `./scripts/ci.sh` 16/16 tests + version
  smoke. Live evidence recorded in `docs/operations.md` and bead `sw-ec0.8`.
  **Gabby epics M0–M7 complete in `sources/gabby@a151115`; user service
  active/enabled on `127.0.0.1:8090`; persistent Loom stack untouched active
  all 4 ready; root docs/beads updated.**

- Starter media-hub agent-integration beads remain closed as superseded by
  Gabby: `sw-fr2.6`, `sw-3g9.8`, `sw-gra.13`. Existing media-hub epics/tasks
  remain open but paused.
- Persistent model serving for Gabby is described in "Machine / GPU
  allocation" above (`loom-serve-live.service` on `:8080`, Qwen4 256K on GPU1
  + Granite/Qwen3-ASR/Qwen3-TTS on GPU0). `sources/gabby` is registered in
  `workspace.toml`; `qwen4-loom` production card is `bf96191` (`docs/setup.md`
  repository table).
- Observability: `systemctl --user status loom-serve-live.service`; Loom
  `/v1/status`, `/v1/models`, `/logz`; Gabby will keep canonical structured
  logs in `$GABBY_HOME/logs/gabbyd.jsonl` (default `~/.gabby`, design §4.2).

## Asset / dataset archiving policy

Follow the machine-level policy in `~/workspace/AGENTS.md` and `/archive/README.md`:

- `/archive/datasets/<source>/<owner>/<repo>/<revision>/` — versioned datasets.
- `/archive/checkpoints/...`, `/archive/artifacts/...` — checkpoints and
  expensive derived artifacts; `/archive/staging/` for in-progress copies.
- Stage in `/archive/staging/`, verify (SHA-256 / publisher checks),
  promote to the versioned directory, `chmod -R a-w <path>` and verify no write
  bits remain, append a record to `/archive/manifests/assets.jsonl` (schema in
  `/archive/manifests/README.md`), and write optional checksums under
  `/archive/manifests/checksums/`.
- Final directories are immutable and self-contained (no symlinks pointing
  outside `/archive`). Keep publisher-original files. `/archive` is `nofail` and
  not a live-serving source; copy verified assets to workspace/cache before use.
- Record archived assets used by our workflow in the workspace provenance docs
  (e.g. `docs/setup.md` or a future `docs/models.md`).

## Workspace-root Git

Root metadata (`.beads/`, `workspace.toml`, `AGENTS.md`, `README.md`, `docs/`,
`skills/`, `tools/`) is tracked in `stellarmuppet/media-hub-ws` and committed /
pushed when setup changes. Untracked local outputs (`build/`, `cache/`,
`programs/`, `.tmp/`, `scratch/`, `.venv/`, `sources/*`) are not committed.
