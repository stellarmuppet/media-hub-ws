# Goal prompt: NemoChonk Loom optimization recovery and minimum performance

Status: written 2026-12-28 after the first implementation agent was stopped.
The baseline works but optimization was attempted haphazardly without a clean
validation/benchmark gate or structural diagnosis. Full findings and evidence:
[`../analysis/nemochonk-port-review.md`](../analysis/nemochonk-port-review.md).

- Repo: `sources/nemochonk-loom` (`stellarmuppet/nemochonk-loom`), committed
  baseline `main` @ `0a240a5` plus uncommitted experiments left by the stopped
  agent (`program/model/experts.cxx`, `program/model/forward.cxx`, untracked
  `test/validate_real_server.py`).
- Device: GPU 1 / "Card1" (`amdgpu://1`, single card), 204 W cap, under
  `tools/gpu-lock`. `loom-serve-live.service` is stopped/disabled by the lead;
  do not start or re-enable it. No GPU 0 for core work.
- Bead: use the recovery bead created under epic `sw-zpf` (or the lead's
  replacement) for `gpu-lock --bead`; do not revive the stopped agent's stale
  `.5`/`.7` state blindly.

---

Copy the block below to the fresh optimization agent.

---

You are the dedicated optimization agent for **NemoChonk-Nano-95B-A7B in
Loom** (`sources/nemochonk-loom`). The previous agent got a real-weight
baseline working (HTTP 200, 40-block forward, tokenizer/chat, host expert
bank) and then jumped into ad-hoc edits. It was stopped. Your job is to turn
this into a disciplined, measured optimization pass that reaches a defined
minimum performance target on this card without losing numerical parity.

Work in `/home/stella/media-hub-ws`; your repo is `sources/nemochonk-loom`
(owned, `origin` = `stellarmuppet/nemochonk-loom`, branch `main`). Do not edit
other repos or `~/workspace`/`/archive`. Do not modify Loom/`hrx-system`.

## First read (mandatory)

1. `docs/analysis/nemochonk-port-review.md` — full findings, baseline
   measurements, root causes, dirty-work assessment.
2. `sources/nemochonk-loom/docs/porting-notes.md` — pinned numerical contract
   P1 (native MXFP8 trunk + native packed MXFP4 experts + BF16 unscaled;
   E2M1/E8M0 boundaries; F32 accumulation/rounding; 40-block geometry).
3. `sources/nemochonk-loom/docs/roofline.md` + `tools/roofline.py` — analytic
   W7900 bounds and memory budgets.
4. `sources/nemochonk-loom/docs/cxx-authoring-notes.md` + `test/README.md`.
5. Prior-port patterns: `sources/qwen4-loom` (`docs/porting-notes.md`
   optimization pass, `program/model/{experts,linear,head}.cxx`,
   `motif/tensor/{expert_cache,expert_routes}.cxx`), `sources/qwen3-coder-next`
   (`docs/porting-notes.md` decode/prefill passes), and
   `sources/hrx-library/model/Qwen/Qwen3.8-Flash-Next` / `Qwen3.8-27B`
   (`expert_buckets`/`expert_matrix`, shape-specialized stages).

## RTFM — documentation and tooling discipline (mandatory)

**Do not guess tool flags, command names, config keys, report fields, or
kernel/test/benchmark semantics.** Read the Loom manual and use the public
tools and structured outputs as the source of truth before editing or
measuring. When unsure, run `--help`/`--help=all`, `--agents_md`, `--dry-run`,
`loom-check`, or read the relevant source; do not infer from stale `.tmp` logs
or ad-hoc scripts.

Required Loom docs (read before using each workflow):

- `sources/hrx-system/loom/docs/src/guide/checks-and-benchmarks.md` — how
  `check.case`, `check.scenario`, parameters, oracles, expectations and
  `check.benchmark` records work; why source owns workload/numerics and CLI owns
  measurement policy.
