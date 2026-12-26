# PITFALLS — field notes from the gfx906 front line

Living document. Each entry is a trap that cost real hours, written so the
next person doesn't pay twice. (Maintainer's note: this file began as the
post-mortem of the **Astatine** build — see `ASTATINE.md` for the release
notes and the scoreboard.)

---

## 1. The Astatine saga (Dec 2026): porting the rp/MMQ prompt-speed stack onto the v0.2.43 engine

### What we were trying to do

On 4x MI50 (gfx906) machines, a set of prompt-path speed routes — dense
repacked GEMM (`STRATA_PF_RP`), w8a8 dense MMQ (`STRATA_DENSE_MMQ` /
`STRATA_DENSE_RP`), K-quant repack (`STRATA_MMQ_KQ`) — had been worth
roughly +31% peak prefill on our older engine build. Upstream meanwhile
moved ahead ~15 releases; we wanted the routes *and* the new engine.

What we believed for a day and a half: that the old stack was an
unportable wholesale replacement of the prompt subsystem, and that its
"prompt-deaf" symptom (fluent English, prompt ignored — the same class as
upstream issue #11196) was an unavoidable collision with the new FP16
prompt fast lane.

What was actually true: the stack applied to v0.2.43 with **zero
conflicts**, and the deafness was two separate, ordinary bugs. The port
shipped as Astatine: peak prefill at parity with the old speed stack
(~2105 tok/s on a 77,913-token prompt), decode parity (143-148 tok/s),
and the best speculative-decoding acceptance this machine has measured
(95.9% draft acceptance vs ~88% before).

Four traps stood between the two states.

### Trap 1 — the route that silently never ran (C++ class-layout skew)

**Symptom.** Dense MMQ enabled by env, code paths entered per the logs,
but zero speed change and zero route banners. A member that defaults to
`true` read as `false` — from the *other* translation unit's point of
view.

**Root cause.** Our gfx906-compat build deliberately avoids defining
`STRATA_USE_HIP` for host-compiler translation units (a header-aliasing
trick). The engine's `Gemm` class has a large member block compiled only
`#if defined(STRATA_USE_HIP)`. Result: `prefill.cpp` (host compiler) and
`gemm.cu` (HIP compiler) disagreed on every member offset past that
block. `dense_mmq_on_` lived on the far side of the skew — one TU wrote
`true` at its offset, the other read zero at its own.

**Fix.** Pass `-DSTRATA_USE_HIP=1` to the host compiler for the engine's
own translation units (the same define the HIP compiler gets). Verified
with a `offsetof` probe compiled both ways: offsets equal, route fires.

**Lessons.**
- A perf route must **prove it executed** before any bench number is
  trusted: one-time banner lines ("dense MMQ on", "repacked GEMM") and a
  debug env that prints every entry/bail reason. We now gate every
  challenger window on banner counts, and the production cutover script
  *rolls back* if the banners are missing from the live log.
- Any build recipe that makes the same class mean different things in
  different translation units is a landmine. If you must, keep the
  divergent block last in the class, or put it behind an accessor.
- The old stack never hit this because its build recipe passed the
  define; the port "simplified" it away. Diff build recipes, not just
  source, when porting.

### Trap 2 — the cure that was filed as the poison (staging ring cap)

**Symptom.** With the FP16 fast lane on, *any* build with the expert
MMQ gather enabled confabulated: fluent, on-topic-sounding, prompt-
ignoring output. Even with every route env off. This was the exact
symptom that made us declare the whole stack unportable.

**Root cause.** An upstream commit (between v0.2.37 and v0.2.38) capped
layer-major group staging by the staging ring size. On MI50 the grouped
gather then read expert slots that had never been DMA'd — stale weights,
fluent garbage. Our old tree carried a revert of that cap; when we
audited the stack for porting, we read the revert as a suspicious
local hack and *dropped it* — importing the bug into every ported
build. The commit message of the revert said, in plain words, that the
cap starves MI50. We had not read it.

**Fix.** Re-apply the staging-cap override. Fast-lane builds go from
10/10 prompts failed to 10/10 passed.

**Lessons.**
- Before declaring a local patch poison, read *why it exists*. A patch
  that survived a year of production on your hardware is evidence.
- "Healthy with the fast lane off, deaf with it on" is not proof of a
  fundamental incompatibility — it can just be a second bug that only
  the fast lane's staging pattern exposes.
- Bisect the *hardware-specific* commits of the version window, not just
  the big rewrites. The version that "broke FP16" was chosen by release
  bracket; the actual culprit was one staging-cap commit.

### Trap 3 — fused QKV and the decode tax nobody measured (until decode)

**Symptom.** Prefill +4% and every quality probe green — but decode
16% slower than production (120 vs 144 tok/s), reproducible on fresh
loads.

**Diagnosis in one grep.** The engine's decode-timing lines separate
cost per draft window from tokens accepted per window. Window cost was
*identical* (23.1 vs 22.9 ms); tokens per window had dropped 3.37 →
2.82. The GPU was not slower — the drafter was wrong more often.

**Root cause.** The dense int8 routes round prompt activations to q8_1
before the big GEMMs. The K/V projections must be exempt, because
decode reads that K/V: written from int8-rounded activations, K/V
shifts the draft model's acceptance. The exemption list (default
`attn_k.`, `attn_v.`) was written when every pack had separate K and V
tensors. This pack uses **fused `attn_qkv.weight`** on most layers —
the exemption missed it, and K/V went through int8 anyway.

