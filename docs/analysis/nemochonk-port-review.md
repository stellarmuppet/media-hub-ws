# NemoChonk Loom port review and optimization findings

Date: 2026-12-28. Scope: read-only review of the stopped implementation in
`sources/nemochonk-loom`, comparison with prior Loom ports and the fetched
`loom-fun/NemoChonk-Nano-95B-A7B-Preview-loom` package, and definition of a
minimum performance target and staged optimization plan for a fresh agent.

Companion executable prompt: [`../goals/nemochonk-optimization.md`](../goals/nemochonk-optimization.md).

## Evidence reviewed

- Implementation repo `sources/nemochonk-loom`:
  - `main` @ `0a240a5` (`sw-zpf.4: complete forward command epoch clamping and
    real-weight smoke`). Earlier commits: `b08d89b` foundation, `17c3bbf`
    storage/precision/cache, `b3f95aa` forward core, `c1f9dd9` text service
    and presets, `59b1b61` tokenizer, `7454a3d` roofline, `0a240a5` real
    weight smoke.
  - Uncommitted work left by the stopped agent:
    - `program/model/experts.cxx` (4 BF16 linear kernels changed from
      `workgroup_size(256)` to `(32)`);
    - `program/model/forward.cxx` (routed-expert GEMM1/GEMM2 split into
      per-route chunk tasks; workgroup scratch shrunk from 16 KiB to 1 KiB);
    - untracked `test/validate_real_server.py` + `.tmp/fetched/` logs and
      `validation_results.json`.
  - `docs/porting-notes.md`, `docs/roofline.md`, `README.md`, `.tmp/HANDOFF.md`,
    `model.json`, `program/model/*`, `motif/**`, `program/service/nemochonk/**`.
  - Existing server smoke evidence `.tmp/fetched/validation_results.json`
    (short-chat real-weight run, 2026-12-28).
- Fetched reference package `scratch/nemochonk-upstream-loom/`:
  `loom-fun/NemoChonk-Nano-95B-A7B-Preview-loom` @
  `511734afafb9d92a3eac6d004f02a11179a0d79b` (94 files, 26 MiB): `README.md`,
  `REPORT.md`, `model.json`, `llm_config.json`, `program/*.loom`,
  `program/kernel/*.loom`.
- Prior ports:
  - `sources/qwen4-loom` @ `bf96191` (optimization pass `f082e04`, DFlash2
    `8f01ab3`/`febb8b4`);
  - `sources/qwen3-coder-next` @ `225f4e2` (`da9385b` host bank/cache,
    `1439828` decode opt, `93b868b` tiled attention, `ecd6893` prefill opt);
  - `sources/hrx-library/model/Qwen/Qwen3.8-27B` and
    `Qwen3.8-Flash-Next` (reference high-performance Loom text packages).

## Executive summary

1. **The current tree is a correctness-oriented bring-up baseline, not a
   performance baseline.** Measured on GPU 1 (`amdgpu://1`, 204 W, 204 W cap,
   single card) with the real fetched `short-chat` card (`rows=1`,
   `host_layers=28`, `retained=64`):
   - clean baseline `HEAD 0a240a5` (`.tmp/validate_run.log`): decode ≈
     **4.94 tok/s** (8 tokens in 1,416.5 ms); prefill ≈ **6.3–8.6 tok/s**
     (16 tokens 2.44 s; 22 tokens 3.48 s; 96 tokens 11.16 s);
   - intermediate ad-hoc optimization runs reached decode ≈ 7.0 tok/s and
     prefill ≈ 9.4–13.5 tok/s, then the final dirty `wg32` experiment
     regressed to decode 5.15 tok/s / prefill 7.7–10.3 tok/s (`.tmp/wg32_run.log`).
   The analytic roofline (`docs/roofline.md`) puts a single decode token at
   ~9.4–11.6 ms VRAM-bound (~86–106 tok/s), ~29.7–33.4 ms at 0% expert hit
   (~30–34 tok/s), and ~1.5–1.7 s for a 1K prefill if the 47.9 GB host bank is
   streamed once (~600 tok/s). Current numbers are **~5–7× below the decode
   memory/PCIe bound and ~20–60× below the prefill bound**.
2. **The dominant causes are structural, not missing micro-tuning.** The
   current kernels decode every weight per output row with scalar loads and a
   full-workgroup reduction, compute prefill one token at a time with no
   weight reuse, serialize MoE route work and cache planning, use tiny/static
   launch grids (often 1-thread or 24-workgroup work), run ~hundreds of
   sequential kernel launches per epoch, and have no token/expert grouping.
   Ad-hoc `workgroup_size`/chunk edits cannot fix these.
3. **The stopped agent's optimization work is haphazard and must not be used as
   a baseline.** The dirty edits have no benchmark or parity evidence; changing
   BF16 linear workgroup sizes from 256 to 32 reduces parallelism ~8×. The
   untracked validation script/run is only partial smoke evidence (see
   “Validation gaps”).