- `sources/hrx-system/loom/docs/src/workflows/test-correctness.md` — `loom-test`
  (`--case=@name`, `--sample=N`, `--library=...`, `--device=amdgpu://1`,
  `--target=amdgpu:gfx11-generic`, `--config=...`, `--config-file=...`,
  `--sanitizer=access|asan|value|operation|race|tsan`,
  `--sanitizer-reporting=...`), `loom-check` compile-only, `loom.test.v0`
  report and failure queries. Sanitizers are correctness evidence, never
  performance measurements.
- `sources/hrx-system/loom/docs/src/workflows/benchmark.md` and
  `benchmark-results.md` — `loom-benchmark` plan-first workflow:
  `--dry-run --output=plan.json`; `--measure=dispatch_complete` for kernel/HAL
  dispatch timing vs `case_end_to_end` for whole cases/scenarios;
  `--target=amdgpu:gfx11-generic`; `--batch-size`, `--warmup-iterations`,
  `--iterations`, `--min-time-ms`, `--input-ring-min-bytes`,
  `--input-ring-count` data-reuse policy; `--scenario-correctness` semantics
  (unchecked by default); `--compare=@baseline,@variant
  --interleave=ABABA --repetitions=N --output-format=jsonl` for controlled
  interleaved A/B (keep measure/target/input/cache policy matched); snapshot vs
  JSONL result schema and jq recipes. Kernel-level timing must use this tool
  (`check.benchmark` records), not guessed microbenchmarks or wall-clock loops.
- `sources/hrx-system/loom/docs/src/workflows/compile-reports.md` and
  `compile-report-queries.md` — `loom-compile ... --compile-report=summary|details
  --compile-report-output=...`, `loom-compile-report show|diff|suggest`, and
  `--compile-report` embedded in benchmark rows/bundles; inspect spills,
  register/LDS pressure, instruction mix, memory traffic, command dispatch/
  barriers and residency before tuning (compile reports explain emitted code;
  they do not prove runtime speed).
- `sources/hrx-system/loom/docs/src/workflows/agent-driven-kernel-development.md`
  — independent numerical/compiler/physical evidence, production witness,
  semantic cut, data-reuse policy, opportunity/admission gate, hypothesis and
  falsification discipline; do not hill-climb 1–2% against a structurally slow
  baseline, and do not assume a green check or clean report means fast.
- `sources/hrx-system/loom/docs/src/workflows/tune-loop-schedules.md` —
  controlled schedule/loop experiments, compile-report diff and interleaved
  benchmark practice.
- `sources/hrx-system/loom/docs/src/workflows/live-model-development.md` and
  `sources/hrx-system/loom/docs/src/serving/workflows/observe-model-server.md`
  (+ `loom-serve/README.md`, `sandboxing.md`) — real-server check/benchmark,
  `/v1/status`, `/metrics`, `/logz`, `/logz/stream`, `/v1/requests`,
  `/v1/sessions`, telemetry dashboard, and `loom-serve` HAL profiling capture
  (`--device_profiling_mode=<families> --device_profiling_output=...`,
  optional `--device_profiling_filter_*`; stop the server normally to finish
  the profiling session; profiling overhead is not production timing). For
  kernel-level profiled replay use `loom-benchmark --profile-final-batch=true`
  (and `--profile-data`/`--profile-artifacts-dir` as documented) and read
  `profile_replay`/`profile_summary`/`profile_counter` rows; keep profiled
  replay distinct from the scored timing.
- Live tool help is authoritative for this checkout: `loom-test --agents_md`,
  `loom-benchmark --agents_md`, `loom-compile --agents_md`,
  `loom-compile-report --agents_md`, `loom-serve --agents_md`,
  `loom-serve --help=all`, `loom-benchmark --help`, `loom-test --help`.
  Existing wrappers: `test/run_loom_unit.py` (imports C++ via
  `loom-import-cxx`, links `loom-link`, runs `loom-test` one focus/process at a
  time; supports `--only`, `--config`, `--sanitizer`), `tools/README.md`,
  `docs/cxx-authoring-notes.md`.

Rules of engagement for every bead:
1. Read the relevant docs/help first; record the exact commands, target,
   device, config and output paths used.
