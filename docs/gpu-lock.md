# GPU 1 exclusive lock (`tools/gpu-lock`)

`media-hub-ws` has one compute GPU: **GPU 1** (`amdgpu://1` / `rdna://1`, PCI
`0000:4c:00.0`, DRM `card0`). GPU 0 is the display card and must never be used
for compute. Several agents share this host, and both functional tests and
performance numbers need exclusive GPU 1 access (VRAM, 204 W power budget,
timing noise, and test-server ports).

**Workspace rule:** every agent activity that touches GPU 1 for functional or
performance work MUST run under `tools/gpu-lock run ... -- <command>`.
`tools/` is on `PATH` in this workspace, so `gpu-lock` works directly.

## Commands

```sh
# What is holding GPU 1 and is it idle?
tools/gpu-lock status          # human summary of lock + GPU1 sysfs + idle check
tools/gpu-lock status --json   # machine-readable (holder metadata, VRAM, busy, other procs)
tools/gpu-lock preflight       # exit 0 if GPU1 looks idle, exit 4 otherwise

# Run a GPU command holding the exclusive lock (auto-released on exit/kill):
gpu-lock run --owner <agent> --bead <bead-id> --mode functional|benchmark \
  [--purpose "text"] [--timeout SECONDS] [--allow-busy] -- <command> [args...]
```

- `--owner` — agent name/profile or `human` (defaults to `$SW_AGENT`, then `$USER`).
- `--bead` — tracker id for audit (e.g. `sw-gra.6`, `sw-tts-nlt.1`).
- `--mode functional` (default) — unit tests, smoke/boundary, serving/transcription
  checks. Warns if GPU 1 looks busy but proceeds after acquiring the lock.
- `--mode benchmark` — timing/TTFA/RTF/throughput/kernel-benchmark sweeps. Runs
  a preflight check and **refuses** (exit 4) unless GPU 1 looks idle
  (VRAM used ≤ 512 MiB, `gpu_busy_percent` ≤ 10%, no other Loom GPU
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

## Usage pattern: wrap the whole lifecycle

Wrap the **entire** GPU segment — server start, wait-for-ready, tests/bench,
and server shutdown — in one `gpu-lock run ... -- bash -c '...'` (or a script),
not just the server start. A foreground `loom-serve` also works: the lock is
held until the server process exits.

```sh
# Functional kernel/unit checks
gpu-lock run --owner port2 --bead sw-gra.6 --mode functional -- \
  python3 test/run_loom_unit.py \
    --loom-bin-dir=/home/stella/workspace/venvs/hrx-serve/bin \
    --device=amdgpu://1

# Full server + smoke + boundary + bench in one lock
gpu-lock run --owner port2 --bead sw-gra.6 --mode benchmark -- bash -eu -o pipefail -c '
  cd /home/stella/media-hub-ws/sources/granite-speech-loom
  BIN=/home/stella/workspace/venvs/hrx-serve/bin
  mkdir -p .tmp
  "$BIN/loom-serve" --device=amdgpu://1 --pool_backing=elastic \
    --memory_bytes=8gib --workers=8 --model=model.json --preset=default \
    --listen=127.0.0.1:18080 > .tmp/serve.log 2>&1 &
  srv=$!
  trap '"'"'kill "$srv" 2>/dev/null || true; wait "$srv" 2>/dev/null || true'"'"' EXIT
  # wait for /v1/status registration=ready + parameters.primary.phase=ready
  python3 test/smoke_asr.py --url http://127.0.0.1:18080
  python3 test/asr_boundary.py --url http://127.0.0.1:18080
  python3 test/bench_asr.py --url http://127.0.0.1:18080 \
    --manifest test/bench_cases.json --warm-repeats 5 --json-out .tmp/bench.json
'
```

Notes:
- **Do not background `gpu-lock` itself** and walk away leaving an orphaned
  child; keep the wrapped lifecycle as the unit of work.
- **CPU-only work does not take the GPU lock**: compiling kernels, CPU unit
  tests (`--device=task`), CPU serving (`loom-serve --device=task`), docs, and
  preprocessing should run outside `gpu-lock` so the two agents can overlap
  CPU work. Preflight ignores `--device=task`/`--no-gpu` processes.
- CPU and GPU test servers may still conflict on fixed ports (`18080`/`18082`)
  when run concurrently. Use unique listen ports per agent/lifecycle (or keep
  server lifetimes inside the lock) so ports never collide.
- The lock is advisory among cooperating agents. It cannot stop unmanaged
  GPU users (desktop/browser/other sessions). `gpu-lock status`/`preflight`
  surfaces GPU 1 VRAM/busy state and other Loom GPU processes; benchmarks
  must not run while anything else loads the GPU. Before any GPU work read and
  acknowledge the workspace MOTD (`sw-agent motd` / `sw-agent motd ack HASH`).
- Keep the host's 204 W power cap and kernel parameters unchanged; restore
  anything you change. Never use GPU 0 for compute.
- Record in `docs/porting-notes.md`/bead evidence that the run used
  `gpu-lock` (owner, mode, wait time if any) and whether the preflight was
  clean.

## What `status` shows

- lock state (`held` with owner/bead/mode/pid/acquire time/command, or `free`
  with last holder);
- GPU 1 DRM card, PCI id, VRAM used/total, `gpu_busy_percent`, power cap (W),
  temperature;
- idle verdict with reasons (VRAM/busy/other Loom GPU processes).