4. **The upstream `loom-fun` package is an algorithmic reference, not a
   drop-in comparison.** It serves Unsloth `UD-Q4_K_XL` GGUF (MXFP4 routed
   experts + Q8_0 rest + F32 indexer projections) **all-resident on a 128 GiB
   unified-memory Strix Halo/gfx1151 at 123 W**, and scores 60–80 tok/s
   decode / 2,100–2,800 tok/s prefill there. Our port serves the **publisher
   Mistral checkpoint** as native MXFP8 trunk + native packed MXFP4 experts +
   BF16 unscaled weights with a **44.625 GiB host expert bank on a discrete
   48 GB W7900/gfx1100 at 204 W**. Its GGUF layouts, all-resident placement,
   and head/quantization tricks do not directly apply; its kernel schedules,
   grouping algorithms, fusion ideas and validation methodology do.
5. **Minimum target for this card** (defined precisely below):
   - decode **≥ 25 tok/s** warm, rows=1, ≤2K context, greedy;
   - prefill **≥ 300 tok/s** on a 1,024-token prompt (TTFT ≤ 3.4 s);
   - 32K-context decode ≥ 20 tok/s;
   - correctness/parity and memory gates preserved.
   Stretch targets: ≥40 tok/s short-context decode, ≥600 tok/s 1K prefill.

## What is implemented and working

- Foundation/contract/tokenizer: `docs/porting-notes.md` pins checkpoint
  identity (60,861 tensors, 63.28 GB), 72-sublayer → 40-block map, exact
  precision boundary P1 (MXFP8 trunk conversion at load + native MXFP4 routed
  experts + BF16 unscaled), numerical contract, Mistral v15 chat/reasoning/tools
  template, and a Tekken→Loom `huggingface-json` tokenizer port with fuzz
  validation against `mistral-common`.
- Storage/cache/precision: native packed MXFP4 expert record
  `3,342,336 B`; 28-layer host bank `47,915,728,896 B` (44.625 GiB) via
  `prepare.host_parameter`; per-layer 512-key MRU directories with `retained`
  quota, transient spill slots, commit-on-fill, poisoned-source test; compact
  MXFP8 dense preparation; unit tests under `test/loom/`.
- Forward core (`program/model/forward.cxx`, 3,660 lines): full 40-block text
  forward in direct C++/loomcxx: 3-stream wide residual, 32 GDP layers,
  8 DSA sparse MQA/indexer layers with FP8 KV/indexer caches, 28 latent-shortcut
  MoE layers + shared experts, 4 dense FFNs, final readout/head/sampling.
- Text service ABI 2: Mistral v15 chat/control/tool paths, `short-chat`
  (32K, prefill 1024) and `long-chat` (256K, prefill 2048) presets;
  real-weight registration and HTTP 200 smoke on GPU 1.
- Existing unit suite: 14 files / 26 cases pass on GPU 1 and with
  `--sanitizer=access` (evidence in `docs/porting-notes.md`).
- Not implemented: vision (`sw-zpf.8`), MTP (`sw-zpf.9`; `prepare.cxx` rejects
  nonzero `draft_depth`), full validation gate (`.5` in progress), durable
  performance/telemetry/benchmark script.

## Baseline measurements (short-chat, real weights, GPU 1)

Measured logs show single ad-hoc runs only; `.tmp/validate_run.log` is the
clean committed baseline `0a240a5`, `.tmp/fetched/validation_results.json` is
an intermediate experimental variant (`.tmp/fetched/program/model/*.cxx`
currently match the dirty tree copies; results predate the final `wg32` edit),
and `.tmp/wg32_run.log` is a partial dirty-tree run. Do **not** treat any of
these as a benchmark protocol.

| Run / log | Warmup prompt | Basic prompt | Decode (8 tokens) | Other |
| --- | ---: | ---: | ---: | --- |
| `.tmp/validate_run.log` (clean HEAD `0a240a5`) | 16 tok / 2,435.9 ms / 6.57 tok/s; wall 23.96 s | 22 tok / 3,482.3 ms / 6.32 tok/s | 1,416.5 ms / **4.94 tok/s** | prefill_128: 96 tok / 11,164.6 ms / 8.60 tok/s |
| `.tmp/fetched/validation_results.json` (intermediate variant) | 16 tok / 1,702.8 ms / 9.40 tok/s; wall 6.81 s (queue 5.11 s) | 22 tok / 1,957.5 ms / 11.24 tok/s | 8 tok / 999.7 ms / **7.00 tok/s** | tools 76 tok 5,631.2 ms (13.50); multi-turn 31 tok 2,714.9 ms (11.42); cancel recovery 16 tok 1,533.5 ms (10.43); post-boundary 17 tok 1,651.1 ms (10.30); `--skip-long`; stream 9 events, empty text, `ttft_s=1.3e-5` (timer bug) |
| `.tmp/vec_head2_run.log` (intermediate head experiment) | 16 tok / 1,622.5 ms / 9.86 tok/s | 22 tok / 1,854.7 ms / 11.86 tok/s | 951.1 ms / 7.36 tok/s | **corrupted output** (`"\u0f9f"`, `" enter Plan..."`) — proves end-to-end corruption can pass HTTP smoke |
| `.tmp/wg32_run.log` (dirty `experts.cxx` wg32) | 16 tok / 2,070.7 ms / 7.73 tok/s | 22 tok / 2,467.0 ms / 8.92 tok/s | 1,360.2 ms / **5.15 tok/s** | tools 76 tok 7,404.5 ms (10.26); log stops mid-run |

