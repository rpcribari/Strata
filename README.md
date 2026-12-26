# STRATAVEGA — THE ASTATINE BUILD
## Strata v0.2.43 + rp/MMQ on 4× MI50 (gfx906 / Vega 20)

**What this is:** the exact software running GOLEM (Ryan's 4× MI50
inference box) as of **2026-12-25**, and the instructions to rebuild it
from scratch. Successor to **Iridium r1** — and the proof that Iridium's
"Do not just upgrade" freeze was a build problem, not a destiny: the rp
prompt-speed routes that made Iridium fast now run on the current
upstream engine. Branch `port-rp-0243` = upstream Strata **v0.2.43** +
8 graft commits (the rp/MMQ route transplant into the new engine's own
prompt code, the MI50 staging-cap cure, the fused-QKV KV exemption) —
compiled with **clang 24** from **ROCm 10.1** on the community
[`mixa3607/rocm-gfx906:10.1-complete`](https://hub.docker.com/r/mixa3607/rocm-gfx906)
image.

Named for the rarest naturally-occurring element: unstable in nature,
pinned down here.

> **The routes are env-gated and default OFF.** Without the envs below,
> this is stock v0.2.43. With them, it is the fastest gfx906 build we
> have ever measured — and the engine keeps taking upstream merges
> again.

**Verified on GOLEM (4× MI50 32 GB, Threadripper 2990WX, 128 GB RAM),
same machine, same model, same prompts — probe definitions matter:**

| probe | Iridium r1 (old engine + rp) | v0.2.43 stock (fast lane) | **Astatine** |
|---|---|---|---|
| peak prefill (single 77,913-token prompt) | 2046–2110 tok/s | 1899 tok/s | **2105 tok/s** |
| decode (1,500-tok probe, first request on fresh load) | 143.8 tok/s | 141.9 tok/s | **143.7–148.3 tok/s** |
| MTP draft acceptance (same probe) | ~88 % | 95.5 % | **95.9 %** |
| 10-prompt deafness suite | pass | pass | **pass** |

A batch mode exists (`STRATA_DENSE_MMQ_SKIP=` empty): 2165 tok/s peak
prefill at −16 % decode — for prompt-crunching jobs, not chat.

## Real-world performance

Probes are one thing; this is the dashboard during a live session on
GOLEM (2026-12-25, 512K context at 45 % fill, Hermes chat traffic —
prompts of 230–250K tokens, mostly KV-reused):

![Astatine live on GOLEM](https://github.com/rpcribari/StrataVega/releases/download/v0.2.43-astatine/astatine-dashboard-2026-12-25.png)

**Average real-world decode: 80.7 t/s** across the 8 requests in the
log (range 65.9–92.8 t/s). Lower than the fresh-load probe above —
deep-context decode at 238K tokens is the honest number; the 143+ t/s
probe runs near-empty KV.

## Why this build exists (60-second saga)

The rp/MMQ routes were worth ~+31 % prefill on the old engine, and every
attempt to run them on newer engines produced a **prompt-deaf** model:
fluent English, prompt ignored. That symptom had a plausible story
(wholesale old prompt subsystem colliding with the new FP16 fast lane)
and it was **wrong on both counts**. The stack applied to v0.2.43 with
zero conflicts; the deafness was two ordinary bugs, and a third trap
hid in the benchmarking. The full post-mortem — four traps, each with
symptom, root cause, fix, and lesson — is
**[`docs/PITFALLS.md`](docs/PITFALLS.md)**. Short version:

1. **A route that silently never ran** — the compat build made host and
   HIP compilers disagree on C++ class layout; the enable flag read
   zero. Fix: `-DSTRATA_USE_HIP=1` on host TUs. Lesson: routes must
   print proof-of-execution banners; benches of silent fallbacks lie.
2. **The cure filed as poison** — an upstream staging-ring cap makes
   MI50's expert gather read never-DMA'd slots (fluent confabulation).
   Our old tree carried the revert; an audit dropped it as "suspicious
   local hack". It was load-bearing.
3. **A decode tax only a decode probe could catch** — fused `attn_qkv`
   tensors wrote K/V through int8-rounded activations, costing
   speculative-draft acceptance (−16 % decode at identical GPU cost).
   The KV exemption list predated fused QKV naming; it now includes it.
4. **Measurement machinery** — double-loaded GPUs, silent patch
   failures, decode probes behind KV-full benches, re-tagged upstream
   versions. All in the pitfalls doc.

## What you get over Iridium

- **The current upstream engine** (v0.2.43): months of fixes, the F16
  dispatch guards, Hy4.1-era model support — and future merges land
  without a porting hunt.
- **Equal speed on both axes** (table above) with **better draft
  acceptance** than anything this box has run.
- **Live A/B knobs**: every route is an env gate; batch mode is one
  line.

## Host services (install these before blaming the engine)

Unchanged from Iridium — the MI50 hardware layer still requires them;
full docs live on branch `ship1208-gu-lnt` under `docs/tuning/`:

1. **`mi50-tuning.service`** — PPTable profile (memory clock capped at
   **1080 MHz**, 225 W limit) + **DPM clock floor**
   (`power_dpm_force_performance_level=high` on the MI50s only, device
   `0x66a1`). Without the floor, bursty decode loses ~15 % to clock
   oscillation.
2. **`golem-fancontrol.service`** — chassis fans on the Super I/O
   headers, GPU-temp-linked, re-claiming manual mode every 5 s (the
   firmware reasserts smart-fan on its own schedule). On a 4-card bank
   the chassis flow decides sustained junction temps.

## Hardware envelope (read before anything else)

- **4× gfx906** datacenter cards (MI50 32 GB; MI60/VII should work,
  untested). ≥ 96 GiB aggregate VRAM, full model HBM-resident.
- **128 GB system RAM**; live working set ~69 GB. The model does not
  grow with RAM.
- **PPTable + 1080 MHz memory cap applied first.** No sub-timing
  tightening — this is the stability ceiling on used HBM2.
- **NUMA matters** on the 2990WX: pin to the RAM-bearing nodes
  (`--membind=0,2`, CPUs 0-15,32-47).
- Docker, `/dev/kfd` + `/dev/dri` exposed, `memlock` unlimited.

## Path A — use the prebuilt binary

1. Download `strata-v0.2.43-astatine-gfx906` from the
   [`v0.2.43-astatine` release](../../releases/tag/v0.2.43-astatine)
   and verify: `sha256sum` must equal
   `c70e094a069c03d306b3a170601a2339afa6e67823084abbaac0ed0874c3786a`.
2. Pull the community runtime image
   `mixa3607/rocm-gfx906:10.1-complete` (we do not host a container)
   and add the serve wrapper's Python deps.
3. Get the model data (below), set the **required env** (below),
   launch with the arg line (below).

## Path B — build from source

```
git clone -b port-rp-0243 https://github.com/rpcribari/StrataVega astatine
cd astatine
bash build_rp.sh        # dockerized, ccache; ~25 min cold, ~6 min warm
```

Recipe points, each earned (see `docs/PITFALLS.md` before changing
anything):

- `-DSTRATA_USE_HIP=1` **must reach the host compiler** for engine TUs
  (Trap 1 — without it the routes silently never run).
- `-DSTRATA_MMQ=ON -DSTRATA_MMQ_KQUANTS=ON`, native experts on, gfx906
  arch target, clang 24 at `/opt/rocm/llvm/bin`, Release build.
- Build inside the **10.1** image: the ROCm 10.3 `lld` crashes on
  gfx906 device code.
- The staging-cap cure commit (`gfx906 graft: keep pre-74b5ae982 MMQ
  group staging cap on MI50`) is load-bearing on the fast lane.

## Model data

All from Hugging Face
[`unsloth/Qwen3.8-Flash-Next-GGUF`](https://huggingface.co/unsloth/Qwen3.8-Flash-Next-GGUF):

- `UD-IQ4_XS/` — the 3-shard GGUF
- `MTP/` — the MTP draft layer (keep it; it is the decode speedup)
- `mmproj-F16.gguf` — vision projector (optional vision encoder)

Build the expert pack from shard 1 (needs numpy):

```
python3 tools/iq_pack.py --gguf <path>/Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00003.gguf \
  --out ~/Strata-data/packs/ud-iq4_xs --experts-bin
```

`--experts-bin` is required with `STRATA_ARENA_MMAP=1` (which we run).
A learned expert profile (regenerated from live traffic) beats the
starter pack; see `tools/collect_profile_traces.py`.

## Serve

Production arg line (Dec 25, paths generalized):

```
--pack .../packs/ud-iq4_xs --native .../Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00003.gguf
--expert-profile .../expert-profile-learned.bin --expert-cache auto
--prefill auto:16384 --spec 4 --mtp .../mtp/rt
--max-context 524288 --rope-scaling yarn --rope-scale 2
--kv int8 --kv-resident 32768 --conversation-cache-mib 40960 --conversation-cache-slots 8
--pipeline-windows 2 --trim-stage-weights --aux-cpus auto
--spec-min-p 0.75 --prefill-pipe 350 --mtp-hnorm stream
```

**Required env:**

- **The routes (this build's reason to exist):**
  `STRATA_HIP_PROMPT_F16=1 STRATA_PF_RP=1 STRATA_DENSE_MMQ=1
  STRATA_DENSE_RP=1 STRATA_MMQ_KQ=1`
  — the KV exemption protecting decode is compiled in
  (`attn_k.`, `attn_v.`, `attn_qkv.`); override with
  `STRATA_DENSE_MMQ_SKIP=`.
- `HSA_OVERRIDE_GFX_VERSION=9.0.6`
- `HSA_USERPTR_FOR_PAGED_MEM=0` and `HSA_SVM_FOR_PAGED_MEM=0` —
  REQUIRED on ROCm 10.1.
- `STRATA_ARENA_MMAP=1`, `STRATA_ENGINE_READY_S=2400`
- Attention knobs: `STRATA_GFX906_ATTN_QUERY_SWIZZLE=1`,
  `STRATA_GFX906_ATTN_REDUCE12=1`, `STRATA_ATTN_MERGE_V2=1`
- Decode: `STRATA_MMVQ_WAVE_R=2`, `STRATA_EXP_MODE=8`,
  `LD_BIND_NOW=1`, `GPU_PINNED_MIN_XFER_SIZE=1000000`,
  `STRATA_DECODE_TIMING=1`
- `STRATA_PIPELINE_DEBUG=1` — **gate**: every `STRATA_PIPELINE_*`
  variable is silently ignored without it.

**Proof the routes are live:** the engine logs one-time banner lines
(`dense MMQ on`, `repacked GEMM`). If they are absent from the log, the
speed code is not running — do not trust the bench. Our production
cutover script refuses to finish without them.

## Verify

After any bounce, in this order:

1. **Deafness suite** — 10 prompts at 200–1024 tokens checking the
   model reads the prompt (a confabulating engine passes
   `completion_tokens > 0`; this has bitten us).
2. **Content gate** — exact-answer sentinel + arithmetic + multi-turn
   recall (`content_verify.py`).
3. **Decode probe FIRST on a fresh load** — a full KV cache from a
   preceding prefill bench under-reads decode badly.
4. **Peak prefill** — one long prompt (~78K tokens); short prompts
   under-measure.
5. **Route banners present in the log.**

Bench probes must replicate the real request body (stream,
include_usage, `"reasoning_effort":"none"`) or you will count reasoning
tokens and chase ghosts.

## Pitfalls

The porting saga: [`docs/PITFALLS.md`](docs/PITFALLS.md) (four traps,
each with the confident wrong conclusion it produced).

Operational, inherited from Iridium and still true:

1. `--group-add render` **by name** fails intermittently in dockerd —
   resolve the GID (`getent group render | cut -d: -f3`).
2. Never run a second engine while one serves traffic; and when
   swapping challengers, **wait for VRAM to actually free** — two
   engines on one MI50 produce fake deaf verdicts.
3. The engine reads its config only at launch.
4. Temp-0 golden parity drifts across restarts (warm cache state) —
   gate bounces on content verification, never on cross-restart text
   equality.
5. **Never run `rocprofv3` in launch mode against the serving stack** —
   it deterministically kills the engine. Profile off-prod only.
6. `pgrep -f` / `pkill -f` self-match in wrapper shells — bracket
   patterns (`[r]ace_lnt`).
7. All `STRATA_PIPELINE_*` knobs need `STRATA_PIPELINE_DEBUG=1`.
8. Env gates only, default off, `"0"` means off — a route forced on
   with `setenv()` in code lies to every A/B test, including the one
   you are running right now.

## Rollback reference

- **Previous champion: Iridium r1** — release `iridium-r1`, branch
  `ship1208-gu-lnt` (old engine + rp stack). Binary + config backups
  live on GOLEM; the cutover run log documents the swap and
  auto-rollback gates.
- Older crown: platinum-r101 / r101b (v0.2.14.1 / v0.2.29 grafts).
- The abandoned Dec 23 v0.2.29 rebase (`graft-0241-rebase-1224`) is
  superseded by this branch — its nonsense-output symptom is Trap 2 in
  `docs/PITFALLS.md`, now understood and cured.

---

<sub>This is **StrataVega** — the gfx906 hardware fork of [**Strata**](https://github.com/Niko1221/Strata)
(Niko1221), MIT licensed — upstream is the real project; we teach its
engine to love eleven-year-old datacenter GPUs. Model weights per
upstream model cards. Built with the community
`mixa3607/rocm-gfx906` images.</sub>
