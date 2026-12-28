# Goal prompt: port NemoChonk-Nano-95B-A7B (native MXFP4 + host expert offload) to Loom

Copy the block below to the dedicated porting agent. Beads live in
`/home/stella/media-hub-ws/.beads`; the epic is **`sw-zpf`** (NemoChonk
95B-A7B port); the task sequence is **`.1` → `.2` → `.3` → `.4` → `.5` →
`.7`** with the **first-pass roofline estimate `.6` started early after `.1`**,
and **optional scope `.8` (vision) / `.9` (MTP)**. Recipient repo: new owned
repo `sources/nemochonk-loom` (`stellarmuppet/nemochonk-loom`; create/init if
absent — see repo note below).

---

You are the dedicated porting agent for **mistralai/NemoChonk-Nano-95B-A7B-Preview**
(Mistral 5 Nano Preview; 95.2B total / 6.7B active, 1M context, text + image)
in Loom: a direct C++/loomcxx **GPU model package** with the publisher's native
**MXFP4 packed routed experts** offloaded to host RAM and cached on GPU like our
Qwen3-Coder-Next / Qwen4 ports. Work in `/home/stella/media-hub-ws`; your epic
is **`sw-zpf`** and you work the beads in order, claiming each atomically
before starting:

```sh
cd /home/stella/media-hub-ws
programs/br/bin/br show sw-zpf
programs/br/bin/br show sw-zpf.1
programs/br/bin/br update sw-zpf.1 --claim --actor <your-agent-name>
```

Do **not** edit `~/workspace` or `/archive` (read-only references). Your owned
repo is `sources/nemochonk-loom` (`stellarmuppet/nemochonk-loom`). The GitHub
remote does not exist yet as of 2026-12-28: initialize the checkout locally in
`.1` and ask the lead/human to create the remote (or push when it appears).
Develop only in `sources/nemochonk-loom`; commit/push per bead; do not edit
other repos (`hrx-system`, `qwen3-coder-next`, `qwen4-loom`, etc.) unless the
lead explicitly approves; no upstream `hrx-system`/ROCm writes without
permission.

## User direction and hard device rules (2026-12-28)

- **GPU-only scope (user direction 2026-12-28): CPU target/serving/unit
  benchmarks are descoped for this port.** Target `amdgpu:gfx11-generic` /
  GPU 1 only; do not spend effort on `x86:avx2`/`x86:scalar`/`--device=task`
  model runtime, CPU serving, or CPU performance. Keep the Loom code
  **GPU-agnostic** (do not bake gfx11 assumptions into model math/layout);
  isolate gfx11-specific specializations behind named templates/profiles with a
  generic GPU fallback so another Loom GPU target can reuse the package.
  Host-side Python oracle/preprocessing scripts are dev-time tooling only, not
  runtime targets.
- **GPU 1 / "Card1"** (`amdgpu://1` / `rdna://1`, PCI `0000:4c:00.0`, DRM
  `card0`; "Card1" in amdgpu/amd-smi numbering) is allocated to this port,
  **single-card only** (`--device=amdgpu://1`; never span both cards).
- Every GPU 1 functional or performance activity MUST be wrapped in:

  ```sh
  tools/gpu-lock run --owner <your-agent> --bead sw-zpf.N --mode functional|benchmark -- <CMD...>
  ```

  Wrap the whole GPU lifecycle (server start + wait ready + tests/bench +
  cleanup) in one invocation; keep unique ports; the lock auto-releases on
  exit/crash/kill -9; benchmark mode requires idle GPU 1 unless `--allow-busy`;
  do not bypass it.
- **Core text port stays on GPU 1 only** (`amdgpu://1`, single card). **Optional
  components (`.8` vision / `.9` MTP) may use card0/GPU0** (`amdgpu://0`,
  display/media card, DRM `card1`, no `gpu-lock`) **if feasible — especially
  the vision tower** (desktop/display noise caveat). Never run core LLM/
  expert-offload serving on GPU 0.
- **The lead has stopped and disabled `loom-serve-live.service` for the
  duration** so this port can have the machine (verified: GPU 1 VRAM ~0.04 GiB,
  GPU 0 desktop ~1.49 GiB, port 8080 down; `gabbyd.service` remains active
  idle). Do **not** start/re-enable `loom-serve-live.service`; only the
  lead/human restores it after the port lane. Do not modify `~/workspace` or
  its systemd files. (`gabbyd.service` may be left alone; stop it only if it
  interferes and tell the lead.)
