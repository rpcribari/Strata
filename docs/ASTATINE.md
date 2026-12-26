# Astatine

**Build:** `strata-v0.2.43-astatine` (gfx906 / 4x MI50)
**Binary:** `strata` — sha256 `c70e094a069c...` (full hash in `strata-astatine.sha256`, shipped as a release asset)
**Branch:** `port-rp-0243` · **Base:** upstream tag `v0.2.43` · **Released:** 2026-12-25

Named for the rarest naturally-occurring element: unstable in nature,
but we finally pinned it down.

## What it is

The v0.2.43 engine with the gfx906 prompt-speed routes (rp/MMQ)
transplanted into the new engine's own prompt code, plus the two fixes
that made them safe on the FP16 fast lane (staging-cap cure, fused-QKV
KV-cache exemption). Every route is env-gated and defaults to off —
without the envs this build behaves like stock v0.2.43.

## Scoreboard (4x MI50, same machine, same model, same prompts)

Peak prefill = single 77,913-token prompt; decode = 1,500-token probe
issued first on a fresh load; acceptance = MTP draft acceptance over
the same probe; deafness suite = 10 prompts at 200-1024 tokens
checking the model actually reads the prompt.

| build | peak prefill | decode | acceptance | deafness suite |
|---|---|---|---|---|
| previous prod (old engine + rp stack) | 2046-2110 tok/s | 143.8 tok/s | ~88% | 10/10 |
| stock v0.2.43 + fast lane | 1899 tok/s | 141.9 tok/s | 95.5% | 10/10 |
| **Astatine (routes on)** | **2105 tok/s** | **143.7-148.3 tok/s** | **95.9%** | 10/10 |
| Astatine, batch mode (KV exemption off) | 2165 tok/s | 120 tok/s | 94.4% | 10/10 |

Reading: Astatine matches the old speed stack's prefill while running
the current upstream engine, and its draft acceptance is the best
measured on this machine. Batch mode trades ~16% decode for ~3%
prefill — useful for prompt-crunching jobs, not for chat.

## Enabling the routes

```bash
export STRATA_HIP_PROMPT_F16=1 \
       STRATA_PF_RP=1 \
       STRATA_DENSE_MMQ=1 \
       STRATA_DENSE_RP=1 \
       STRATA_MMQ_KQ=1
```

The KV-cache exemption that protects decode is compiled in
(`attn_k.`, `attn_v.`, `attn_qkv.`); override with
`STRATA_DENSE_MMQ_SKIP=...` (empty string = no exemption = batch mode).

Proof the routes are live: the engine logs one-time banner lines
(`dense MMQ on`, `repacked GEMM`). If they're absent, the routes are
not running — do not trust the bench.

## Building

`build_rp.sh` in this branch runs the whole recipe inside the
`mixa3607/rocm-gfx906:10.1-complete` container image (ROCm 10.1 / HIP
7.16 / Clang 24; the ROCm 10.3 linker currently crashes on gfx906
device code). Key recipe points, each earned the hard way:

- `-DSTRATA_USE_HIP=1` must reach the **host** compiler for engine TUs
  (see `docs/PITFALLS.md`, Trap 1 — without it the routes silently
  never run).
- The staging-cap cure (`0362ed809` in this branch's history) is
  load-bearing for MI50 on the fast lane (Trap 2).
- ccache directory and job pinning are parameterized via `$HOME` /
  `nproc`; adjust to your box.

## Verification gates used before shipping

Every candidate was served as a challenger on spare VRAM (production
untouched) and had to pass, in order: 10-prompt deafness suite, route
banners present, peak prefill bench, decode probe first-on-fresh-load,
draft acceptance read from the engine log. The production cutover
script re-ran the suite live and was armed with automatic rollback;
it additionally requires the route banners in the production log —
a build whose speed code silently never ran cannot pass cutover.

## The story

Why this took a hunt, what was believed wrong, and the four traps that
produced the wrong beliefs: **[`docs/PITFALLS.md`](docs/PITFALLS.md)**.