**Fix.** `attn_qkv.` joined the default exemption list. Decode 143.7
tok/s (parity), acceptance 95.9% — *better* than the old production
build, because the exemption costs almost nothing in prefill.

**Lessons.**
- Exemption lists keyed on tensor-name substrings rot silently when
  model packs change naming. Assert at load that every projection
  writing into the KV cache is exempt — or better, exempt by role, not
  by name.
- A cutover decision needs both axes. Prefill-only benches would have
  shipped a 16% chat regression.
- Measure decode on a **fresh load, decode probe first**: a full KV
  cache from a preceding prefill bench under-reads decode badly (we
  chased a phantom 122 vs 143 gap across two windows before noticing
  the probe order differed).

### Trap 4 — the measurement machinery itself

Things that produced confident, wrong numbers during this hunt:

- **Two engines on one GPU.** A challenger loaded before the previous
  one's VRAM actually freed produced fake deaf verdicts (and a whole
  wrong bisect bracket). Wait for the memory to return, not just for
  the process to exit.
- **Silent patch failures.** A build script without `set -e` happily
  built the *unmodified* tree after a failed patch step and reported a
  clean verdict. Exit-check every patch step.
- **Append-mode build logs.** Old errors from earlier sections of a
  re-run script look like new ones. Read from the last `=== build
  start` marker.
- **`pgrep -f` / `pkill -f` self-match.** A wrapper whose command line
  contains the pattern matches itself. Use bracket patterns
  (`[r]ace_lnt3`).
- **Env honesty.** A route forced on with `setenv(..., "1", 0)` in
  code lies to everyone's A/B tests, including the person debugging at
  2am. Env gates only, default off, `"0"` means off.
- **Moved tags.** Upstream re-tagged mid-hunt: the commit we called
  "v0.2.42" was later re-tagged v0.2.36/38. Bracketing versions by tag
  name while the tag moves manufactures phantom regressions. Pin
  commit SHAs in any multi-day bisect.

### What finally shipped (Astatine)

v0.2.43 + the four route envs + the staging-cap cure + the fused-QKV
exemption, behind env gates that default to off upstream. Measured on
4x MI50, 77,913-token peak prefill probe, decode probe first on fresh
loads:

| build | peak prefill | decode | draft acceptance | 10-prompt deafness suite |
|---|---|---|---|---|
| old engine + rp stack (previous prod) | 2046-2110 tok/s | 143.8 tok/s | ~88% | pass |
| v0.2.43 plain (fast lane on) | 1899 tok/s | 141.9 tok/s | 95.5% | pass |
| **Astatine** (v0.2.43 + routes) | **2105 tok/s** | **143.7-148.3 tok/s** | **95.9%** | pass |
| Astatine, KV exemption relaxed (batch mode) | 2165 tok/s | 120 tok/s | 94.4% | pass |

Enable (all default off):

```
STRATA_HIP_PROMPT_F16=1 STRATA_PF_RP=1 STRATA_DENSE_MMQ=1 \
STRATA_DENSE_RP=1 STRATA_MMQ_KQ=1
```

The KV exemption protecting decode is a compiled default
(`attn_k.`, `attn_v.`, `attn_qkv.`); `STRATA_DENSE_MMQ_SKIP=` (empty)
trades ~16% decode for ~3% prefill on prompt-heavy batch days.

The release notes and full scoreboard live in [`ASTATINE.md`](ASTATINE.md).