2. Use `loom-test` for correctness and `loom-benchmark` for kernel/end-to-end
   timing; use `dispatch_complete` kernel benchmarks with matched data-reuse
   policy/interleaved comparisons for optimization claims; keep correctness
   and performance evidence separate and uninstrumented timing separate from
   sanitizers/profiling replays.
3. Read structured JSON with jq recipes from `benchmark-results.md` /
   `compile-report-queries.md`; use `loom-compile-report show/diff/suggest`
   before changing a kernel based on a report.
4. If a tool/flag/field is not in docs/help for this checkout, investigate the
   tool help/source or ask the lead; never invent flags or claim results from
   nonexistent tools. Do not waste time rediscovering semantics by trial and
   error when the manual specifies the contract.

## Ground truth / hard rules

- **GPU 1 only**: `amdgpu://1` / "Card1", single card, every GPU
  functional/benchmark lifecycle wrapped in
  `tools/gpu-lock run --owner <agent> --bead <id> --mode functional|benchmark -- <CMD...>`.
  Keep the 204 W cap, `amdgpu.runpm=0`, 90 GiB GTT/TTM
  (`gttsize=92160`, `pages_limit=23592960`). Never GPU 0 for core work; never
  start/re-enable `loom-serve-live.service`; `/archive` is read-only. Read/ack
  MOTD (`sw-agent motd`) before GPU work. One `loom-serve` per GPU test; use a
  unique port; join/kill the whole server lifecycle inside `gpu-lock`.
- **GPU-only scope** (CPU target/serving is descoped): compile/test
  `amdgpu:gfx11-generic` + `vm:core` controls; keep model math GPU-agnostic
  and isolate any gfx11 specializations behind named templates/profiles with a
  portable GPU fallback. No inline target-low asm in shared code.
- **Preserve contract P1**: native packed MXFP4 experts (E2M1 low/even +
  high/odd nibbles, E8M0 per 32, dynamic MXFP8 activations, F32 accumulation,
  clamped squared ReLU `relu(16*tanh(x/16))^2`); MXFP8 trunk prepared from
  BF16 + F32 qscale at load (E4M3FN + E8M0); unscaled BF16 weights; BF16
  `output.weight` with F32 logits (`head_dtype=float32`, no soft cap/bias).
  No silent requantization/repack/dequantization changes; host cache fill
  copies packed records verbatim. Any lossless load-time layout transformation
  requires exact differential tests and contract documentation.
- **Preserve contract P1 and the host-paged placement.** Our repo serves the
  publisher Mistral safetensors checkpoint with a host-paged 44.625 GiB MXFP4
  expert bank on discrete W7900 (44 GiB pool). Do not copy weight formats,
  placement assumptions, or head/quantization approximations from other model
  packages; preserve the pinned precision contract and packed host records.
- **Preserve the stopped agent's work for reference, do not build on it.**
  Inspect the dirty diff (`program/model/experts.cxx` wg32 change,
  `program/model/forward.cxx` expert chunking, untracked
  `test/validate_real_server.py`) and park it in a branch/stash or saved diff;
  restore `0a240a5` as the clean optimization base first. The wg32 edit reduced
  threads/occupancy and likely regressed (log: decode 5.15 vs ~7.0 tok/s);
  chunk splitting is unvalidated and still scalar/un-grouped. No ad-hoc edits
  without isolated tests + benchmark evidence.

## Correctness baseline strategy (mandatory — do not install vLLM or build a full-model oracle)

**Decision: do not install vLLM/FlashInfer/PyTorch/other reference inference
stacks, and do not attempt a full 95B NumPy/Python forward pass.** They are
heavy out-of-repo environment changes with large time/disk risk, do not share
our precision/host-paging contract, and are not needed for optimization
regression. The correctness baseline is tiered, using existing repo tools:

1. **Component mathematical oracle (authority for kernel numerics).**
   `sources/nemochonk-loom/tools/nemochonk_oracle.py` already implements the
   pinned publisher contract in NumPy/Python; `tools/build_fixtures.py` +
   `test/fixtures/component_cases.json` pin small explicit cases and
   `tools/check_fixtures.py` recomputes them. This is the independent
   mathematical reference for every kernel/component (wide residual, GDP,
   DSA indexer/sparse attention, MXFP4/MXFP8/BF16 linears, MoE/router/experts,
   dense FFN, head/sampling, cache layout). Extend it (same repo tooling) for
   every optimized kernel with production-shaped inputs, tails/guards,
   continuation vs fresh state, config overrides, and sequential-vs-fused
   differentials. Use `check.expect.bitwise` where deterministic (layouts,
   quantization, top-k selection); explicit `check.expect.approximate`
   tolerances only where FMA/reduction order differs, with the tolerance
   authored in source and documented (never widened out of band to pass a
   change). Keep tokenizer/chat exact vs `test/fixtures/{tokenizer,chat}_cases.json`
   (already cross-checked against `mistral-common`). Run `loom-test` +
   `--sanitizer=access` as in the RTFM section. Component fixtures prove
   per-kernel math; they do not by themselves prove full-model behavior.
2. **Frozen real-model baseline goldens (authority for end-to-end
   regression).** After clean `0a240a5` passes the component/unit/sanitizer
   gates and baseline sanity checks (coherent fixed outputs, no NaN/garbage,
   streaming deltas concatenate to non-streaming content/reasoning/tool calls,
   `usage` token counts consistent), capture a small committed JSON fixture
   (e.g. `test/fixtures/real_model_golden_cases.json`, no weights/large
   tensors) from the real `loom-serve` card under `tools/gpu-lock`:
   - fixed preset (`short-chat`, rows=1), fixed prompts (simple math/QA,
     counting, reasoning low/high, tools request, multi-turn, one prefill
     boundary/1024-token prompt), fixed `max_tokens`/sampling;
   - record exact HTTP response fields that define behavior: `choices[*].message`
     (`content`, `reasoning_content`, `tool_calls`), `finish_reason`, and
     `usage` counts for deterministic greedy `temperature=0`; include one
     fixed-seed sampled request (`temperature>0` with explicit seed) for
     sampling-path repeatability; compare streaming SSE event/delta sequence
     to the non-streaming result (same output/tool/reasoning);
   - record provenance in the fixture metadata: clean baseline commit
     (`0a240a5`), model/card hash, preset/config, target, toolchain/version,
     exact prompts/settings, and the commands used. Do not derive goldens from
     stale `.tmp` logs or experimental variants (e.g. old corrupted-output runs).
   Note the native chat API returns `logprobs:null` (no host logits readback),
   so golden comparisons are exact response/token-count/stream behavior, not
   logit tensors. Frozen goldens detect changes from the known-good baseline;
   they do not alone prove the baseline's absolute math — that is the
   component oracle's role. Regenerate/update goldens only intentionally with
   lead approval and documented reason.
3. **State/behavior invariants and gates.** Every kernel edit: component
   oracle fixtures + sequential-vs-fused differential + guard/tail/boundary +
   access sanitizer + compile 0 warnings/errors. Every phase boundary/final:
   run the real-model golden suite and require exact greedy/seed output match
   (streaming/tool/reasoning/multi-turn included); any output change needs
   independent component/logit-margin evidence and lead approval — never
   rewrite goldens or relax tolerances to accept a regression. No precision
   contract change without explicit decision. Performance benchmarks remain
   separate from correctness (no sanitizer/profiling replay in scored timing).

If an independent full-model numerical cross-check is ever truly required,
stop and ask the lead for a time-boxed plan; do not install vLLM or write a
95B Python/NumPy forward ad hoc.

## Minimum target (exit gate on this card)

Measure with GPU 1, single card, 204 W, one `loom-serve`, `short-chat` preset
(rows=1, context 32768, prefill 1024, host_layers=28), greedy
`temperature=0`, fixed prompts, after one warm-up request (report cold/warm
separately; use `timings.prompt_ms`/`prompt_per_second` and
`predicted_ms`/`predicted_per_second`, excluding initial queue/compile noise);
median of ≥3 runs:

1. **Decode ≥ 25 tok/s** (warm, rows=1, ≤2K context, greedy, ≥64 generated
   tokens). Stretch ≥40 tok/s. (Clean baseline: ~4.9 tok/s; intermediate
   experiments ~7.0.)
2. **Prefill ≥ 300 tok/s** on a ~1,024-token prompt (TTFT/prompt_ms ≤ 3.4 s).
   Stretch ≥600 tok/s. (Clean baseline: ~6–8.6 tok/s; intermediate ~9–13.5.)
3. **32K-context decode ≥ 20 tok/s** (after a warm 32K prompt; no OOM/spill).
   Stretch ≥30 tok/s.
4. **Memory fit**: `short-chat` and `long-chat` register ready; host bank
   44.625 GiB within 90 GiB GTT; device pool committed/peak under 44 GiB;
   choose `retained` (64 → 128/200 as fits) from measured hit rate; no
   precision change. Report actual pool/storage/workspace/cache extents.
5. **Correctness/ops**: all 14 GPU unit modules + `--sanitizer=access` pass;
   0 compile warnings/errors (`amdgpu:gfx11-generic`, `vm:core`); tokenizer/
   chat fixtures 9/9; frozen greedy parity on benchmark prompts; deterministic
   repeated seeded requests; stream/tools/multi-turn/cancel smoke; evidence
   recorded.
6. If measured hardware bandwidth or routing hit rate invalidates the
   roofline, document the measurement and ask the lead before revising targets;
   never silently lower a target or change precision.

Targets are conservative vs the W7900 roofline (decode ~30–34 tok/s cold
serial at 0% hit, ~67–106 tok/s with overlap/hits; 1K prefill PCIe floor
~1.5–1.7 s ≈ 600 tok/s if host records stream once). Derive all claims from
run-produced numbers, not estimates, and keep cold vs warm distinct.

## Bead task map (epic `sw-zpf` → parent `sw-zpf.10`)

Work the beads in dependency order; claim each atomically, comment evidence,
commit/push per bead, close when acceptance is met:

| Bead | Scope | Depends |
| --- | --- | --- |
| `sw-zpf.10.1` | Phase 0: park stopped experiments, restore clean `0a240a5`, freeze baseline validation/benchmark/instrumentation/golden parity | — |
| `sw-zpf.10.2` | Phase 1: parallel expert cache planner/fill, retention tuning, prefetch/overlap | `.10.1` |
| `sw-zpf.10.3` | Phase 2: MoE route grouping/task tables + vectorized MXFP4 expert GEMM/combine/fusion | `.10.2` |
| `sw-zpf.10.4` | Phase 3a: vectorized dense BF16/MXFP8 linears, runtime grids, head/sampling | `.10.1` |
| `sw-zpf.10.5` | Phase 3b: fusions, decode parallelism, workspace/spill bounds, launch reduction | `.10.3`, `.10.4` |
| `sw-zpf.10.6` | Phase 4: GDP + sparse attention/indexer + long-context kernels | `.10.5` |
| `sw-zpf.10.7` | Optional/conditional: isolated gfx11 BF16/WMMA tensorized prefill paths (only if profile warrants; non-blocking) | `.10.6` |
| `sw-zpf.10.8` | Phase 6: full validation gate, minimum-target benchmark, docs/handoff | `.10.2`–`.10.6` |
| `sw-zpf.10.9` | Optional follow-up: session/prefix reuse and multi-turn TTFT (non-blocking) | `.10.8` |

## Staged plan (details behind the beads; work in order; each phase has its own commit + evidence)

### Phase 0 — Clean baseline, validation freeze, instrumentation (`sw-zpf.10.1`)
- Park/inspect dirty changes; restore clean `0a240a5` working tree (keep diff
  preserved). Re-fetch/confirm offline card/sources. Do not use `.tmp/fetched`
  stale sources or logs blindly; verify they match the committed tree.
