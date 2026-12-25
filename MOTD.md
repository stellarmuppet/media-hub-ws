# Workspace notices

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