Server status from the intermediate run: `host_bytes=47,915,728,896`;
`reserved_bytes=8,801,767,424`; pool peak committed `17,458,810,880`;
storage committed `6,008,766,464`; workspace committed `2,409,095,168`;
compilation 2 commands / 33 kernels; preparation duration 6.09–8.88 s;
first request queue ~5.1 s (warm) / cold wall 24 s (first-touch host bank/OS
cache materialization). Current evidence is not a benchmark protocol: one
request per case, no medians/repeats, no proper cold/warm separation, no
long-context sweep, no valid stream publish/usage check, no deterministic
repeat/seed checks, no expert hit/miss telemetry, no full-model parity, and
`sw-zpf.5` remains `in_progress`.

### Upstream reference numbers (for scale only — not comparable hardware)

`loom-fun/NemoChonk-Nano-95B-A7B-Preview-loom` @ `511734a` README/REPORT
(Strix Halo gfx1151, 123 W, 128 GiB unified memory, Unsloth UD-Q4_K_XL GGUF,
MTP draft depth 3/7):

- decode 68.4 tok/s greedy / 60.9 tok/s sampled short prompt; 79.3/71.8 at 2K;
  78.1/66.5 at 32K;
- prefill 2,174 / 2,510 / 2,701 / 2,799 / 2,765 tok/s at 1K / 2K / 8K / 16K /
  32K;
- 4-stream aggregate decode 165.2 tok/s greedy / 153.4 sampled;
- 52.9 GiB resident model memory; no host expert bank.

Do not target these raw numbers on W7900: PCIe host-bank streaming and
discrete GDDR6 make our prefill/cold behavior fundamentally different. Use
the W7900 roofline plus our host cache model.

## Root causes and concrete findings

Ranked by expected impact. Line references are to the current working tree
(committed baseline unless marked dirty).

### 1. Linear/dense kernels have no token-batching or weight reuse (prefill collapse)

Evidence: `program/model/experts.cxx` (`nemo_mxfp8_linear_bf16_impl`,
`nemo_bf16_linear_f32_impl`, `nemo_bf16_linear_bf16_impl`) and the command
program `nemochonk_target_placed` (`program/model/forward.cxx:2968–3653`).

- Every kernel maps work as one task per `(row, output)` pair; a workgroup
  reduces over `K` using scalar `BFloat`/`F8Scalar` loads, then loops
  `task += groups` with a **fixed** `workgroup_count(256)` grid.
- No weight fragment is reused across tokens: for prefill `rows=N`, each
  output row is decoded/re-read for every token. Weight bytes scale ~N×
  instead of being shared, so a 16-token prompt costs ~16× the dense weight
  traffic and prefill rate collapses (~9–13 tok/s vs 2,000+ tok/s on
  weight-reusing stages).
- No vector loads (except a few `BFloat8` in wide residual/select), no
  subgroup dot/cohorts, no WMMA/tiled panels, no hoisted reductions. Each
  output uses a 256-thread reduction over 12 columns; reduction overhead
  dominates.
- `workgroup_count(256)` is static for all shapes; decode output dimensions
  as small as 24/72/512 underfill; prefill dimensions as large as 4M output
  elements are each processed serially per group. Upstream/Qwen4 instead
  select grids from live work and specialize stages by token count.
- Dirty change to `workgroup_size(32)` makes this worse (~8× fewer threads,
  still scalar) and has no benchmark justification.

### 2. Routed-expert path is per-route scalar with no grouping or weight sharing

Evidence: `forward.cxx:2292–2681` (`nemo_expert_gemm1_impl`,
`nemo_expert_gemm2_impl`, `nemo_expert_combine_impl`), committed baseline and
dirty chunk split.

- Committed GEMM1 launches `workgroup_count(256)`, but `for (route = group;
  route < route_count; route += groups)`: at decode `route_count=10`, only
  **10 / 256 workgroups active** (3.9% occupancy). Committed GEMM2 likewise
  only 10 active workgroups; each thread loops 3 channels × 4096 K values.
- Inside each route, the kernel decodes MXFP4 nibbles one element at a time
  (`nemo_e2m1_decode`) with scalar F8 activation loads and scalar FMA; it
  recomputes scales per element instead of vectorizing block-32 loads and
  applying scale per block/lane. The same expert weight record is read once
  per token-route instead of once per expert cohort of tokens.
- Prefill has no expert grouping at all: each `(token, rank)` route reads its
  record independently. At 1K tokens that is ~10K route records per layer
  (~33 GB per layer if all misses!) versus grouping tokens by expert and
  streaming each touched record once (~1.7 GB/layer; ~47.9 GB across 28
  layers).
- Dirty chunk split (GEMM1 16 chunks/route, GEMM2 3 chunks/route) only raises
  decode to ~160/30 active workgroups, keeps scalar per-route work, and does
  not address prefill weight reuse/grouping; it is an unvalidated experiment.

### 3. Expert cache planner and fill are serialized / severely under-occupied

Evidence: `motif/tensor/expert_cache.cxx`.

- `nemochonk_expert_cache_plan` is **`workgroup_count(1), workgroup_size(1)`**
  (one single thread per layer). On a cold/miss path it clears five 512-entry
  tables, loops over all routes, and scans 512 retained slots for free/LRU
  victims. For decode it is ~runs × 512 serial scalar ops per layer; for
  prefill (`tokens × 10` routes) it becomes a multi-million-op single-thread
  bottleneck per layer, every MoE block, every epoch.