- Build/commit a real benchmark + validation harness (start from the
  untracked `test/validate_real_server.py`, fix it): launches `loom-serve`
  under `gpu-lock`, waits ready, records `/v1/status` (`registration`,
  `parameters.phase`, `host_bytes`, reserved, pool committed/peak, storage,
  workspace, compile commands/kernels/warnings/errors/memory, preparation);
  fixed greedy prompts (math/count/reason/tools/multi-turn), streaming SSE
  with `stream_options.include_usage` (start timer before request; include
  reasoning_content; fix the current 13 µs TTFT/empty-text bug), cancel/
  disconnect + recovery with deterministic output check, prefill boundary
  (e.g. 96/1024 and context overflow), long-chat registration/memory, cold vs
  warm labels, repeats/medians. Record exact baseline numbers for the target
  workloads.
- Freeze parity gates before optimizing (follow the correctness baseline
  strategy above; **do not install vLLM or build a full NumPy forward**):
  - all existing `test/run_loom_unit.py --device=amdgpu://1` modules +
    `--sanitizer=access`; `tools/check_fixtures.py`; tokenizer/chat fixture;
    verify component oracle fixtures cover every kernel and add any missing
    production-shape/tail/state cases;
  - commit `test/fixtures/real_model_golden_cases.json` from clean baseline
    `0a240a5`: fixed greedy `temperature=0` prompts (math/QA/count/reasoning/
    tools/multi-turn/prefill 1024) plus one fixed-seed sampled case; store
    exact message content/reasoning/tool_calls, finish_reason, usage and
    streaming-vs-nonstreaming equivalence, with provenance metadata (commit,
    card/preset/config/toolchain, prompts, commands). Fix obviously broken
    baseline behavior before freezing (`.tmp/vec_head2_run.log` proves an
    unvalidated kernel edit silently corrupted output; HTTP-200 smoke is
    insufficient). Frozen goldens + component oracle + differential/guard
    tests are the correctness baseline.
- Instrument/profile using documented Loom tooling only (read the RTFM docs):
  kernel-level controlled timing/profiled replay via `loom-benchmark
  --measure=dispatch_complete` with `--profile-final-batch=true`,
  `--profile-data=...`, `--profile-artifacts-dir=...`, and the
  `profile_replay`/`profile_summary`/`profile_counter` result rows
  (`benchmark-results.md`); server-level profiling via
  `loom-serve --device_profiling_mode=<families>
  --device_profiling_output=<path>.ireeprof` (see `loom-serve --help=all`,
  `observe-model-server.md`, `sandboxing.md`) plus `/v1/status`, `/metrics`,
  `/logz`, `/logz/stream`; stop the server normally to finish the HAL profiling
  session. Add/obtain per-layer expert hit/miss/fill-byte counters and request
  timings (use measured hit rate to choose cache policy); measure actual
  routing locality and W7900 PCIe fill rate with a documented, repeatable
  method. Do not guess how to decode stale raw capture files or treat
  profiled replay as scored production timing.
- Gates: clean baseline harness passes and numbers committed/recorded; dirty
  work isolated; no optimization changes yet beyond harness.

### Phase 1 — Expert cache planner, fill, retention, overlap (`sw-zpf.10.2`)
- Replace single-thread `nemochonk_expert_cache_plan` (`expert_cache.cxx`,
  serial route loop + 512-slot scans) with a parallel 256-thread planner/MRU
  scan (Qwen4 `expert_cache.cxx` pattern) or equivalent, preserving per-layer
  state layout, spill map, one-owner determinism, commit-on-fill, poisoned-hit
  no-copy invariant, and runtime config overrides.
- Rewrite `nemochonk_expert_cache_fill` from one-WG-per-record (serial 816-iter
  loop, only ~9/256 WGs active at decode) to flattened `(miss, 16 KiB tile)`
  work (3,342,336 B = 204 tiles; multiple WGs per record; `Int4`/wide copies;
  explicit tail-safe bounds), preserving verbatim packed bytes/scales. Measure
  GB/s and cold/warm fill latency.