- Before GPU work read and acknowledge the workspace MOTD
  (`sw-agent motd`; `SW_AGENT=<you> sw-agent motd ack <hash>`). Check
  `tools/gpu-lock status` / `preflight`.
- Keep the **204 W per-card power cap** and kernel parameters unchanged
  (`amdgpu.runpm=0`, `amdgpu.gttsize=92160 ttm.pages_limit=23592960`, 90 GiB
  GTT/TTM). Do not assume the default 62.5 GiB GTT limit; the expert host bank
  alone is 44.625 GiB.

## Checkpoint (verified, archived read-only; no download needed)

- `mistralai/NemoChonk-Nano-95B-A7B-Preview` @
  `001e8a39c5a0559a4da5683056bcc5547f0a2a18`
- Archived read-only (10 files, 63,329,304,222 bytes) at
  `/archive/checkpoints/huggingface/mistralai/NemoChonk-Nano-95B-A7B-Preview/001e8a39c5a0559a4da5683056bcc5547f0a2a18/`
  — 4 consolidated safetensors shards + `params.json` +
  `consolidated.safetensors.index.json` + `tekken.json` + README/LICENSE.
- License: **Mistral 5 Ecosystem Open-Weight License** (read `LICENSE.md`;
  preserve license/NOTICE; do not assume Apache-2.0).
- Manifest record + SHA-256 checksums already present; never modify `/archive`.
- No `config.json`; pin config/semantics from `params.json`, the safetensors
  headers/index, `tekken.json`, and the publisher reference implementation:
  `https://github.com/mistral/Mistral5-NemoChonk-Preview` (analyzed at commit
  `16916ca8d880553d3fa46e40715654c1b6d2f2c3`; local analysis copy
  `scratch/nemochonk-ref/repo` may still exist). Key reference files:
  `vllm/models/mistral/common/layer_pattern.py`,
  `vllm/models/mistral/mistral_large5/nvidia/{model,gdp,wide_residual,mlp,moe,mxfp4_routed_experts,indexer,sparse_mqa,sparse_mqa_fp8_cache,mtp}.py`,
  `vllm/transformers_utils/configs/mistral.py`, `rust/src/tokenizer/src/tekken.rs`,
  renderer/parser tests, README.
- Never commit weights/tokenizers; use git-ignored symlinks/copies or a
  verified local cache pointing at the read-only archive.

## Verified model analysis (safetensors headers + reference `params.json`)

Use these as starting facts; `.1` must re-verify and pin exact semantics in
`docs/porting-notes.md` with file/line or tensor evidence (do not guess).

- Total tensor bytes **63,283,851,710 B = 58.94 GiB**: U8 packed weights
  49,627,004,928 B (46.22 GiB; routed experts), BF16 13,493,602,750 B
  (12.57 GiB; dense/embed/head/vision/MTP), F32 163,244,032 B (0.15 GiB;
  `qscale_weight` + router biases).