- `nemochonk_expert_cache_fill` uses `workgroup_count(256) × 256`, but one
  workgroup copies an entire 3.34 MB record in a serial loop of 816
  16-byte-per-thread iterations (`for b ...`). At decode with ~9 misses/layer,
  only **9/256 workgroups active** and each one loops the whole record; PCIe
  bandwidth is latency/occupancy limited. Record `3,342,336 B` is exactly
  `204 × 16,384 B` tiles; fill should parallelize over `(miss, tile)`
  (Qwen4 uses 65 tiles/record × 256 threads and measured ~68 GB/s fill).
- Cache directory is one fixed 512-key table per layer with `retained=64`
  (5.58 GiB device cache): uniform-random capacity is only 12.5%, and real
  routing locality has not been measured (no hit/miss/fill telemetry exposed).
  `retained=200` (~17.43 GiB) fits rows=1 budgets per roofline and would give
  ~39% uniform capacity; the quota should be chosen from measured hit rate,
  not left as a placeholder. No prefetch/overlap; plan→fill→commit is fully
  serialized before expert compute.
- Cache state invalidation/poisoned-hit/commit tests exist and should be
  preserved; parallelizing the planner needs the same single-owner/atomic
  determinism discipline Qwen4 learned after its PLE race bug.

### 4. Poor occupancy / scalar work in trunk, GDP, router, indexer and attention

- **Router top-k** (`forward.cxx:858–940`): `workgroup_size(1,1,1)` with
  `workgroup_count(256)`. One thread per token does 10 × 512 sigmoid/bias
  scans with nested `used` loops; decode uses 1/256 workgroups, prefill loops
  serial per WG. Should be 32/64-lane parallel top-k or parallel per-expert
  scoring + selection.
- **GDP** (`forward.cxx:942–1356`):
  - `nemo_gdp_conv` grid `132 × 128` = 16,896 threads; each channel loops
    sequentially over all active tokens and reads/writes global BF16 conv
    state (`6 B/channel`) one element at a time.
  - `nemo_gdp_recur` grid `24 × 64` = 1,536 threads only; each thread owns
    one V dim and loops tokens sequentially, reading `state_view[head,
    vthread, k]` in a stride-128 pattern (adjacent lanes ~512 B apart,
    uncoalesced) and reloading state 128× per Householder update. Only 24
    workgroups total; prefill recurrence is completely serial per token and
    decode under-occupies the card.
  - Six separate BF16 projections (`wq`, `wk`, `wv`, `wgate`, `wdecay`,
    `wbeta`) re-read the same normed input; `wo` separate; conv/recur/gate
    are 5 sequential kernels per GDP block. Projections are 48.6% of active
    decode bytes (`3.95 GiB/token`) and need coalesced vector GEMV/GEMM plus
    batching/fusion.
- **Indexer / sparse attention** (`forward.cxx:1358–2290`):
  - `nemochonk_indexer_quant_q`, `indexer_k_cache`, `kv_cache` use
    `workgroup_size(1,1,1)` and loop tokens/128 dims scalar; q/k amax and
    quant two-pass scalar.
  - `indexer_scores` uses 256 groups, one group per token, scalar dot over
    all visible keys/4 heads; at long context O(N²) and no tiling/WMMA.
  - `indexer_select`: workgroup 256 with shared 2048×u64 bitonic network (66
    unrolled bitonic passes, each a barrier + global/workgroup exchange) for
    every token; for visible > 2048, 64 iterations of binary search over all
    keys with workgroup reductions + scan. Extremely expensive at prefill and
    at long-context decode.
  - `sparse_attention_scores/output`: 256 groups, one task per (token, head),
    inner loops over 2048 selected slots with scalar F8 loads and scalar
    dot/exp; `output` loops 2048 slots per dim with scalar F8×F32; no split-K
    / online softmax tiling / vectorization; no skip of -1-padded entries
    beyond `weight != 0`.
- **Wide residual / norms / activations**: 256 groups ×256 threads, per-token
  loops with scalar loads/stores; 9 separate read/write/relu/quant kernels
  per layer where fusion is obvious (wide read+norm, norm+MXFP8 quant,
  ReLU2+quant, wide write+next read).
- **Head**: BF16 `output.weight` [262144,3072] linear uses the same scalar
  per-output reduction (1.61 GB/token, 19.8% of active bytes); no coalesced
  vector GEMV or logits→sampling fusion; logits buffer allocated per span.
- **Workspace over-allocation**: `nemochonk_target_placed` allocates
  `scores = capacity × context × 4 B` (134 MiB at 1024×32K; **2 GiB** at
  2048×256K), `probs = capacity × 128 KiB` (128–256 MiB), route outputs
  `route_capacity × 3072 × 4` (~126 MiB at 1024 prefill), etc., per command
  invocation. The persistent `spill` buffer is sized to worst-case overflow
  `(min(capacity*10,512) - retained)` records: at prefill 1024/retained 64
  that is 448 × 3,342,336 B = **1.497 GiB** even for a 1-token decode (`workspace
  committed` observed 2.409 GB). Long-context preset risks pool pressure;
  buffers must be bounded by live rows/chunk size, staged per decode/prefill,
  or reused.