- Measure hit rate and tune `retained` (64→128/200 if it fits the 44 GiB pool
  and wins) and host_layers; keep runtime override tests. Only after plan/fill
  are efficient, evaluate next-layer expert prefetch / overlap with compute
  (and overlapping fill with current layer compute) using measured PCIe cost.
  Reduce static spill allocation: current worst-case overflow buffer is 448
  records = 1.497 GiB even for decode; size from live routes/stages or bound
  it, without breaking full prefill capacity.
- Gates: `expert_cache_test`/`storage_override_test` + new multi-miss/tail/
  quota/poison tests, access sanitizer, compile clean; benchmark decode/TTFT;
  record hit/miss/fill bytes and pool memory.

### Phase 2 — Expert route grouping + vectorized MXFP4 math (`sw-zpf.10.3`)
- Introduce per-layer route bucket/task tables (Qwen4/Qwen3 pattern; e.g.
  `[expert/ordinal, live, routes...]`, immutable across GEMM1/GEMM2; rows=4
  decode / rows=8–64 prefill; deterministic combine order). Group tokens by
  selected expert per layer so each host record is filled and its weights are
  read once per cohort rather than 10×N times; keep a single-route/single-token
  fast path.
- Vectorize MXFP4 expert kernels without per-token repacking: vector nibble
  loads + branchless/table E2M1 decode, E8M0 bit decode, block-32 activation/
  weight scale multiply in F32 lanes, weight fragment reused across live
  routes, F32 accumulation preserving contract; fix uncoalesced per-row
  stride-384/2048 weight reads (coalesce along K and share weight panels).
  Fuse GEMM1 → clamped-ReLU2 → dynamic MXFP8 quantize (keep sequential
  reference for differential tests); parallelize/vectorize GEMM2 and combine;
  keep packed 3,342,336 B records unchanged. Treat exact ReLU² zero-skipping
  as a measured later sub-step only after parity.
- Gates: `mxfp4_test`, `moe_expert_test`, oracle/guard/tail/differential
  fixtures; full-model greedy parity; component microbench + end-to-end
  decode/prefill measurements; access sanitizer.

### Phase 3 — Dense/trunk kernels, fusion, launch/workspace reduction (`sw-zpf.10.4` + `.10.5`)
- Replace scalar per-`(row,output)` reduction kernels (`experts.cxx`
  `nemo_mxfp8_linear_bf16_impl`, `nemo_bf16_linear_*`) with vectorized
  token-grouped BF16/MXFP8 kernels: 8/16-wide vector loads, subgroup/warp
  reductions, hoisted K-block reductions, runtime-sized grids from live token
  counts, single-token GEMV fast path, decode vs prefill shapes. Do not leave
  fixed 256-WG grids that underfill small decode and serialize large prefill.
- Fuse obvious epilogues while retaining sequential references: wide
  read+RMSNorm, RMSNorm→MXFP8 quantize, clamped-ReLU2→quantize, dense/shared
  MLP stages, wide write/next read; parallelize `router_topk` (currently
  workgroup_size 1 = one thread/token; decode uses 1/256 WGs); parallelize
  norms/embedding/activations; reduce redundant barriers and duplicated
  helpers (`experts.cxx` vs `forward.cxx` E8M0/E2M1/MXFP8).
- Bound workspace and launch count: `scores`=capacity×context×4 B (2 GiB for
  long-chat prefill 2048×256K), `probs`=capacity×128 KiB, route buffers,
  logits; allocate by live rows/chunk/stage or reuse; consider separate decode
  and prefill stages/shape families (Qwen3.8 pattern) to avoid
  hundreds of tiny serial launches per epoch. Preserve epoch live-token
  clamping and portable command schedules (no host `view.load` in commands).
- Head/sampling: vectorized BF16 output GEMV, fuse final-row logits→sampling
  when contract allows (avoid writing/re-reading 1 MiB logits when only one
  row needed), keep BF16 weight/F32 logits accuracy. Session/prefix reuse
  (`complete_text` currently `reusable=0`; `prefix_cache_capacity=0`) is a
  useful later end-to-end win after kernel throughput; verify state semantics
  before enabling.