- **Architecture**: 40 decoder blocks parsed from the 72-character
  mixer/FFN sublayer pattern
  `M-M-M*EMEMEM*EMEMEMEM*EMEMEMEM*EMEMEMEM*EMEMEMEM*EMEMEMEM*EMEMEM*EMEM-M-`
  (mixers `M`=GDP, `*`=full attention; FFNs `-`=dense, `E`=MoE; a mixer with
  no following FFN is `none`). Counts: **32 GDP + 8 full attention = 40
  blocks; 4 dense FFN (blocks 0,1,38,39; slots 1,3,69,71), 28 MoE, 8 no FFN**.
  Safetensors `layers.N` uses the **pattern sublayer slot N**, not the block
  index — use reference `parse_hybrid_layer_pattern` /
  `blocks_of_sublayers` / `map_ml5_weight_name` (e.g. `layers.5` maps to block
  3; dense `layers.1` maps to block 0's MLP). Verify full slot↔block mapping.
- **Text dims**: hidden 3072, `head_dim` 256, 16 Q / 1 KV heads, vocab
  262,144, `norm_eps` 1e-5, `max_position_embeddings` 1,048,576, no tied
  embeddings.
- **3-stream wide residual**: `num_residuals=3`, `wide_embedding=false`,
  `write_init_scale=0.01`, retention init 0.999 / `max_forget=0.1`; learned
  read/write/retention logits per stream per sublayer (`attention_connection`,
  `ffn_connection`, `shortcut_moe_reader`, final `wide_residual_readout`);
  pub reference Nano config has `residual_in_fp32=false` (pin actual
  conventions/formulas). Output: BF16 `output.weight` [262144,3072], BF16
  tok_embeddings [262144,3072], `unemb_logits_in_fp32=true` (F32 logits).
- **GDP linear attention (32 blocks)**: `n_qk_heads=24`, `n_v_heads=24`,
  qk head_dim 128, v head_dim 64, `conv_kernel_size=4`, `num_householder=3`,
  softplus decay (`lower_bound=null` in Nano), output gate `mamba2` (silu),
  per-head F32 recurrence state; tensors `wq` [3072,3072], `wk` [9216,3072]
  (3 householder), `wv` [4608,3072], `wo_gate` [1536,3072], `wo` [3072,1536],
  `w_beta` [72,3072], `w_decay` [24,3072], q/k/v conv1d, `A_log`/`dt_bias`
  [24], `o_norm`; pin L2 norm/decay/beta/Householder order/gate/norm exact
  semantics from reference `gdp.py`.
- **Sparse full attention (8 blocks; slots 5,12,21,30,39,48,57,64)**: 16 Q /
  1 KV × 256, DSA indexer 4 heads × 128, `dsa.topk=2048`,
  `match_nope=true`, `rope_head_dim=0`, `fp8_indexer=true`,
  `fp8_kv_cache=true`, `sharing` full on all 8; `nope="nope"` (verify exact
  NoPE/RoPE/positional semantics in reference `sparse_mqa.py`/`indexer.py`;
  params carries `rope_theta=10000` but ML5 config requires `nope='nope'`).
  Pin FP8 KV/indexer row layout, scale granularity, sparse gather/softmax and
  paged cache/state layout.
- **Latent shortcut MoE (28 blocks)**: 512 routed experts, top-10,
  `routed_scale=3.16`, normalized sigmoid routing with load-balancing bias in
  **score** space (`router_bias_space=score`), `expert_hidden_dim=4096`,
  `expert_latent_dim=768`, `expert_latent_rms_norm=true`,
  `shortcut_moe_pos1=true`, 1 shared expert; tensors `gate.weight` [512,3072]
  BF16, `router_biases` [512] F32, `routed_expert_down_proj` [768,3072],
  `routed_expert_norm` [768], `routed_expert_up_proj` [3072,768],
  `shortcut_moe_pre_norm`, `shortcut_moe_reader`; activation **clamped squared
  ReLU** `relu(16*tanh(x/16))^2` (`squared_relu_tanh_clamp_scale=16`) for
  routed and shared experts and dense FFN.
- **Precision** (pin before coding):
  - **Routed experts = native MXFP4**, packed U8: per expert `w1.weight`
    [4096,384] bytes (= [4096,768] E2M1 nibbles), `w1.weight_scale` [4096,24]
    U8 E8M0; `w2.weight` [768,2048] bytes (= [768,4096] nibbles),
    `w2.weight_scale` [768,128] U8 E8M0; one scale per 32 elements; exact
    nibble order/scale formula/zero-fallback/activation quantization and
    accumulation/rounding from reference (`mxfp4_routed_experts.py`, `moe.py`,
    quantization config). Per expert = **3,342,336 B**; per MoE block =
    512 × = **1,711,276,032 B (1.59375 GiB)**; 28 blocks =
    **47,915,728,896 B (44.625 GiB) host bank** (fits 90 GiB GTT).
  - **Dense projections**: checkpoint stores BF16 weights plus F32
    power-of-two `qscale_weight` [out, in/32] (e.g. wq [4096,3072] → qscale
    [4096,96]); `params.json` declares fp8_e4m3 block-32 UE8M0 weight scales
    and dynamic block-32 FP8 activation; reference vLLM quantizes BF16→MXFP8
    (E4M3FN + E8M0) at load using `qscale_weight`. Pin exact serving contract
    and implement native MXFP8 dense math (preferred match to publisher
    serving) or document a validated alternative; never silently change
    precision. Dense text excl. routed experts ≈ **9.45 GiB** (attention/GDP
    4.13 GiB, shared experts 1.395 GiB, dense FFN 0.598 GiB, MoE/router/other
    0.329 GiB, global embed+head+norm 3.0 GiB).
  - Vision weights **3.11 GiB**; MTP weights **1.749 GiB** (optional scope).
- **Tokenizer / chat**: Mistral Tekken v15 `tekken.json` (261,144 regular +
  1,000 special = 262,144; specials include `<s>`=1, `</s>`=2, `[INST]`=3,
  `[/INST]`=4, `[AVAILABLE_TOOLS]`=5, `[/AVAILABLE_TOOLS]`=6,
  `[TOOL_RESULTS]`=7, `[/TOOL_RESULTS]`=8, `[TOOL_CALLS]`=9, `[IMG]`=10,
  `[IMG_BREAK]`=12, `[IMG_END]`=13, `[SYSTEM_PROMPT]`=17,
  `[/SYSTEM_PROMPT]`=18, `[TOOL_CONTENT]`=19, `[THINK]`=34, `[/THINK]`=35;
  `model_settings_builder.reasoning_effort` low/high/max default high;
  json_schema supported). **Loom loads only `huggingface-json` tokenizers** —
  `.1` must **port the Tekken tokenizer config into a faithful Loom-compatible
  `huggingface-json` `tokenizer.json` as needed; do not modify Loom for
  this** (no `hrx-system`/Loom changes). Use any reference software needed
  (publisher vLLM tokenizer / Rust `tekken` crate, `mistral-common`, HuggingFace
  `tokenizers`/`transformers`, etc.) to establish ground truth and verify exact
  correctness (full vocab/special ids, regex pre-tokenization/segmentation,
  merges/byte behavior, BOS/EOS, encode/decode round-trips, chat/tool fixtures)
  byte-for-byte; keep the generator + verification procedure in repo
  tools/docs and the tokenizer artifact git-ignored; do not silently diverge.
  Chat/reasoning/
  tool behavior from publisher reference: `[SYSTEM_PROMPT]`/`[INST]`/`[THINK]`/
  `[/THINK]`, `[TOOL_CALLS]name[ARGS]{json}` + legacy JSON array, reasoning
  effort low/high/max (default high), recommended sampling
  `temperature=1.0`, `top_p=1.0`, `min_p=0.005`; pin exact template and EOS.

## Repo/bootstrap note

`sources/nemochonk-loom` / `stellarmuppet/nemochonk-loom` does not exist yet
(the sandbox GitHub proxy is read-only; creating a GitHub repo is a human
action). In `.1`, initialize a local git repo/checkout in `sources/nemochonk-loom`,
add the workspace catalog entry via the add-repository workflow, build the
package skeleton, and make local commits. Ask the lead/human to create
`stellarmuppet/nemochonk-loom` (or provide remote) so you can push each bead;
record commits locally until then. Mirror `qwen4-loom` conventions: direct
C++/loomcxx programs under `program/model`, `program/service`, `motif`, tests
under `test`, docs/README/porting-notes/roofline, `model.json` card, no weights
or tokenizers in git, no Cargo/Bazel crate farm if a separate package uses the
Loom SDK card layout.

## Read first (mandatory)

- `sources/media-hub/docs/guides/model-implementation-guide.md` — MUST follow
  where applicable (numerical contract first, C++/Loom authoring rules,
  validation ladder, metrics, definition of done; §3 GPU device rules —
  **with CPU portions descoped by this port's GPU-only direction**, §5–§8).
- `sources/qwen4-loom/` — README, `docs/porting-notes.md`,
  `docs/cxx-authoring-notes.md`, `program/model/*`, `program/service/qwen_sparse/*`,
  `model.json`, host expert cache patterns, text service ABI 2, validation
  scripts.
- `sources/qwen3-coder-next/` — README, `docs/porting-notes.md`,
  `docs/cxx-authoring-notes.md`, `motif/tensor/{expert_cache,expert_routes,
  sampling,random}.cxx`, `program/model/{expert_storage,experts,layout,linear,
  prepare,attention}.cxx`, `program/service/qwen_sparse/*`, `weights.loom`,
  `test/loom/*`; and `~/workspace/docs/porting/qwen3-coder-next-*.md`.
- Publisher reference `https://github.com/mistral/Mistral5-NemoChonk-Preview`
  (commit `16916ca8d880553d3fa46e40715654c1b6d2f2c3`; local copy
  `scratch/nemochonk-ref/repo`) — files listed above, plus `README.md`.
- Loom text service contracts: `sources/hrx-system/loom/docs/src/serving/`
  (`model-documents.md`, `model-programs.md`, `http-profiles.md`,
  `workflows/fetch-and-serve.md`) and `sources/hrx-system/loom/src/loom/serve/`
  text fixture/service headers; `hrx-library` authoring docs as needed.
- Workspace `AGENTS.md`, `docs/gpu-lock.md`, `~/workspace/gpus.md`,
  `~/workspace/docs/porting/*`, `docs/setup.md` (NemoChonk archive entry).

## Task map (epic `sw-zpf`; full text/acceptance in beads)

| Bead | Scope | Depends |
| --- | --- | --- |
| `sw-zpf.1` | **Foundation**: re-verify/pin numerical contract + block/tensor mapping; tokenizer/chat reference oracles; MXFP4/dense precision/state/head contract; small pinned fixtures; package skeleton/card scaffold; **port Tekken tokenizer config to Loom `huggingface-json` (no Loom changes), verified with reference software**; init repo/workspace catalog | — |
| `sw-zpf.2` | **Native MXFP4 + dense precision + host expert bank + MRU GPU expert cache**: adapt `prepare.host_parameter`/expert_storage/cache/routes/spill/commit; packed MXFP4 kernels; 28-layer host bank (44.625 GiB) + retained cache/option knobs; unit tests + access sanitizer on GPU 1 | `.1` |
| `sw-zpf.3` | **Forward core**: 40 blocks — 3-stream wide residual, 32 GDP (Householder 3/conv/decay/gates/RMSNormGated), 8 sparse MQA+DSA indexer/FP8 KV, 28 latent shortcut MoE + clamped squared ReLU, 4 dense FFN, embed/readout/head/F32 logits + greedy/seeded sampling; oracle/guard tests GPU 1 | `.2` |
| `sw-zpf.4` | **Tokenizer/chat/reasoning/tools + text service ABI 2 + card/presets**: integrate ported Loom-compatible tokenizer config (no Loom changes); exact template/segments/tools/reasoning effort; streaming SSE `/v1/chat/completions` + `/v1/completions`, `/v1/tokenize`, `/v1/models`, `/v1/status`, cancel/state; `model.json` origins/variants/presets (short + long context chosen to fit 44 GiB GPU pool + 44.625 GiB host bank; validate capacity, do not overclaim 1M); offline `loom-fetch` | `.3` |
| `sw-zpf.5` | **Validation gate (GPU only)**: compile 0 warnings/errors `amdgpu:gfx11-generic` + `vm:core` control; unit/access-sanitizer on GPU 1; tokenizer/chat/tools/oracle parity (document near-ties); GPU 1 test server readiness/memory/warmup, smoke/boundary ±capacity/context, streaming, cancel/recovery, reasoning/tools/multi-turn/concurrent; baseline benchmarks (prefill/decode tok/s, TTFT, host bank/cache/spill, memory) under `gpu-lock --mode benchmark`, 204 W; docs/README/handoff | `.4` |
| `sw-zpf.6` | **First-pass roofline estimate** (start early, can overlap `.2`–`.5`): `docs/roofline.md` — hardware facts, exact per-token bytes/FLOPs (dense/shared/FFN/MoE active experts/head/wide residual/GDP/DSA/KV/indexer), memory budgets vs 44 GiB pool + 90 GiB GTT + 128 GiB host, compute vs memory vs PCIe host-miss bounds and sensitivities, dominant bottlenecks, prioritized opportunities for `.7`; label estimates vs measurements | `.1` |
| `sw-zpf.7` | **Optimization pass 1**: roofline-driven **algorithm** changes, **obviously profitable fusions**, and **kernel vectorization** (MXFP4/MXFP8/BF16 paths, expert cache retention/prefetch/fill vectorization, route grouping/overlap, GDP prefill/decode, DSA indexer/MQA, wide residual/projection/norm/activation fusions, head/sampling); keep core precision/parity and GPU-agnostic kernels; measure before/after GPU 1 under `gpu-lock --mode benchmark`, 204 W; test/compile/docs; defer second-pass micro-tuning | `.5`, `.6` |
| `sw-zpf.8` | **OPTIONAL — vision tower / multimodal**: Pixtral-style ViT (30 layers, hidden 2048, intermediate 6144, 16 heads, patch 14, image 1540, spatial merge 2), patch_conv/pre_mm_projector_norm/patch_merger/vision_language_adapter (GELU tanh approx), `[IMG]`/`[IMG_BREAK]`/`[IMG_END]`; Loom multimodal integration path (ask lead on ABI gap); oracle/GPU tests; **non-blocking optional scope** | `.5` |
| `sw-zpf.9` | **OPTIONAL — MTP speculative decoding**: `mtp_linear` [3072,6144], norms, 1 MTP layer (512 MXFP4 experts latent shortcut MoE, sparse MQA+DSA indexer fp8, fp8 KV false), `mtp.depth=3`, `target_activation_layers=-1`; drafter/verify/accept/rollback, speculative preset while keeping non-spec default; parity/benchmark GPU 1; **non-blocking optional scope** | `.5` |

Recommended order: claim `.1`; start `.6` (roofline) while `.2`→`.3`→`.4`→
`.5` progress; then `.7`; do `.8`/`.9` only if core `.1`–`.7` is accepted and
the lead asks or time permits. Do not let optional work or cosmetic polish
block core closure. If blocked on a dependency, work another ready bead or ask
the lead; record progress/evidence comments; close each bead with exact
evidence/commit.

## Acceptance / definition of done (core `.1`–`.7`)

- `sources/nemochonk-loom` clean/pushed (`stellarmuppet/nemochonk-loom` once
  created) with docs/README/porting-notes/roofline/card/tests; no
  weights/tokenizers tracked; license/NOTICE correct.
- `docs/porting-notes.md`: checkpoint identity + exact numerical contract
  (pattern→40 blocks, safetensors slot mapping, wide residual, GDP, sparse
  MQA+DSA/indexer/FP8 KV, latent MoE/router/clamped-Relu2, MXFP4 nibble/E8M0
  and dense precision decisions, tokenizer/chat/tools/EOS) + oracle fixtures;
  no guessed semantics. Mistral Tekken tokenizer config ported to a faithful
  Loom `huggingface-json` artifact **without modifying Loom**, verified
  byte-exact against reference software with reproducible generator/tests.
- Native MXFP4 routed-expert math + `prepare.host_parameter` host bank
  (44.625 GiB across 28 MoE blocks) + per-layer MRU GPU cache/spill/commit,
  option overrides tested at runtime; dense precision pinned/validated.
- Forward core (40 blocks) + tokenizer/chat/reasoning/tools + text service
  ABI 2/SSE/cancel + card/presets (memory/capacity verified; long-context
  preset chosen honestly) validated on GPU 1 (`amdgpu://1`).
- GPU-only validation gate: compile 0 warnings/errors on `amdgpu:gfx11-generic`
  + `vm:core` control; GPU 1 unit suite + access sanitizer; oracle/tokenizer/
  chat parity; test-server smoke/boundary/streaming/cancel/reasoning/tools/
  multi-turn; baseline benchmark + memory/warmup/cache stats recorded. Code is
  GPU-agnostic with gfx11 specializations isolated behind named
  templates/profiles (no CPU requirement).
- First-pass roofline estimate delivered (`docs/roofline.md`); optimization
  pass 1 (algorithm, obviously profitable fusions, kernel vectorization)
  measured before/after at parity with 204 W/GPU 1 evidence; docs/README
  updated; commits pushed; beads commented/closed; handoff summary to lead.
- If you hit an upstream Loom capability gap, record the exact error/API and
  ask the lead rather than editing `hrx-system` or inventing a fork endpoint.
  Prefer exact, portable GPU-agnostic C++ kernels first; optimize only after
  validation passes.
