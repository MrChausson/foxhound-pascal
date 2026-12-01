# PLAN — 30 fps on a 1080 Ti: what ten experts concluded

## The fact that changes everything

The frame is a **sum**, not a maximum:

    929.4 ms ≈ GPU 387.0 + CPU 539.3   (residual 3.1 ms = 0.3 % overlap)

copy-back 208.8 + refresh 184.7 + other 97.5 + asset 32.4 + list 15.9 = 539.3.

The host waits for the fence after every submission. Nothing overlaps anything. Hard consequence:
**even with an infinitely fast GPU the frame stays at 539 ms (1.85 fps)**; even with an infinitely
fast CPU it stays at 387 ms (2.6 fps). The whole plan follows from that.

Six of the ten experts found this independently, and the code says it too (host.rs:3108): "the card
stood idle while we prepared and we stood idle while it ran: in run 86 a frame of 446 ms is 134 ms of
preparing, 194 ms of waiting and 78 ms of copying back, one after the other, on the one thread that
submits".

## Phase A — measure properly (1-3 days) — GATE

The 387 ms comes from a mode that splits every list into its own submission, waits for the fence after
each one and writes 4,292 timestamps per frame: **the probe creates the absence of overlap it claims
to measure**. And the attribution does not close (498.3 ms of named posts for a 387 ms GPU).

Protocol, with tooling that already exists (`VICTORY_RECORD`, `victory replay`):
1. `--loops 5 --pace 0` → the card's real frame duration, with no CPU starvation.
2. `--pace 0/30/60/120/300` → if the span stays flat the card is saturated; if it grows 1:1 the card
   has slack.
3. `--skip-shader` on PedStandardSkinning / InverseFFT_Y / InterpolateStrandStyle, one at a time: a
   post is only proven if the span falls by the predicted 76 / 18 / 33 ms.
4. Compare `--timing detailed` with the default: the delta divided by the number of instrumented
   commands is the cost of the probe itself.

GATE: if the span at pace 0 is ≥ 300 ms, the GPU really is saturated and phase D applies. If it
collapses when the card is allowed to run without waiting, then the 387 ms is an artefact and the plan
reorders: B first, D later.

## Phase B — break the serialisation (1-2 weeks)

B1. **Settle at 64 KiB pieces, not at copy spans.** `stale_under_flights` (host.rs:4048) merges every
refreshed range of a copy into one (min,max) span: one byte at each end of a multi-MB copy forces a
full settle. With 20,000 refreshes over 4,500 copies, almost every submission settles everything.
Port the spans to the `shadow.card_piece` / `span.pieces` granularity the relay already uses, and
settle only the flights that declared a touched piece. Repl `VICTORY_SETTLE_PIECE=0`, guard
`VICTORY_REFRESH_CHECK=1` on 3 frames (must stay 0).
Expected: the frame goes from a sum to a max → **929 → 430-550 ms**.

B2. **Check the measurement**: the "card idle behind us" line must fall under ~80 ms and "stood
waiting" under ~40 ms.

GATE: if the frame stays at 929 with the card idle > 500 ms, per-copy settlement is the whole story
and B1 did not work.

## Phase C — remove the shadow: title pages ARE card memory (3-6 weeks)

The 393 ms exist only because there are **two copies**. The shadows are already
`D3D12_HEAP_TYPE_CUSTOM / MEMORY_POOL_L0` — the GPU already pays the bus for those bytes.
`VICTORY_INPLACE=2` already opens 324 MB without corruption: the zero-copy path exists, it only
covers 403 MB of ~2 GB, and `Shadow::copy_back_with` already returns 0 when `place.is_some()`.

What is missing is **coverage**, and the cause is named: `xmem` creates its pool with `SEC_RESERVE`,
which `OpenExistingHeapFromFileMapping` refuses.