- **Every request replays the full prompt**: `chat_nemochonk.cxx:1657–1675`
  (`complete_text`) returns `reusable=0`; card sets `session_cache_capacity=0`,
  `prefix_cache_capacity=0`, `continuation_epochs=1`. Multi-turn requests pay
  full prefill each turn; session/prefix reuse is a later end-to-end win after
  core kernel throughput.
- **Auxiliary evidence**: duplicated E8M0/E2M1/MXFP8 helpers exist in
  `experts.cxx:19–73` and `forward.cxx:199–248`; keep them synchronized or
  deduplicate with differential tests. `.tmp/fetched/profile.irpf` (raw IREE
  HAL profile for 33 kernels) has never been decoded/summarized; per-kernel
  timing must be measured rather than inferred.

### 5. Command graph / launch overhead and lack of shape specialization

- `nemochonk_target_placed` unrolls 40 blocks and emits a long sequence of
  separate kernel/command launches per block (roughly 12–18 per block:
  wide reads, 6 GDP projections + conv/recur/gate/wo/write, or 10+ sparse
  indexer/attention/quant/linear kernels, expert cache prepare, GEMM1/GEMM2/
  combine, shared expert quant/linear/relu/linear, dense FFN, etc.) — on the
  order of **hundreds of launches per epoch/token**, all serial, with
  intermediate global-memory round trips. At ~7 tok/s decode the launch and
  synchronization overhead is a major fraction of each token.
- There is no stage specialization for decode vs prefill (upstream has
  T<16 decode/verify, 16–32, 32–128, 128–2560, 2560–4096, 4097–5632, mixed
  and multi-span stages; Qwen4/Qwen3 choose token cohorts/grids from live
  counts). `prepare.cxx` creates one target stage per prefill capacity; kernels
  use live epoch clamping but the same schedule/shapes for all token counts.
- No concurrent branches (Qwen3 `command.concurrent` shared/routed overlap) or
  overlap of expert fill with compute.
- `nemochonk_target_resident` currently only redirects to `placed` passing
  `parameters` as both `parameters`/`cold`; host_layers=0 path is not a
  performance path yet.

### 6. Precision/contract checks that must not be lost

- Current contract P1 is deliberately pinned:
  - native packed MXFP4 routed experts (E2M1 low/even + high/odd, E8M0 per 32,
    dynamic MXFP8 activations, F32 accumulation, clamped squared ReLU);
  - MXFP8 trunk modules prepared at load from BF16+F32 qscale (E4M3FN+E8M0);
  - unscaled BF16 weights for GDP, latent/router/up, indexer, norms,
    embedding/head; F32 head logits (`head_dtype=float32`, no soft cap/bias).
- **Do not** copy upstream `loom-fun` GGUF dequantization, `lm_head` Q4
  screening / shortlist approximations, or precision changes without explicit
  contract update and parity validation. Upstream's package is a different
  publisher artifact/quantization and its tradeoffs are not ours.
- Host fill must stay verbatim packed bytes (no per-token decode/repack);
  any lossless load-time layout transformation (e.g., K-major for zero-skip
  or scale packing) must preserve exact values and be tested differentially.

### 7. Validation and telemetry gaps

- `.5` (validation gate) is not complete. Current evidence is component-level
  unit/access-sanitizer (14 files/26 cases) + chat fixture token parity +
  partial short-chat HTTP smoke. Missing/weak:
  - full-model greedy output parity against a frozen golden/oracle and
    deterministic seeded repeatability (no expected outputs recorded for fixed
    prompts beyond smoke);
  - streaming SSE content/TTFT verification (recorded 9 events, empty text,
    suspicious 13 µs TTFT); tool-call/tool-result actual model behavior;
  - prefill boundary/capacity ± cases, long-chat 256K registration/memory,
    concurrent correctness, cancel/disconnect recovery content checks;
  - real `/v1/status` memory: host_bytes, reserved/committed/peak, workspace,
    cache extent, pool headroom; no OOM/elastic-spill checks;
  - no expert cache hit/miss/fill-byte telemetry or per-kernel profile saved
    reproducibly; no benchmark harness (fixed prompts, repeats/median, cold vs
    warm);
  - no compile-report check of warnings/errors on clean baseline after edits.
- The stopped agent's untracked `test/validate_real_server.py` is a useful
  starting point but is not committed/tested and its streaming parser/payload
  checks need repair.

### 8. Dirty work assessment (do not build on it blindly)

- `experts.cxx`: BF16 linear workgroup_size 256→32 — **reject/revert**. Less
  parallelism, no evidence.
- `forward.cxx`: expert GEMM chunk splitting — intermediate runs suggest decode
  rose from ~4.9 to ~7.0 tok/s, but multiple experiments were mixed and
  attribution is not isolated; it is still ungrouped per-route scalar, adds
  barrier-heavy per-chunk work, and has no unit/parity/sanitizer evidence on
  the dirty tree. Park/revert; re-evaluate only after route
  grouping/vectorization design.
- `test/validate_real_server.py` — keep as starting point for a proper
  benchmark/validation harness after review; do not count its current output
  as full validation.
- Preserve the agent's work in a stash/branch or diff file before restoring
  `0a240a5` as the optimization base; do not silently discard.

## Upstream `loom-fun` comparison

