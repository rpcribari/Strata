# Hot Rod Q4 — Strata-HotRod's playbook applied to Qwen4-35B-A3B (`q4_lite`)

The Hot Rod fork ([sangharshadhyeta/Strata-HotRod](https://github.com/sangharshadhyeta/Strata-HotRod)) tunes
Strata's **Flash-Next** engine for big GPUs-with-less: SSD expert streaming, a learned look-ahead, adaptive swap
rounds. Its author has not taken on Qwen4-35B-A3B. This branch is that port — measured, not assumed.

## What transfers and what does not (the honest audit, 2026-12-05)

Hot Rod is a fork of Strata `v0.1.45` (merge-base `477ac13cb`), 756 commits ahead. Its engine changes live in
`src/core`, `src/program`, `src/kernels`, `src/prefill` — all of it compiled for the **flash_next geometry**.
Qwen4 is a different shape: the `q4_lite` geometry (`include/strata/core/geometries/q4_lite.hpp`), which did not
exist at Hot Rod's base and which Hot Rod's tree cannot select (no geometry system there at all). So:

* **Engine speedups: do not transfer.** The IQ3_S kernels, the expert predictor (IQ3_S-only), the SSD tiers and the
  Flash-Next MTP (`fc_*`) work have no `q4_lite` code path. Qwen4-35B also fits in RAM with room to spare on a
  30 GB box, so the SSD-streaming machinery — Hot Rod's whole reason to exist — has nothing to do.
* **Serve hardening: mostly already upstream.** `aliases`, prompt-cache and the reasoning-room machinery exist in the
  current `terminal/serve` (newer than Hot Rod's 0.1.45-era wrapper). The one Hot Rod lesson worth keeping is that
  the answer-room cap (1024) is above what agent harnesses send (800–900 `max_tokens`), so it never fires for them.
  This branch adds **`answer_room_min_cap`** to the run config (default unchanged at 1024; Hot Rod setups set 256).
* **The Pascal path: same flag, newer code.** Hot Rod's Prometheus recipe
  (`-DSTRATA_EXPERIMENTAL_SM60=ON -DCMAKE_CUDA_ARCHITECTURES=61-real`) is exactly what `docs/QWEN4_35B.md` uses for
  V100; the current engine carries it into `q4_lite`.

## Measured on the sm_61 box (GTX 1080 Ti 11 GB, 47 GB RAM, CUDA 12.9)

Same serve generation, same probe (3×900-token essays + 3×400-token shorts, engine-log tok/s), same day, engines
measured one at a time. Challenger = this branch's build (v0.2.28 tree, `q4_lite`, sm_61) vs the shipped
`0.1.74-linux-x86_64-cuda-cuda12` shape component (which is *also* built with the SM60-experimental paths — the
win is code progress 0.1.74 → 0.2.28 on Pascal, not a flag difference):

| Probe | 0.1.74 component | this branch | Δ |
| --- | --- | --- | --- |
| long decode (900 tok), median | 51.1 tok/s | 57.3 tok/s | **+12%** |
| short decode (400 tok), median | 58.0 tok/s | 61.5 tok/s | **+6%** |

The challenger's *cold* first essay (54.4) already beat the incumbent's warm median.

## Build (Pascal / GTX 10-series)

```sh
./setup-q4-sm61.sh            # or see inside: cmake -S engine -DSTRATA_GEOMETRY=q4_lite \
                              #   -DSTRATA_EXPERIMENTAL_SM60=ON -DCMAKE_CUDA_ARCHITECTURES=61-real ...
```

CUDA ≥ 12.x (12.9 used). The model side (trunk view + pack + PLE shard 2 + expert profile) follows
[`docs/QWEN4_35B.md`](QWEN4_35B.md) §2 unchanged; a Terminal-managed install already derives all of it.

## Run

Point a serve run config at the built engine — the run-config format is Terminal's, so the Terminal serve wrapper
(or this tree's `terminal/serve`) starts it:

```json
{
  "exe": "/path/to/build-q4-sm61/strata",
  "args": ["--pack", "…/packs/qwen4-35b-a3b", "--native", "…/trunk40.gguf",
           "--native-dense-gguf", "…/trunk40.gguf", "--ple-gguf", "…-00002-of-00002.gguf",
           "--expert-profile", "…/expert-profile-40x256.bin", "--expert-cache", "auto",
           "--prefill", "4096", "--vram-reserve-mib", "512", "--kv", "int8",
           "--max-context", "262144", "--kv-resident", "16384"],
  "tokenizer": "…/packs/qwen4-35b-a3b/tokenizer",
  "model_name": "qwen4-35b-a3b-ud-q4_k_xl",
  "arch": "qwen4exp_q4_lite",
  "qwen4_mtp": "…/mtp-rt", "qwen4_mtp_mode": "auto", "qwen4_mtp_spec": 3,
  "answer_room_min_cap": 256,
  "port": 8080
}
```

`python3 -m serve.server --engine strata --config <that.json> --host 0.0.0.0 --port 8080` from the Terminal
control directory (or this tree's `terminal/`) then serves it.

## Not ported (deliberately, with reasons)

* **Hot Rod's expert-cache work** (double slots, adaptive swap guards, settled-layout weights): geometry-agnostic
  core code, so portable in principle — but Qwen4 on an 11 GB card streams far less than Flash-Next 125B on a
  12 GB card, and upstream's own swap logic moved a long way after Hot Rod's base. Revisit only if a
  swap-bound decode profile shows the engine waiting on expert reads.
* **Hot Rod's serve extras** (rate limiter, timeline, client-timeout): single-user lifeboat box; none is a measured
  win there.
