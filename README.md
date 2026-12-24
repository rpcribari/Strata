# THE IRIDIUM BUILD — Strata on 4× MI50 (gfx906)

**What this is:** the exact software + hardware configuration running GOLEM
(Ryan's 4× MI50 inference box) as of **2026-12-24**, and the instructions to
rebuild it from scratch. Successor to the Platinum r101 build: same graft
lineage, plus the adaptive-LNT kernel, the DPM clock floor, 1M-token YaRN
context, and the retuned speculation gate. Branch `ship1208-gu-lnt` =
tag `rp-graft-0214-pre-rebase-1208` (upstream Strata **v0.2.14.1** + 13 gfx906
graft commits: MMQ dense/expert repacks + the "rp" prompt-path stack, vendored
MIT code from mx-llama.cpp) + 1 kernel commit, compiled with the **clang 24**
bundled in **ROCm 10.1** on the community
[`mixa3607/rocm-gfx906:10.1-complete`](https://hub.docker.com/r/mixa3607/rocm-gfx906)
image.

> **Do not "just upgrade".** Upstream engines newer than the 0.1.52-era regress
> gfx906 ~40 %, and the v0.2.29 graft rebase (Dec 23) was tried and **abandoned**
> — it produced nonsense output. This frozen lineage is the build.

**Verified on GOLEM (4× MI50 32 GB, Threadripper 2990WX, 128 GB RAM):**

| probe | r101 (Dec 8) | Iridium (Dec 24) |
|---|---|---|
| decode_128 / decode_256 (bench_api.py) | 148–149 tok/s | **189.1 / 187.2 tok/s (+27 %)** |
| prefill_8192 | 1290–1305 tok/s | **1315 tok/s** |
| context | 262 144 (int8 KV) | **1 048 576** (YaRN ×4, int8 KV) |
| 440-tok essay wall (ms/tok) | — | 14.9 (Dec 24 AM) → **14.0** (Iridium) |

<p align="center"><a href="docs/tuning/iridium-monitor.png"><img src="docs/tuning/iridium-monitor.png" alt="GOLEM live monitor under real traffic: 102.8 t/s decode, 1940 t/s prefill, 72C max junction, 507 W, 69/126 GB RAM" width="520"/></a><br>
<sub>GOLEM under real traffic (Dec 24): 102.8 t/s decode mid-generation on a reasoning stream, 72 °C hottest junction with the chassis fans on the GPU-temp loop below, 507 W of 900 W, 69 GB RAM working set.</sub></p>

## Host services (install these before blaming the engine)

Two systemd units make the numbers above reproducible — full docs in
[`docs/tuning/`](docs/tuning/):

1. **`mi50-tuning.service`** (oneshot, `WantedBy=multi-user.target`) —
   re-applies the **PPTable profile** (`amd-tuning apply --profile
   safe-mi50.yaml` on all four GPUs: Uclk capped at **1080 MHz**, 225 W power
   limit pinned explicitly; the driver re-latches the factory PPTable at every
   boot, so this is not optional) **and the DPM clock floor**
   (`power_dpm_force_performance_level=high`, written only to devices matching
   `0x66a1` — the MI50s — never the display card). Without the floor, mclk
   oscillates 350↔1080 MHz between decode windows on bursty LLM traffic:
   measured **+15 % decode** and variance killed. `high` here is a boost
   policy, not a lock — sclk still idles at 925 MHz, 23–30 W per card.
   (`pp_dpm_mclk` bitmask writes fail EINVAL on kernel 6.8; use the perf level
   or `rocm-smi --setmclk`.)
2. **`golem-fancontrol.service`** — GPU-temp-linked **chassis fans on the
   motherboard's Super I/O headers** (ASRock Taichi's Nuvoton NCT6779 via
   `nct6775`, `pwm4`+`pwm5` in lockstep after splitting the 0.7 A fans onto
   their own headers — check your current ratings). The firmware reasserts
   smart-fan mode on its own schedule, so the controller re-claims manual mode
   every 5 s; dip-test your header mapping first and resolve hwmon dirs by
   chip name, never `hwmonNN`. Curve: ≤40 °C floor → 85 °C full, ramps up
   instantly, eases down. Why chassis fans at all: MI50 blowers dump every
   watt into chassis air, so on a 4-card bank the *chassis* flow decides
   sustained junction temps. Full writeup:
   [docs/tuning/fan-control.md](docs/tuning/fan-control.md).

## What makes Iridium faster than r101 (each measured)

1. **DPM clock floor (+15 % decode).** Bursty LLM traffic let amdgpu DPM drop
   the memory clock between decode windows. `power_dpm_force_performance_level=high`
   on the four MI50s (device `0x66a1` — **never** the GT 710 display card)
   holds sclk at its 925 MHz floor instead of idling below it: interleaved A/B
   58.4–59.1 → 68.2–68.5 tok/s, variance killed, temps/idle-watts unchanged,
   1080 MHz Uclk cap respected. Persisted as `ExecStart` in
   `/etc/systemd/system/mi50-tuning.service`. (`pp_dpm_mclk` bitmask writes
   fail EINVAL on kernel 6.8 — use `rocm-smi --setmclk` or the perf level.)
2. **Adaptive LNT expert kernel (−20.5 % gate/up at T=1, bitwise-identical).**
   The fused IQ3_S gate/up kernel stages 4 activations in LDS per block; for a
   single-token window that occupancy hurts. `ship1208-gu-lnt` (308454f87)
   launches LNT=1 when `cap_entries <= 10` (one-token decode steps) and leaves
   T≥2 untouched: 86.3 → 68.5 µs/layer, output hashes identical across the
   change. Bench knob: `STRATA_GU_LNT=<n>` forces a value.
3. **`--spec-min-p 0.75` (was 0.8; −5 % wall ms/token).** Re-grind of the
   speculative-draft acceptance floor on live-shaped traffic: every prompt
   class won (−1.2 % to −9.3 %); 0.70 measured flat vs 0.75, so the
   conservative midpoint ships. Does not affect output quality — the target
   model still verifies every token.
4. **1M context via YaRN.** `--max-context 1048576 --rope-scaling yarn
   --rope-scale 4` (model trained at 262 144; mscale 1.139) +
   `--conversation-cache-slots 4`. Stress: 6/6 needles at 991K tokens;
   short-task battery unchanged; full-1M prefill ~13 min (~1280 t/s).

## Hardware envelope (read before anything else)

- **4× gfx906** datacenter cards (MI50 32 GB; MI60/VII should work, untested).
  Config assumes ≥ 96 GiB aggregate VRAM and the full model HBM-resident.
- **128 GB system RAM** (since Dec 2026 — half the DIMMs were donated to the
  sibling rigs Frankie and the gaming rig; this build used to be documented at
  250 GB). Live working set on the full model: ~69 GB (expert arena + engine
  runtime + pinned KV at 1M ctx int8). Budget accordingly before copying our
  flags; the model itself is HBM-resident and does not grow with RAM.
- **PPTable + memory-clock cap applied first.** Cards run a PPTable with the
  memory clock hard-capped at 1080 MHz (stability ceiling on used HBM2). No
  sub-timing tightening. Without proper PPTable/clocks expect lower numbers
  and intermittent hangs — hardware layer, not this build.
- **NUMA matters.** On the 2990WX we pin to the two RAM-bearing nodes
  (`--membind=0,2`, CPUs 0-15,32-47). Wrong-NUMA placement costs real tok/s.
- Docker, `/dev/kfd` + `/dev/dri` exposed, `memlock` unlimited.

## Path A — use the prebuilt binary

1. Download `strata` from the [`iridium-r1` release](../../releases/tag/iridium-r1)
   and verify: `sha256sum strata` must equal
   `d357d2a23305bf130b4fb687758936c964e1cfe1b7204a6893641ee9c5b5e014`.
2. Pull the runtime base image (we do **not** host a container — this is the
   community image everything is built on):
   `docker pull mixa3607/rocm-gfx906:10.1-complete`
   and build the serve image with `Dockerfile.runtime` from the release
   (adds the 4 Python packages the serve wrapper needs).
3. Get the model data (below), edit `strata.json.example` paths, launch with
   `strata_serve.sh` from the release.

## Path B — build from source (~25 min)

```
git clone -b ship1208-gu-lnt https://github.com/rpcribari/Strata iridium
cd iridium
bash build_iridium.sh       # dockerized; log: build-ship1208.log
sha256sum build-ship1208/strata   # must equal the release sha above
```

Do not drift the flags — `STRATA_HIP_GFX906=ON`, `STRATA_NATIVE_EXPERTS=ON`,
`STRATA_MMQ=ON`, `STRATA_MMQ_KQUANTS=ON`, `STRATA_PREFILL_MMQ=OFF`, gfx906
arch, clang 24 at `/opt/rocm/llvm/bin`, Release build. The +8 % over the
pre-clang-24 champion came specifically from clang 24 / ROCm 10.1; clang 23 on
the older 7.2.4 image reproduces the old 137–139 numbers.

Optional vision encoder (HIP): `-DSTRATA_VISION_HIP=ON`, target
`strata-vision-hip` (see `tools/vision/CMakeLists.txt`).

## Model data

All from Hugging Face [`unsloth/Qwen3.8-Flash-Next-GGUF`](https://huggingface.co/unsloth/Qwen3.8-Flash-Next-GGUF):

- `UD-IQ4_XS/` — the 3-shard GGUF (`...-UD-IQ4_XS-0000{1,2,3}-of-00003.gguf`)
- `MTP/` — the MTP draft layer (the 1.6–1.8× decode speedup; keep it on)
- `mmproj-F16.gguf` — vision projector (only if you built the vision encoder)

Then build the expert pack from shard 1 (needs numpy):

```
python3 tools/iq_pack.py --gguf <path>/Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00003.gguf \
  --out ~/Strata-data/packs/ud-iq4_xs --experts-bin
```

`--experts-bin` is required with `STRATA_ARENA_MMAP=1` (which we run).

**Expert profile:** `expert-profile-starter.bin` from the r101 release is the
day-one baseline; GOLEM runs a learned profile regenerated from its own
traffic (`tools/collect_profile_traces.py --mode routing` +
`tools/make_profile_mix.py`).

## Serve

`strata.json.example` in the release is our exact production config with paths
replaced by `/home/YOURUSER`. The full production arg line (Dec 24):

```
--pack .../packs/ud-iq4_xs --native .../Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00003.gguf
--expert-profile .../expert-profile-learned.bin --expert-cache auto
--prefill auto:16384 --spec 4 --mtp .../mtp/rt
--max-context 1048576 --rope-scaling yarn --rope-scale 4
--kv int8 --kv-resident 32768 --conversation-cache-mib 40960 --conversation-cache-slots 4
--pipeline-windows 2 --trim-stage-weights --aux-cpus auto
--spec-min-p 0.75 --prefill-pipe 350 --mtp-hnorm stream
```

**Required env** (baked into the example config):

- `HSA_OVERRIDE_GFX_VERSION=9.0.6`
- `HSA_USERPTR_FOR_PAGED_MEM=0` and `HSA_SVM_FOR_PAGED_MEM=0` — REQUIRED on
  ROCm 10.1, the engine misbehaves without them
- `STRATA_ARENA_MMAP=1`, `STRATA_ENGINE_READY_S=2400` (long load on big RAM)
- attention knobs `STRATA_GFX906_ATTN_QUERY_SWIZZLE=1`,
  `STRATA_GFX906_ATTN_REDUCE12=1`, `STRATA_ATTN_MERGE_V2=1`
- `STRATA_MMVQ_WAVE_R=2`, `STRATA_EXP_MODE=8`, `LD_BIND_NOW=1`,
  `GPU_PINNED_MIN_XFER_SIZE=1000000`, `STRATA_DECODE_TIMING=1`
- `STRATA_PIPELINE_DEBUG=1` — **gate**: every `STRATA_PIPELINE_*` variable is
  silently ignored without it. With it, `STRATA_PIPELINE_SWITCH=<file>` enables
  live per-request A/B of the speculation gate (the file is re-read every
  request: `pw=2 theta=0.200` is the tuned baseline; omit the var for defaults).

The serve wrapper is the `serve/` Python package in this checkout:

```
python3 -m serve.server --engine strata --config /home/YOURUSER/strata.json --port 8081 --host 0.0.0.0
```

wrapped in the container with `--device=/dev/kfd --device=/dev/dri
--group-add video --group-add <render-gid> --ipc-host --ulimit memlock=-1:-1
--cpuset-cpus 0-15,32-47 --numa-bind membind=0,2`.

## Verify

```
BENCH_BASE=http://127.0.0.1:8081/v1/chat/completions python3 bench_api.py
```

Expect decode ≈ r101 numbers or better on GOLEM-class hardware.
**If decode reads 58–86, your probe is missing `"reasoning_effort":"none"`** —
you are counting reasoning tokens, not a regression.

After any engine bounce, run the content gate (a confabulating engine passes
`completion_tokens > 0` — this has bitten us):

```
python3 content_verify.py    # exact-answer sentinel + arithmetic + multi-turn recall
```

Kernel changes must be bitwise-verified off-prod first with
`native_expert_bench <shard> 0,13 20 <T> 8 8` — output hashes must match the
baseline binary before anything bounces.

## Pitfalls (each cost us real time)

1. `--group-add render` **by name** fails intermittently in dockerd — resolve
   the GID with `getent group render | cut -d: -f3`.
2. Never run a second engine while one serves traffic — VRAM overcommit stalls
   the GPUs and kills the engine.
3. Bench probes must replicate the real request body (stream, include_usage,
   `reasoning_effort:none`) or you will chase ghosts.
4. The engine reads `strata.json` only at launch — config edits are inert
   until restart.
5. **temp-0 golden parity drifts across restarts** (same binary!): output
   depends on warm conversation-cache/calibration state. Gate bounces on
   content_verify + bench hashes, never on cross-restart text equality.
6. **Never run rocprofv3 in launch mode against the serving stack** — it
   deterministically kills the engine (verify-deadline vs serialized
   launches). Profile off-prod microbenches only.
7. `pkill -f PATTERN` / `pgrep -f PATTERN` in a wrapper shell can match the
   wrapper itself — use bracket patterns (`[r]ace_lnt`).
8. All `STRATA_PIPELINE_*` knobs need `STRATA_PIPELINE_DEBUG=1` or they are
   silently ignored (measured: a whole campaign would have measured nothing).
9. Tuning axes already closed (do not retest): theta 0.10/0.15/0.45,
   `PIPELINE_HIT_MIN`, `LAZY_CHAIN`, `LOOKUP_RUN`, `SPEC_COST`,
   `MTP_STAGE0`, `--spec 6`, weight-side DEQ (mode 9), `MTP_CONF_TAU`
   (never reaches the pipelined chains). Details:
   `gate-tuning-proposal-2026-12-24.md` on GOLEM.

## Rollback reference

- Previous champion: **platinum-r101** (tag `rp-graft-0214-pre-rebase-1208`,
  `--spec-min-p 0.8`, 256K ctx, no LNT knob) — binary still at
  `build-rebase-1208/strata` on GOLEM; config backups
  `strata.json.pre-shipslnt` / `strata.json.pre-smp0.75`.
- Pre-clock-floor decode: 58–59 tok/s on the short probe (vs 68 with).
- Abandoned: v0.2.29 graft rebase (branches `graft-0241-rebase-1224`,
  `pr7273-trial`) — nonsense output, do not ship.
- Legacy crown: 0.1.52-era fork, clang 23, 137–139 tok/s (branch `int6`).