| Property | `loom-fun/NemoChonk-...-loom` @ `511734a` | Our port (`sources/nemochonk-loom`) |
| --- | --- | --- |
| Hardware | Strix Halo gfx1151, 123 W, 128 GiB unified memory, 228 GB/s | W7900 gfx1100, 204 W, 48 GiB GDDR6, PCIe Gen4×16, 128 GiB host |
| Checkpoint | Unsloth `UD-Q4_K_XL` GGUF (2 shards): MXFP4 routed experts + Q8_0 rest + F32 indexer proj, all resident (~52.9 GiB) | Mistral publisher safetensors: native MXFP8 trunk (E4M3FN/E8M0) + native MXFP4 experts + BF16 unscaled; 44.625 GiB host bank + 8.2 GiB resident dense |
| Placement | all resident in unified memory; no host cache | `prepare.host_parameter` host bank + per-layer GPU MRU cache/spill |
| Language/target | Loom IR generated by loom-skills; gfx1151 WMMA/FP16 low-level kernels | direct C++/loomcxx; GPU-agnostic with gfx11 specializations |
| Speculative/vision | MTP Q8_0 `draft` scope depth 7, adaptive/tree; Pixtral `vision` scope | optional `.8`/`.9` not implemented; core text only |
| Performance | 60–80 tok/s decode; 2.1–2.8K tok/s prefill; 165 tok/s 4-stream | 7 tok/s decode; 9–13 tok/s prefill baseline |

Transferable ideas (re-derive in our precision/placement):
- **Shape-specialized stages** and fixed-shape decode/prefill kernels; live
  token-count dispatch inside kernels without host readbacks.
- **Grouped MoE buckets** (`[expert, live, routes...]` records; decode rows=4,
  prefill rows=8–128; weight fragment decoded once per panel and applied to
  multiple routes; deterministic scatter/combine).
- **Packed decode/GEMV and WMMA prefill**: vectorized weight loads, subgroup
  dot/reductions, LDS staging, shared weight panels across routes/tokens,
  hoisted block-scale multiply, single-route/single-token fast paths.
- **Fused epilogues**: activation+quantize, norm+quantize, conv+gates,
  RMSNormGated, route combine, head/sampling; avoid global intermediate
  round-trips.
- **Cache/weight preparation**: lossless load-time transposition/packing for
  zero-skipping or scale packing (only with exact differential tests; our
  existing host records need not be repacked per token).
- **Validation methodology**: currency of fixed-shape correctness gates,
  token-by-token near-tie policy, repeat-determinism, stream/spec parity,
  memory/pool accounting, benchmark protocol with cold/warm and repeat medians.
- **MTP/vision**: upstream `nc_mtp*`/`nc_vision*` programs are useful later
  references for optional beads, not core optimization scope.

Do not transfer blindly:
- GGUF MXFP4 split-nibble/E8M0 layout and Q8_0/Q4_K dequant kernels (our
  packed expert layout is publisher-native; our dense is E4M3FN/E8M0 or BF16).
- All-resident memory assumptions / 128 GiB unified-memory budgets.
- Head pruning/quantization/screening approximations (`nc_head_screen_q4` etc.)
  that would violate our BF16 `output.weight` + F32 logits precision contract.
- gfx1151-specific low-level assembly / exact WMMA instruction sequences;
  keep gfx11 specializations isolated and portable fallback.

## Relevant prior-port techniques and measured evidence

- **Qwen4 host cache (closest prior)**:
  - flattened cache fill over `(miss, 16 KiB tile)` with `Int4` copies and
    tail loop; fixed a bug that only copied 1/4 of each record (65 tiles for
    1,048,832 B), measured ~68 GB/s fill; decode miss fill ~5.7 ms/token;
  - parallel 256-lane MRU planner/scan with packed counters (replaced serial
    scanning), one-owner determinism;
  - vectorized native FP8 expert math: route4, `F8x32` loads, `BFloat32`
    `dot2f`, lane-parallel F32 scales, scalar single-route fast path;
  - 8-wide BF16 dense cohorts (`Qwen4Batch8/Batch4`), target lane/reduction
    providers, single-token fast paths, vectorized head/logits;
  - fused epilogues (RMSNorm+quant, SwiGLU+quant, GDN gate+quant), concurrent
    shared/routed, QSA/GDN latent vectorization;
  - baseline `0.333 tok/s` prompt / `0.30 tok/s` decode -> warm `440.1 tok/s`
    prompt / `56.2 tok/s` decode (~1321×/187×; much of the gap was their
    analogous cache-fill/copy and per-output scalar bugs).
- **Qwen3-Coder-Next**:
  - token-grouped dense FP8 projections (4 tokens share weight+scale fragment,
    scalar fast path at 1 token) gave 1.25–1.47× dense speedups;
  - rows-8 shared-route expert records gave 1.38–1.54× expert speedups;
    single-route path preserved decode;
  - attention GQA-coalesced tiling/split-K gave ~18× decode/7× prefill;
  - hoisted reductions/fused epilogues and runtime-sized grids; pattern of
    strict exact/guard/differential tests + access sanitizer.
- **Qwen3.8 library**:
  - Flash-Next `expert_buckets`/`expert_matrix`: packed `[expert, live, ...]`
    records, 128-route mass matrix tiles, panel decode once per K block,
    masked inactive rows, cooperative scatter, pipeline depth 2;
  - shape-specialized decode/prefill stages (T=1/4/8/16, prefill TM32/64/128);
  - 27B demonstrates config/source parameterized matrix families and
    documented rounding boundaries.

