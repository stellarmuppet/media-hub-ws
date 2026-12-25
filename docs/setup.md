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
| `media-hub` | `https://github.com/stellarmuppet/media-hub.git` | `main` @ `1aea269` | New software repository (private initially) owned by `stellarmuppet/media-hub`: design docs + v0 implementation (Rust workspace: M0 foundations, M1 audio plane; M2–M6 in progress). |
| `qwen3-coder-next` | `https://github.com/stellarmuppet/qwen3-coder-next.git` | `main` @ `225f4e2` | Reference: the last model ported on this system (Loom/HRX model package with direct-C++ programs, motifs, service ABI, tests, porting + C++ authoring notes). Read-only reference for the media-hub model-implementation guide; has an additional remote branch `origin/live`. |
| `qwen3-asr-loom` | `https://github.com/stellarmuppet/qwen3-asr-loom.git` | `main` @ `af9ede7` | Wave-1 ASR ladder port + optimization pass: `Qwen/Qwen3-ASR-1.7B` Loom recognition package validated on gfx11 (`amdgpu://1`) and CPU (`task`/`x86:avx2`); `x86:scalar` blocked by compiler gap LOWERING/034 (accepted by human 2026-12-25; no scalar path needed). Baseline code `76865c2`, benchmarks/Vulkan `44356f3`; optimization pass `52d2475` (WMMA tiled projections/conv, GEMV decode, flash decode attention, vectorized norms, parallel argmax) + docs/benchmarks `af9ede7` now meets W7900 2/8/20 s TTFS targets (`49.4/232.2/423.6 ms` p50) with unchanged WER; GPU/CPU/Vulkan validation under `gpu-lock`. See package `docs/porting-notes.md`/`README.md`. |
| `granite-speech-loom` | `https://github.com/stellarmuppet/granite-speech-loom.git` | `main` @ `ab7c2ae` | Wave-2 fast/small ASR companion port (`sw-gra.6`): `ibm-granite/granite-speech-5.0-470m-turboctc` (multilingual 7 languages, Apache-2.0, CTC non-autoregressive) Loom recognition package. Scaffold repo (LICENSE/NOTICE/README/porting-notes) created + pushed 2026-12-25; implementation in progress; goal prompt `sources/media-hub/docs/goals/granite-speech-470m-port.md`. |
| `qwen3-tts-loom` | `https://github.com/stellarmuppet/qwen3-tts-loom.git` | `main` @ `1801ebd` | TTS provider ladder first port (`sw-tts-nlt.1`, D19): Qwen3-TTS-12Hz family (0.6B/1.7B; Base clone, CustomVoice, VoiceDesign; Apache-2.0; speech ABI 2) Loom speech package. Scaffold repo (LICENSE/NOTICE/README/porting-notes) created + pushed 2026-12-25; implementation in progress; goal prompt `sources/media-hub/docs/goals/qwen3-tts-port.md`. |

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
- **GPU 1** (`amdgpu://1` / `rdna://1` / PCI `0000:4c:00.0`, DRM `card0`) is the
  primary compute GPU and is dedicated to `media-hub-ws` development.
- **GPU 0** (`0000:23:00.0`, DRM `card1`) is the display GPU; do not use it for
  compute.
- On 2026-12-24 the global `loom-serve-live.service` (port 8080, served from
  `~/workspace`) was **stopped and disabled** for user `stella` to release GPU 1
  (VRAM usage dropped to ~45 MB). Do not re-enable it from this workspace;
  final deployment arrangement belongs to the machine-level agent.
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