C1 (1 week). Route every eligible window in place; double-buffer the remaining shadows so frame N's
copy-back runs during frame N-1's GPU.
C2 (4-6 weeks). `SEC_COMMIT` (or per-window allocation) for GPU-visible pools; route
`VirtualFree`/`VirtualProtect`/`MEM_DECOMMIT` on opened ranges (today error 87); translate the address
at submission: `gpu = section_base + page*64K + offset`.
Guard: `VICTORY_REFRESH_CHECK=1` plus an image diff, not by eye. Never tile-map an opened heap.

Expected: copy-back 208.8 → < 20 ms, refresh 184.7 → < 20 ms, frame → **~400 ms**, RSS 13.1 → ~5 GiB
(no more deaths at 175 s and no more variance).

## Phase D — the GPU (6-10 weeks), in this order

D1 (**half a day, decides everything**). `exchange_halves` (lower.rs:5003) already has `small`/`local`
paths that return without LDS and without a barrier. Force `small=true` for
`CS_PedStandardSkinning_5/_8`, `CS_InterpolateStrands`, `CS_SolvePerVertConstraint`,
`CS_WavePerSplineConstraint` and the two anonymous computes, then read **µs/command** (never totals).
Read: ped_5 going from 695.6 µs to < 250 µs → the exchange is the cost and D2 is funded. Staying at
600 µs → D2 dies for free.
The signal: 695.6 µs/command for ped_5 against 94.6 for ped_1 and 102.2 for ped_8, same algorithm — a
factor of 7 that can only come from the serialisation points.

D2. Statically recompile the ~10 hot named kernels in 32 lanes (ped 76, hair 33, FFT 18, pose 13,
anonymous compute 17, prepass 41.8, colour pair 9.24), keeping the translator as a **bit-exact
oracle**: capture a dispatch's inputs and outputs, run both, diff, switch kernel by kernel. This is
what T11 could not do — skinning has known inputs, unlike meshlets.
Expected: GPU 387 → 200-230 ms.

D3 (optional, 1 week). Pedestrians/hair at 15 Hz: -55 to -70 ms, visible in wide shots.

## Phase E — memory regime (3-5 days)

`XMemGetWorkingSetStatistics` (xmem.rs:2685) reports the right ceiling (13.5 GB) but returns the
process `PagefileUsage` (27 GB) and **never refuses**: the title believes it is 2× over its own limit
and never self-evicts. Count the title's own memory, make the ceiling executable in steps
13.5 → 11 → 8 GB, reading asset/streaming at each step.
Expected: spill 21.3 → ≤ 13.5 GB, RSS -3 to -5 GiB, 10-minute runs possible.

## What is excluded, and why

- Culling small objects (1.5 fps at 28 % of draws), the 39 settings fields (no gain of their own), the
  mesh ring cache (0 % hits, view-dependent), BAR mirror (237 vs 208.8), shrinking the descriptor
  mirror (already done, ~13 ms), intercepting `CreateCommittedResource` (the layer does not own the
  pages).
- Statically relinking the binary: there is no emulation layer to skip, the code is already native
  x86-64 and the GDK calls are already `jmp`s into our HLE; the "list" bucket costs 15.9 ms.
- Batching the 922 command kinds: a 7-9 ms ceiling.

## Where it lands

    Phase B alone         929 → 430-550 ms   1.8-2.3 fps
    + C                   → ~400 ms          2.5 fps
    + D                   → ~200-250 ms      4-5 fps
    + E and D3            → ~150-180 ms      5.5-6.6 fps
    + FG x2               → 11-13 presented

**30 fps for real: no.** The GPU floor alone is 353 ms (2.8 fps) and it does not depend on the draw
count. 33 ms would need ~15× on the GPU and ~20× on the CPU at the same time.

The only lever that attacks all three walls at once remains the card: a 24 GB RDNA3 removes mesh
emulation, 64-lane emulation and the memory spill without a line of code — 6-9 fps real, 12-18 with
the work above and FG.

## The first thing to do, tomorrow morning

Phase A, one afternoon, with the T22 harness: four replays and one `--skip-shader`. If the GPU at
pace 0 falls under 200 ms, the whole plan reorders and six weeks of D are saved.
