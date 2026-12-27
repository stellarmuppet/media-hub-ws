## 2026-12-27 — GPU allocation split: GPU 1 = primary LLM (gpu-lock), GPU 0 = display + media

- **GPU 1** (`amdgpu://1` / `rdna://1`, PCI `0000:4c:00.0`, DRM `card0`, "Card1")
  is the primary compute card, dedicated to the **primary LLM (Qwen4)**. Keep
  LLM commands constrained to this card (single-device `amdgpu://1`; never span
  both cards) and wrap every GPU 1 functional/benchmark activity in
  `gpu-lock run --owner <agent> --bead <id> --mode functional|benchmark -- <CMD...>`.
- **GPU 0** (`amdgpu://0` / `rdna://0`, PCI `0000:23:00.0`, DRM `card1`,
  "Card0"/display card) hosts the **media models** (ASR, TTS, speech, etc.)
  alongside the desktop; media workloads use `--device=amdgpu://0` and do
  NOT take `gpu-lock`. `gpu-lock` ignores explicit GPU 0 media processes in
  GPU 1 preflight. Do not run media models on GPU 1 or the primary LLM on
  GPU 0.
- Acknowledge this MOTD revision (`sw-agent motd ack <hash>`) before starting
  GPU work; see `docs/gpu-lock.md` and `docs/setup.md` for device mapping
  (Loom/amdgpu index vs DRM card index are reversed on this host).

# Workspace notices

## 2026-12-27 — Persistent Gabby loom-serve stack (overrides prior stopped-live advice)

The per-user systemd `loom-serve-live.service`
(`/home/stella/workspace/systemd/loom-serve-live.service`) is **enabled and
active** on `127.0.0.1:8080` for the duration while Gabby is being designed:
Qwen4 `Qwen/Qwen4-35B-A3B` (`fp8-paged-dflash2`) on GPU 1 / pool `qwen4`,
plus Granite Speech 470M (`default`), Qwen3-ASR-1.7B (`cold`) and
Qwen3-TTS-12Hz-1.7B (`custom`) on GPU 0 / pool `media`. Config files:
`~/workspace/systemd/loom-serve-gabby-{devices,qwen4,granite,qwen3-asr,qwen3-tts}.json`.
The old POC media-hub/loom-serve on 8787/18084 are stopped. While the service
is active it owns GPU 1; stop/coordinate it before ad-hoc GPU 1 work under
`tools/gpu-lock`. Media-hub proper work is paused; see
`docs/design/gabby.md` (workspace root) for the Gabby harness design draft.

## 2026-12-25 — GPU 1 exclusive lock: use `tools/gpu-lock`

All GPU 1 (`amdgpu://1`) functional and performance work by agents in this
workspace must be wrapped in:

```sh
gpu-lock run --owner <agent> --bead <id> --mode functional|benchmark -- <CMD...>
```

The lock is a kernel `flock` inherited by the wrapped command and auto-releases
on exit, crash, or `kill -9` (no manual unlock). Wrap the whole GPU lifecycle
(server + tests/bench + cleanup); CPU-only `--device=task` work does not take
the lock. Read `docs/gpu-lock.md`; check `gpu-lock status`. Acknowledge this
MOTD revision (`sw-agent motd ack <hash>`) before starting GPU work. Never use
GPU 0 for compute; keep the 204 W cap.