## Minimum target on this card

Measurement contract: GPU 1 (`amdgpu://1`) single card, 204 W cap, no other
GPU load, one `loom-serve` instance, `short-chat` preset (rows=1, context
32768, prefill 1024, host_layers=28), greedy `temperature=0` (to avoid the
known Loom `min_p` ABI gap), fixed prompts, server already ready and warmed by
one request; report client `/v1/chat/completions` `timings` (exclude initial
queue/compile), median of ≥3 runs, cold vs warm separately; include memory
(`host_bytes`, reserved/committed/peak, cache extent), hit/fill counters and
commit/compile report.

**Minimum acceptable performance gate** (must be achieved with preserved
correctness/parity and no precision-contract change):

1. **Decode throughput ≥ 25 tok/s** (warm, rows=1, ≤2K context, greedy,
   64 generated tokens; currently ~7.0 tok/s). Stretch: ≥40 tok/s.
2. **Prefill throughput ≥ 300 tok/s** on a ~1,024-token prompt
   (TTFT/prompt_ms ≤ 3.4 s; currently 9–13 tok/s). Stretch: ≥600 tok/s.
3. **32K-context decode ≥ 20 tok/s** (same settings, after a warm 32K
   prompt; no OOM/elastic spill). Stretch: ≥30 tok/s.
4. **Memory fit**: `short-chat` and `long-chat` register `READY` with
   `host_layers=28`, host bank 44.625 GiB in 90 GiB GTT; device pool
   committed/peak under the 44 GiB budget; retained/quota choice justified by
   measured hit rate (explore retained≥200 if it fits and wins); no silent
   reduction in precision.
5. **Correctness**: all 14 GPU unit modules + access sanitizer pass; compile
   0 warnings/errors on `amdgpu:gfx11-generic` + `vm:core` controls;
   tokenizer/chat fixture 9/9; frozen greedy token output parity on the
   benchmark prompts; fixed-seed repeated determinism; streaming
   content/usage and tools/multi-turn smoke; comments/evidence in beads/docs.

These targets are conservative relative to the roofline (decode bounds
~30–34 tok/s cold/serial at 0% expert hit and ~67–106 tok/s with overlap/hits;
1K prefill bound ~1.5–1.7 s = ~600 tok/s if host records stream once) and leave
headroom for launch/workspace/real traffic. If measured effective PCIe/VRAM
bandwidth or routing hit rate invalidates the roofline, record the evidence
and ask the lead before revising targets.

## Recommended staged plan

### Phase 0 — Freeze clean baseline, correctness, instrumentation
1. Park/inspect the stopped agent's dirty changes (do not commit/use as base);
   restore `0a240a5` clean working tree (keep diff in a branch/stash for
   reference). Verify git status before proceeding.
2. Complete/fix the validation baseline: commit a reproducible
   `test/benchmark_real_server.py` (or extend `validate_real_server.py`) that
   starts `loom-serve` from an offline fetched card under `gpu-lock`, waits
   for ready, records `/v1/status` memory/registration/compile diagnostics,
   runs fixed greedy prompts (math/count/tools/multi-turn/stream/cancel) +
   long-context/prefill boundary cases, repeats for median, and records
   raw timings/outputs/pool/cache stats. Fix stream parser/content check.
3. Freeze golden parity fixtures from clean baseline for fixed prompts (greedy
   token IDs/content and optionally logits top-k checksums if feasible) plus
   all existing unit/sanitizer/chat/tokenizer checks; record exact baseline
   numbers for the target workloads.
4. Add/measure instrumentation: per-phase/kernel timing (loom profile or
   dispatch_complete), per-layer expert hit/miss/fill bytes and request
   timings, cold vs warm; measure actual routing locality across decode/prefill
   prompts. Do not tune quotas/prefetch before measuring.

### Phase 1 — Expert cache planner/fill + retention (low risk, high decode/TTFT impact)
1. Replace serial single-thread `nemochonk_expert_cache_plan` with a
   256-thread workgroup scan/MRU planner (Qwen4 pattern) or otherwise
   parallelize route dedup/LRU/victim selection while preserving directory
   semantics, spill mapping, one-owner determinism, commit-on-fill, poisoned
   hit invariants.
2. Rewrite `nemochonk_expert_cache_fill` as `(miss, 16 KiB tile)` tasks
   (204 tiles/record; `Int4` vector loads/stores; explicit tail-safe handling)
   so decode misses parallelize across many workgroups; keep verbatim packed
   bytes/scales; verify exact copy with poison/tail tests and microbench.
3. Tune `retained` (64 → 128/200 based on hit-rate + 44 GiB budget) and
   host_layers; keep option overrides tested. Defer prefetch/overlap until
   plan/fill are efficient, then evaluate next-layer prefetch/async overlap
   against measured PCIe time.
4. Gates: `expert_cache_test`/`storage_override_test` + new quota/tail/miss
   tests, access sanitizer; benchmark cold/warm prompt fill time and decode;
   cache hit/fill telemetry recorded.

### Phase 2 — MoE route grouping + vectorized MXFP4 expert math
1. Add expert route bucket/task table (`[expert/ordinal, live, routes...]`,
   immutable across GEMM1/GEMM2; decode rows=4/8, prefill rows=8/16/64;
   deterministic scatter/combine; single-route/token fast path).
