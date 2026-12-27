# GPU allocation and GPU 1 lock (`tools/gpu-lock`)

`media-hub-ws` has two Radeon PRO W7900 cards. Since 2026-12-27 (user
direction) they have fixed roles:

| role | Loom/amdgpu URI | PCI | DRM card | locked? |
| --- | --- | --- | --- | --- |
| **GPU 1 — primary LLM compute** ("Card1") | `amdgpu://1` / `rdna://1` | `0000:4c:00.0` | `card0` | **yes — `tools/gpu-lock`** |
| **GPU 0 — display + media models** ("Card0") | `amdgpu://0` / `rdna://0` | `0000:23:00.0` | `card1` | no |

**Numbering trap:** the amdgpu/Loom device index and the Linux DRM card index
are reversed on this host (`amdgpu://1` is DRM `card0`; `amdgpu://0` is DRM
`card1`). Verify with `tools/gpu-lock status` and `~/workspace/gpus.md`.

**Workspace rules:**

- **Primary LLM (Qwen4) is dedicated to GPU 1.** Run all LLM serving,
  development, tests, and benchmarks with `--device=amdgpu://1` (single-card
  only — do not span both cards). Every agent activity that touches GPU 1 for
  functional or performance work MUST run under
  `tools/gpu-lock run ... -- <command>`. `tools/` is on `PATH`, so `gpu-lock`
  works directly.
- **Media models (ASR, TTS, speech, etc.) run on GPU 0** (`amdgpu://0`,
  display card) alongside the desktop; they do **not** take `gpu-lock` and
  must not be placed on GPU 1. `gpu-lock` preflight ignores explicit
  `--device=amdgpu://0` / `rdna://0` Loom processes (reported separately as
  media processes, not GPU 1 blockers).
- CPU-only work (`--device=task`, compiles, docs) does not take the lock.
- Keep the host's 204 W per-card power cap and kernel parameters unchanged;
  restore anything you change. `amdgpu.runpm=0` remains required.

## Commands

```sh
# What is holding GPU 1, and are GPU 1 (LLM) / GPU 0 (display/media) idle?
tools/gpu-lock status          # human summary of lock + GPU1/GPU0 sysfs + idle check
tools/gpu-lock status --json   # machine-readable (holder, gpu, media_gpu, processes)
tools/gpu-lock preflight       # exit 0 if GPU 1 looks idle, exit 4 otherwise

# Run a GPU 1 (primary LLM) command holding the exclusive lock
# (auto-released on exit/crash/kill -9):
gpu-lock run --owner <agent> --bead <bead-id> --mode functional|benchmark \
  [--purpose "text"] [--timeout SECONDS] [--allow-busy] -- <command> [args...]
```

- `--owner` — agent name/profile or `human` (defaults to `$SW_AGENT`, then `$USER`).
- `--bead` — tracker id for audit (e.g. `sw-q4.1`).
- `--mode functional` (default) — unit tests, smoke/boundary, serving checks.
  Warns if GPU 1 looks busy but proceeds after acquiring the lock.
- `--mode benchmark` — timing/TTFA/RTF/throughput/kernel-benchmark sweeps. Runs
  a preflight check and **refuses** (exit 4) unless GPU 1 looks idle
  (VRAM used ≤ 512 MiB, `gpu_busy_percent` ≤ 10%, no other GPU 1 Loom
  processes); `--allow-busy` overrides with a warning.
- `--timeout` — seconds to wait for the lock (default 1800 = 30 min; `0` =
  fail immediately; `<0` = wait forever). While waiting it prints the current
  holder and remaining timeout to stderr; once the holder releases, the waiter
  acquires the lock and runs.
- `--purpose` — short free-text reason shown in `status`.

Exit codes for `run`: the wrapped command's own exit code is propagated on
success; `2` usage/exec failure; `3` lock wait timeout; `4` preflight refused
(GPU not idle in benchmark mode).

## Why it is unlock-proof

`gpu-lock run` takes an exclusive `flock(2)` on
`/home/stella/media-hub-ws/.locks/gpu1.lock`, writes holder metadata, and
`exec()`s the command with the lock fd inherited (`FD_CLOEXEC` cleared). The
kernel holds the lock for as long as the command (or an inheriting descendant)
keeps that fd open:

- normal exit → fd closes → lock released;
- crash or SIGTERM/SIGINT → fd closes → lock released;
- `kill -9` / OOM kill → kernel closes fds → lock released.

There is **no release command** to forget and **no stale lock file** that can
block future runs. The lock file itself is never deleted; metadata remains as
`last holder` for `status` until the next holder overwrites it. Do not delete
the lock file or point `MEDIA_HUB_GPU_LOCK` elsewhere (test-only override).

## Usage patterns

Wrap the **entire** GPU 1 segment — server start, wait-for-ready, tests/bench,
and server shutdown — in one `gpu-lock run ... -- bash -c '...'` (or a script),
not just the server start. A foreground `loom-serve` also works: the lock is
held until the server process exits.

```sh
# Primary LLM (GPU 1, Qwen4) functional/benchmark work: under gpu-lock,
# command constrained to amdgpu://1.
gpu-lock run --owner port-llm --bead <id> --mode benchmark -- bash -eu -o pipefail -c '
  BIN=/home/stella/workspace/venvs/hrx-serve/bin
  "$BIN/loom-serve" --device=amdgpu://1 --pool_backing=elastic \
    --memory_bytes=<N>gib --model=model.json --preset=<preset> \
    --listen=127.0.0.1:18100 > .tmp/serve.log 2>&1 &
  srv=$!
  trap '"'"'kill "$srv" 2>/dev/null || true; wait "$srv" 2>/dev/null || true'"'"' EXIT
  python3 test/smoke_<kind>.py --url http://127.0.0.1:18100
'
```

```sh
# Media models (ASR/TTS/speech, GPU 0 display card): plain command, no lock.
# Use a unique port per model and keep VRAM modest alongside the desktop.
loom-serve --device=amdgpu://0 --pool_backing=elastic --memory_bytes=<N>gib \
  --model=model.json --preset=<preset> --listen=127.0.0.1:18084
```

Notes:
- **Do not background `gpu-lock` itself** and walk away leaving an orphaned
  child; keep the wrapped lifecycle as the unit of work.
- **Never span both cards for the LLM**: primary LLM commands under `gpu-lock`
  must select `--device=amdgpu://1` only (no two-device groups / `--devices`
  machine files that include GPU 0).
- Media models on GPU 0 share the display card with KDE/browser/desktop; a
  running media `loom-serve --device=amdgpu://0` is expected and does not block
  GPU 1 preflight. Media timing on the display card has desktop noise; record
  that caveat in validation notes (media workloads do not use `gpu-lock`).
- **CPU-only work does not take the GPU lock**: compiling kernels, CPU unit
  tests (`--device=task`), CPU serving (`loom-serve --device=task`), docs, and
  preprocessing should run outside `gpu-lock`. Preflight ignores
  `--device=task`/`--no-gpu` processes and explicit GPU 0 media processes.
- Do not run media `loom-serve` on GPU 1 or the primary LLM on GPU 0.
- CPU and media GPU test servers may still conflict on fixed ports
  (`18080`/`18082`); use unique listen ports per agent/lifecycle.
- The lock is advisory among cooperating agents. It cannot stop unmanaged
  GPU users (desktop/browser/other sessions). `gpu-lock status`/`preflight`
  surfaces GPU 1 VRAM/busy state plus GPU 0 display/media state and Loom
  processes; benchmarks must not run while anything else loads GPU 1. Before
  any GPU work read and acknowledge the workspace MOTD (`sw-agent motd` /
  `sw-agent motd ack HASH`).
- Record in `docs/porting-notes.md`/bead evidence that the run used
  `gpu-lock` (owner, mode, wait time if any) and whether the preflight was
  clean.

## What `status` shows

- lock state (`held` with owner/bead/mode/pid/acquire time/command, or `free`
  with last holder);
- **gpu1** (primary LLM compute): DRM card, PCI id, VRAM used/total,
  `gpu_busy_percent`, power cap (W), temperature;
- **gpu0** (display/media, not locked): DRM card, PCI id, VRAM used/total,
  busy, power cap, temperature;
- media processes explicitly targeting GPU 0 (informational, not blockers);
- idle verdict for GPU 1 with reasons (VRAM/busy/GPU 1 Loom processes).
