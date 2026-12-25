# media-hub-ws

This workspace keeps independent Git checkouts in `sources/` and root metadata
in `workspace.toml`, `docs/`, `skills/`, and `tools/`. Register repository name,
relative path, remote and intended branch in `[[repositories]]` configuration.
The catalog does not clone or update checkouts automatically.

Direnv creates/activates a dedicated `.venv`. From your external shell:

```bash
direnv allow
python -m pip install '/home/stella/stellar-workspace'
# After toolset source changes:
python -m pip install --force-reinstall '/home/stella/stellar-workspace'
sw-agent-readme
```

Use `SW_PYTHON=/path/to/python3` before first activation to select a base Python
3.11+ interpreter. Parent `.envrc` settings are loaded before this workspace
selects its own venv. Review both files before trusting the configuration.

`build/`, `cache/`, `programs/`, `.tmp/`, `scratch/`, `.venv/`, `.direnv/` and
`worktrees/` are local/untracked. Put program installations in `programs/NAME/`
and small executables in `programs/bin`; only `programs/bin` is added by default.
`TMPDIR`, `TMP` and `TEMP` point to `.tmp/`. No automatic cleanup is performed.

Use `sw-init --dry-run`, `sw-init --upgrade --dry-run`, `sw-init --repair`, or
`sw-init --set sandbox.gpu false`. Maintenance preserves local edits and reports
conflicts; backups of replaced files live in `.tmp/sw-init-backups/`.

See `AGENTS.md` and its skill index. Add project setup and active documentation
pointers here.

## media-hub workspace

This workspace develops an **agent media hub** for managing audio / ASR / TTS
streams, built on HRX / Loom (`hrx-system`).

- Project software: `sources/media-hub` (`stellarmuppet/media-hub`)
- Baseline/reference checkouts: `sources/hrx-system` (our fork; `upstream`
  remote is `ROCm/hrx-system`), `sources/hrx-library`
- Reference port: `sources/qwen3-coder-next` (last model ported on this system; see `docs/setup.md`)
- Setup, tools, GPU allocation, beads and archive policy: [`docs/setup.md`](docs/setup.md)
- Design (accepted v0): [`sources/media-hub/docs/design/high-level-design.md`](sources/media-hub/docs/design/high-level-design.md) ([ADRs](sources/media-hub/docs/design/adr/README.md))
- Design status & resume notes: [`sources/media-hub/docs/design/status.md`](sources/media-hub/docs/design/status.md)
- Qwen3-ASR port goal prompt (beads `sw-gra.1`–`sw-gra.5`): [`sources/media-hub/docs/goals/qwen3-asr-1.7b-port.md`](sources/media-hub/docs/goals/qwen3-asr-1.7b-port.md)
- Model-implementation guide (required for porting agents): [`sources/media-hub/docs/guides/model-implementation-guide.md`](sources/media-hub/docs/guides/model-implementation-guide.md)
- Model prefetch helper (HF cache + `cache/loom`): `tools/prefetch-models.sh --dry-run core`
- Task tracker: `.beads/` in this workspace (`programs/br/bin/br`, 0.7.6);
  use `sw-agent beads ...` for the canonical tracker. Web viewer:
  <http://localhost:9001> (`media-hub-beads-viewer.service`).
- Primary compute GPU 1 is dedicated to this workspace; the global
  `loom-serve-live.service` is stopped and disabled.
- Build helper for `hrx-system`: `programs/hrx-system-tools` (invoke with
  `python3.12 dev.py --tool-root /home/stella/media-hub-ws/programs/hrx-system-tools bazel ...`).