- Gates: component fixtures (`basic_ops`, `wide_residual`, `dense_ffn`,
  `mxfp8`/`bf16_linear`, `head_sampling`), sequential-vs-fused differential,
  full greedy parity, access sanitizer, compile reports 0 warnings/errors,
  benchmarks.

### Phase 4 — GDP, sparse attention/indexer, long context, tensorization (`sw-zpf.10.6`; WMMA conditional in `.10.7`)
- GDP: coalesce/transpose the `[24][64][128]` F32 recurrent state (current
  thread-strided 128-float access is uncoalesced), keep conv history in
  registers/LDS for contiguous token runs, eliminate the ~9 full-state
  passes/token (decay+3 updates+reads), fuse q/k L2 norm/conv/gates/recurrence;
  parallelize beyond 24×64; consider chunked/blocked GDP prefill (WY/delta
  rule) after parity, preserving exact decay→3-update→read order.
- Sparse MQA + DSA indexer: vectorize/tile q/k quant, K-cache and KV-cache
  writes; parallelize indexer over token×head/dim rather than one thread per
  token; avoid dense `scores` workspace; replace 64-pass binary-search + full
  2048 bitonic sort with efficient top-k selection (histogram/radix/partial
  selection) while preserving canonical score/tie order; use vector FP8 loads
  + split-K/tiled online softmax for sparse attention; handle visible≤2048
  fast path. Validate 32K/256K long-context capacity/memory.
- Tensorization: only if Phase 1–3 profile still shows compute-bound prefill,
  add isolated gfx11 BF16/WMMA panel paths for dense/grouped-expert GEMM with
  portable fallback, preserving accumulation order or documenting near-tie
  tolerances with differential tests; never change precision contract.
- Gates: `gdp_test`, `attention_test`, `indexer_topk_test`, wide residual,
  guard/boundary/sanitizer, full parity, benchmark 32K/256K; update roofline
  with measured vs estimated numbers; docs/README update.

### Phase 5 — Final validation, benchmark, handoff (`sw-zpf.10.8`; optional session reuse `.10.9`)
- Run the full validation ladder on the final clean tree: compile 0
  warnings/errors `amdgpu:gfx11-generic` + `vm:core`; all GPU unit modules +
  `--sanitizer=access`; tokenizer/chat fixtures; frozen greedy/seeded parity;
  real server short-chat + long-chat registration/memory; fixed-prompt
  benchmark with medians/cold/warm covering decode ≤2K, decode 32K, prefill
  1024 (and record 8K if useful), streaming/tools/multi-turn/cancel/concurrent
  smoke; record pool/host/workspace/cache stats and compile report.
- Update `docs/roofline.md` (measured vs estimated), `docs/porting-notes.md`
  validation/optimization record, README (benchmarks + remaining limits),
  `docs/cxx-authoring-notes.md` new findings; commit/push per phase with
  evidence comments on the bead; hand off exact target results to lead.
- If minimum target is not met, report measured per-phase deltas, remaining
  bottlenecks, and a concrete next step; do not claim completion or weaken
  parity/targets silently.

## Acceptance (definition of done)

- Clean baseline frozen and reproducible; all existing/new correctness gates
  pass with no precision-contract regression.
- Phased changes landed cleanly (no dirty ad-hoc leftovers) with commits,
  tests, sanitizer, compile reports, and before/after measurements.
- Minimum target met and documented:
  decode ≥25 tok/s (≤2K warm), prefill ≥300 tok/s @1024, 32K decode ≥20 tok/s,
  memory fit within 44 GiB pool + 90 GiB GTT, greedy/seed parity and service
  smoke green; `short-chat`/`long-chat` both ready.
- Findings/plan/README/roofline updated; evidence recorded in bead comments;
  repo clean/pushed; no Loom/GPU0/loom-serve-live changes.