2. Vectorize MXFP4 decode/GEMM without per-token repacking: vector nibble
   loads/unpack + E8M0 decode, block-32 activation/weight scales applied in
   lane-parallel F32, weight fragment reused across live routes, F32
   accumulation matching contract; fuse GEMM1 → clamped-ReLU2 → dynamic MXFP8
   quantize (keep sequential reference); vectorize/parallelize GEMM2 and
   combine; consider exact ReLU² zero-skipping as a later measured sub-step
   only after parity.
3. Ensure expert cache fills are reused across grouped routes (one fill per
   expert per cohort); keep packed record layout (lossless repack only if
   justified/validated).
4. Gates: `mxfp4_test`, `moe_expert_test`, oracle/guard/tail fixtures, full
   model greedy parity; microbench matrix/route shapes; benchmark decode
   (25 tok/s gate) and prefill (grouping cuts host traffic per token).

### Phase 3 — Dense/trunk kernels, fusion, launch/workspace reduction
1. Implement vectorized token-grouped BF16 and MXFP8 linear kernels with
   runtime-sized grids, 8/16-wide vector loads, subgroup dot/reductions,
   hoisted block-scale reductions; single-token GEMV fast path; decode vs
   prefill specializations (avoid static 256-WG under/over-fill).
2. Fuse obvious epilogues (wide read/norm; norm→MXFP8 quantize;
   clamped-ReLU2→quantize; shared/dense MLP; GDP projections consolidation;
   wide write/next read; head last-token/sampling path) while retaining
   sequential reference kernels for differential tests; preserve BF16/F32
   boundaries and F32 logits/head precision.
3. Parallelize router top-k (workgroup ≥32/64 lanes, no per-token single
   thread), norms/activations/embedding; size grids from live token counts;
   reduce command launches by grouping/fusing kernels per block; bound/reuse
   workspace buffers (`scores`, `probs`, route scratch, logits) using live
   chunk/live rows so long-chat doesn't allocate gigabytes per call.
4. Gates: `basic_ops`, `wide_residual`, `dense_ffn`, `head_sampling`,
   `mxfp8`/`bf16_linear` tests + sequential-vs-fused differential, sanitizer,
   parity, benchmarks; check compile report 0 warnings/errors.

### Phase 4 — GDP, sparse attention/indexer, long-context and tensorized paths
1. GDP: coalesce/transpose state layout for lane-contiguous loads, fuse
   q/k L2 norm + conv + gates + recurrence where possible, vectorize BF16
   projection GEMV/GEMM; implement chunked/blocked GDP prefill (WY/chunked
   delta rule as upstream/Qwen3.8) for compute efficiency; keep exact
   decay→3-update→read order and oracle parity.
2. Sparse MQA + DSA indexer: vectorized/tiled q/k quant/cache kernels;
   indexer scoring over visible keys with vector loads; replace per-token
   bitonic 2048 sort with efficient top-k (histogram/partial selection) for
   both visible≤2048 and >2048, preserving canonical tie/order; tiled/split-K
   sparse attention with vector F8 loads/online softmax; avoid padded 2048
   work for short contexts.
3. If baseline profile still shows compute-bound prefill after Phases 1–3,
   add isolated gfx11 BF16/WMMA panel paths for dense and grouped-expert
   GEMM with portable fallback; preserve accumulation-order/tolerance policy
   and differential tests; do not change precision/contract.
4. Gates: `gdp_test`, `attention_test`, `indexer_topk_test` + guard/boundary
   + sanitizer + full parity; 32K/256K capacity/memory validation; final
   benchmark at ≥ minimum target; update `docs/roofline.md` measured vs
   estimated, `docs/porting-notes.md` validation record/README; commit/push.

### Cross-cutting gates for every change
- GPU 1 single-card under `tools/gpu-lock`; 204 W cap; never GPU 0; do not
  re-enable `loom-serve-live.service`; `/archive` read-only; no Loom edits.
- Compile 0 warnings/errors (`amdgpu:gfx11-generic` + `vm:core`), unit suite
  + `--sanitizer=access`, tokenizer/chat fixtures, frozen greedy parity,
  streaming/tools/multi-turn smoke, memory/pool/ready status, benchmark with
  medians and cold/warm labels. No fabricated numbers; record commands.

## Open questions / risks for the fresh agent

- What is the real per-layer expert routing locality/hit rate at retained=64
  vs 200? Does routing skew or uniform? This determines whether decode target
  25 is cache-bound or VRAM-bound.
- Actual W7900 PCIe Gen4 DMA bandwidth for GTT host bank (measure; roofline
  assumes 28–31.5 GB/s raw).
- Are Loom's `workgroup_count`/stage configs able to express dynamic grids
  cleanly for live token counts without recompiling? Upstream uses fixed
  shape stages + live clamps; verify before designing shape families.
- Exact parity tolerance policy when replacing scalar F32 reductions with
  vector/subgroup reductions/WMMA; keep bitwise/differential references and
  document near-ties rather than silently drifting.
- Loom ABI gaps: `min_p` not accepted by text ABI 2 (upstream uses min_p
  0.005 recommended sampling; current presets omit min_p); record rather than
  altering Loom. Vision/MTP remain optional follow-ups; core optimization
  must not touch Loom or start `loom-serve-live.service`.
