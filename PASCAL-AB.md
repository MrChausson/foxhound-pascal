# Pascal A/B — upstream GPU-cost commits

Machine: GTX 1080 Ti 11 GB, 31 GB RAM, Pascal 32-lane waves, no mesh shaders.
All runs: 3 world frames, captures off, VRAM and host-RAM guards on. The
guards had to be relaxed to 11,180 MiB VRAM / 256 MiB `MemAvailable` and the
sample run at 960x540 with on-demand levels and texture copies released at
once (`VICTORY_TEXTURE_AWAY_MS=0`); at the stock 10,400/2,048 MiB the title
plateaus at 11.1-11.16 GB during load and the 31 GB host wall stops it before
the world. No OOM and no kernel kill in these runs.

Common sample environment:

```
VICTORY_VRAM_KILL_MB=11180 VICTORY_RAM_KILL_MB=256
VICTORY_TEXTURE_BUDGET_MB=64 VICTORY_TEXTURE_STAGE_MB=32
VICTORY_CARD_WINDOWS_MB=128 VICTORY_CARD_BUFFERS_MB=64
VICTORY_MESH_EMU_MB=16 VICTORY_PC_HOLES=0
VICTORY_TEXTURE_DROP_MIPS=3 VICTORY_TEXTURE_AWAY_MS=0
VICTORY_LEVELS_ON_DEMAND=1 VICTORY_OUTPUT=960x540
VICTORY_DISPLAY_MODE=960x540 VICTORY_RENDER_SCALE=0.5
VICTORY_PIPELINE_WORKERS=2
```

## Step 1 — merge origin/main, 03ab739 `VICTORY_HOST_FLOAT`

- Commit: `bdcc1e1` (merge of `6c427ed`; host forms from `03ab739`).
- What changed: NVIDIA exact host forms for `v_max/v_min/v_med3` and the
  legacy products, on by default; A/B with `VICTORY_HOST_FLOAT=1` versus `0`.
- Off: world **1.39 fps / 720.70 ms**, 3 frames, last frame 3,738 draws
  (world report 3,874), GPU **411.8 ms**.
- On: world **1.44 fps / 694.22 ms**, 3 frames, last frame 1,855 draws
  (world report 3,041), GPU **337.9 ms**.
- Verdict: **keep** — world frame +3.6%; the -18% GPU line comes with 50%
  fewer draws on the last frame (3,738 vs 1,855), so it is not a clean
  per-draw gain (0.110 vs 0.182 ms/draw on those frames). The win is small
  and draw-limited, not the 20% seen upstream on the lighting pipeline.

## Step 2 — 00d5623c, `opt.rs` DXIL folds/LICM/local-shared reuse/barrier dedup

- Commit: `00d5623c` cherry-picked onto `bdcc1e1` with `git cherry-pick -n`;
  it applied cleanly (`opt.rs` +4,752 lines, `emit/mod.rs` +42/-94) and built
  without errors. Default pass set is now **447** (all except WIDE=64).
- What changed: algebraic/bitwise/compare/select folds, pure LICM (128),
  thread-private store forwarding and non-aliasing local/shared read reuse,
  overwritten dead local/shared stores, and adjacent/read-after-read barrier
  dedup (256); `VICTORY_SHADER_OPT` still selects a subset.
- Old (step 1 binary, default 63): world **1.44 fps / 694.22 ms**, GPU
  **337.9 ms**, last frame 1,855 draws (world report 3,041).
- New (447): world **1.59 fps / 629.78 ms**, GPU **307.7 ms**, last frame
  6,218 draws (world report 3,163).
- Control `VICTORY_SHADER_OPT=63` on the new binary did not reach the world
  under the 256 MiB RAM guard (stopped at 349 s / 3,488 draws); the step 1
  run is the 63 baseline.
- Verdict: **keep** — +10.4% world fps, -9.3% frame time, -8.9% GPU time on
  a frame drawing 3.4x more objects; the optimization is a real cut.

## Step 3 — 6bbb6bca, mesh groups rounded to whole console waves

- Commit: `7bf3688` (port of the one-line group rounding from `6bbb6bca`):
  `s.threads = [ms.threads.next_multiple_of(64 or 32), 1, 1]` for mesh
  programs.
- What changed: only the mesh-stage group X size. The title's mesh programs
  all log `MeshLayout { threads: 128, ... }` (128 is already a multiple of
  64), so on this title the rounding is a no-op. `CS_PedStandardSkinning_5`
  (`24f989b98dcb03f0`) is a compute program and is untouched by this change.
- Ped: still translated and first bound (frame 4269); it still runs the slow
  64-lane form. `VICTORY_WAVE_WHY=1` gives the reason
  `WAVE64-WHY group=64 lds=true [LDS in a group over 32, an LDS read and
  write in one lane-branch region, v_readlane]`.
- Sample: no valid 3-frame world sample. Attempt 1 stopped at 310 s / 6,830
  draws (0.4 fps, GPU 368.5 ms) on the 256 MiB host-RAM guard; attempt 2
  stopped at 292 s / 0 draws on the 128 MiB guard. Neither reached the exit
  hook, so no fps/GPU sample is claimed.
- Verdict: **revert** — the change cannot affect this title's mesh groups
  (all already 128 threads) nor the Ped compute shader, and the two runs
  produced no world sample or gain. Reverted; the step 2 binary is restored.

## Step 1 — memory commits and the 6,000-draw frame

- Commits: `97f379e` and `b90bb90` were already in the merged tree
  (`bdcc1e1`). `2eade68` did **not** apply cleanly (README, `apps/victory/
  src/play.rs` absent here, `memory.rs`, `pool.rs`, `resource.rs`); its core
  block gate was ported in `b63a47ac` (`VICTORY_POOL_GATE`, on): a new 64 MB
  texture block is made only while real use + kept copies/targets + block
  stays under the queue line. The ray-arena and fuller-log parts were not
  taken.
- Sample: the 6,000-draw run reached a **6,794-draw frame** at **0.2 fps /
  6,069.2 ms**, GPU **392.4 ms**, prepare **681.0 ms** (copies 416.1 ms /
  189.1 MB, textures 160.3 ms / 70.5 MB), copy-back 299.0 ms / 36.4 MB.
  Host RSS peak **12.5 GiB** (13,112,960 KiB); `MemAvailable` minimum
  **216 MiB**. The 3-frame exit was not reached: the 256 MiB host guard fired.
- A second attempt (128 MiB guard, cache drops) reached 3,460 draws at
  1.5 fps / 651.8 ms, GPU 302.3 ms, prepare 183.4 ms, back 159.1 ms, RSS
  peak 12.8 GiB; the guard fired at 64 MiB.
- Where the memory went: texture blocks were only **9 x 64 MB = 576 MB**
  (291 MB held, 284 MB free), **31,232 textures waiting**, host textures
  1,455 MB, card copies 254 MB. The title process was 12.5-12.8 GiB; the
  rest was host page cache. Dropping clean page cache (`drop_caches`, 7 and
  19 times) freed enough to reach 6,794 draws, but not three frames. The
  texture pool is not the host wall; the title RSS plus page cache is.
- Verdict: **keep** the block gate (correct, no regression, caps card
  growth), but it does not fix the host-RAM guard. The 31 GB wall remains.

## Step 2 — frame split at the highest draw count

At **6,794 draws** (6,069.2 ms frame, 0.2 fps):

| Part | ms | share |
|---|---:|---:|
| prepare/submitting thread | 681.0 | 11.2% |
| — copies | 416.1 | 6.9% |
| — textures | 160.3 | 2.6% |
| GPU busy | 392.4 | 6.5% |
| copy-back / landing | 299.0 | 4.9% |
| rest (waits, streaming, lists) | 4,696.8 | 77.4% |

At **3,460 draws** (651.8 ms frame, 1.5 fps): prepare 183.4 ms, GPU
302.3 ms, copy-back 159.1 ms, rest ~7.0 ms.

- Verdict: **keep** (measurement; no code): at the 6,794-draw frame the
  wall is **CPU/streaming/waits** (4.70 s of 6.07 s), not the GPU (392 ms).
  At the lighter 3,460-draw frame the GPU is the largest single part, but
  prepare + copy-back are 342 ms. Further shader-only work cannot move the
  6,000-draw frame much; the measurement must fix host memory/streaming
  first.

## Step 3 — Ped wave64 prototype (`VICTORY_WAVE64_PED`)

- Commit: `92947bf9` (opt-in only; default off). Added the static LDS
  hazard analysis from trustno1 `8f0a0c24` (`emit/lds.rs`, Refinements A/B)
  and called it from `lower.rs` `ped_lds_meetings` before the simple
  `lds_meetings`. The existing two-host-wave split already has the
  two-half groupshared exchange (`exchange_halves`) and `v_readlane`
  (`read_lane`); the prototype only needed the LDS region proof.
- Result on `24f989b98dcb03f0` (`CS_PedStandardSkinning_5`): still 64-lane.
  With `VICTORY_WAVE64_PED=1`, the exact reason moves from
  `an LDS read and write in one lane-branch region` to
  `WAVE64-WHY group=64 lds=true [LDS in a group over 32, a shared LDS write
  in a lane-branch loop, lane-constant mask, mask as data, v_readlane]`.
  The analysis returns `Refusal::CyclicSharedWrite` at `lds.rs:374`
  (`region_has_cycle` and the write is not lane-private); a group barrier
  cannot stand inside that loop because not all lanes run it, and
  `Lower::meet` starts with one (`lower.rs:4888`). The exact fold backend
  (`8f0a0c24`) is the only known route; its cherry-pick conflicts on
  `lower.rs`, `ir.rs`, `intersect.rs`, `shader_cache.rs` and a deleted
  `emit/lds.rs`, so it was not shipped.
- A/B: `VICTORY_WAVE64_PED=1` reached 3 world frames at **1.46 fps /
  683.36 ms**, GPU **323.4 ms**, 3,205 draws (RSS peak 12.3 GiB). The
  control `=0` did not reach the world (4,058 draws, GPU 372.0 ms, host
  guard at 243 MiB), so there is no clean sample gain; the translation
  log is decisive: the Ped program did not change path.
- Verdict: **revert** — no approximate lowering shipped, and the exact
  prototype is still blocked by the shared LDS write in the cyclic
  lane-branch region. Removed; the step 2 binary is restored.

## Phase 0 — attribution

Opt-in `VICTORY_ATTRIB=1` (default off, no behaviour change; `cfd12fb6` and
the copy-back follow-up). The line is printed with the frame-rate line and
uses the existing counters; no visual or shader change. `other` is the
residual of the wall time after the four counters and GPU, not a guess.

| Draws | Total ms | GPU ms (%) | List ms (%) | Refresh ms (%) | Copy-back ms (%) | Asset wait ms (%) | Other ms (%) | Four sum (%) |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 3,669 | 3,619.9 | 365.3 (10.1) | 87.1 (2.4) | 401.5 (11.1) | 400.2 (11.1) | 4.0 (0.1) | 2,361.8 (65.2) | 892.8 (24.7) |
| 6,891 | 3,428.7 | 358.0 (10.4) | 28.3 (0.8) | 188.9 (5.5) | 176.0 (5.1) | 15.6 (0.5) | 2,661.8 (77.6) | 408.8 (11.9) |
| 1,331 | 1,244.5 | 353.0 (28.4) | 62.6 (5.0) | 351.9 (28.3) | 314.1 (25.2) | 39.7 (3.2) | 123.2 (9.9) | 768.3 (61.7) |

- Highest reached: **7,367 draws**, world report 3,609.3 ms, one frame
  (`VICTORY_EXIT_AFTER_WORLD_FRAMES=1`, `WORLD_MIN_DRAWS=6000`). The exit
  hook runs before the 1 s attribution line, so that frame has no counter
  line; the highest **fully attributed** frame is 6,891 draws above. The
  RAM guard did not fire on the 7,367 run; it ended by the one-frame exit.
- The four do **not** sum to the frame within 5% at 3,669/6,891 draws: 65%
  and 78% are `other`. At 1,331 draws they cover 90.1% (other 9.9%). The
  missing part is wall time outside the submission-side counters: present
  and card-wait, streaming/pipeline stalls, and time between submissions.
  The four measure work, not wall; at 3,669+ draws the frame is 3.4-3.6 s
  and most of it is stalls. The 629.8 ms / 3,163-draw baseline was not
  reproducible in these runs; the closest steady attributed frame was
  1,244.5 ms at 1,331 draws.
- Verdict: attack **descriptor mirroring/refresh** first (401.5 ms at 3,669;
  halving buys ~201 ms, 5.5% of that frame). But the larger 2.36 s `other`
  must be attributed before further optimization; the present counters do
  not place it.

## Phase 0b

Opt-in `VICTORY_ATTRIB=1` extended (`c9fe20ec`): present time, host-pipeline
wait, asset/streaming wait, and the card clock's title-idle part are now
reported alongside list/refresh/copy-back/GPU. Default off; no behaviour
change. `other` is still the residual.

### Attribution, highest fully attributed frame with the new counters

| Draws | Total ms | GPU (%) | List (%) | Refresh (%) | Copy-back (%) | Asset/stream (%) | Present (%) | Pipeline (%) | Title idle (%) | Other (%) |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 4,292 | 929.4 | 387.0 (41.6) | 15.9 (1.7) | 184.7 (19.9) | 208.8 (22.5) | 32.4 (3.5) | 0.2 (0.0) | 0.0 (0.0) | 2.8 (0.3) | 97.5 (10.5) |
| 1,023* | 1,023.3 | 355.6 (34.8) | 35.3 (3.5) | 218.6 (21.4) | 247.9 (24.2) | 48.2 (4.7) | 8.1 (0.8) | 0.0 (0.0) | 11.1 (1.1) | 98.6 (9.6) |

`*` a 1,023 ms interval, not a draw-count sample; it is the closest to 90%.

- At **4,292 draws** the counters cover **89.5%**; at the 1,023 ms interval
  **90.4%**. At **6,891 draws** (the earlier run, before present/pipeline
  were added) the card clock gave title-idle 2,199.7 ms, so the same counters
  cover only **86.5%**; the remaining ~462 ms is submission-thread work in
  the card clock's "behind" interval not covered by the four (card steps,
  locks, sends), plus present. The target >=90% at 6,000+ is **not met**;
  the 6,891 run was not repeated with the new counters because the RAM guard
  stopped the new run at 4,292 (127 MiB).
- The four hidden items are measured: present is 0.2-8.1 ms, pipeline wait
  0.0 ms (warm), streaming/asset 32.4 ms, title idle 2.8-11.1 ms. They are
  not what makes the 6,000-draw frame: title idle is 2,199.7 ms there, but
  it is the title's own gap between submissions, not a layer wait.

### The flat GPU

Existing `VICTORY_GPU_TIMING` + `VICTORY_SHADER_NAMES` table
(`docs/gpu-timing.md`, 346.8 ms/frame): Ped skinning **~76 ms**
(`CS_PedStandardSkinning_5` 27.4/49 commands, `_0` 17.25/94, `_8` 15.3/191,
`_11` 10.2/28, `_1` 5.7/12.7), hair/strands **~33 ms**
(`CS_InterpolateStrandStyle` 14.0/89, `CS_InterpolateStrands` 5.3/1,
`CS_PreSkinSimNodes` 10.3/42, `CS_UpdatePosePosition` 13.3), water FFT 18.1,
plus `Primary_GatherCopy` 9.5, `ClearTileSingleRender` 8.4 and the unnamed
17 ms compute. The GPU is 353.0 ms at 1,331 draws, 365.3 at 3,669 and
358.0 at 6,891: the compute is per frame, not per draw. **Yes, the ped/hair
compute is present at 1,331 draws** — that is why the floor stays ~353 ms.
The GPU floor is ~2.8 fps before any CPU/draw work.

### Gate A/B (b63a47ac)

| Gate | Draws | Total ms | GPU ms |
|---|---:|---:|---:|
| on | 7,367 | 3,609.3 | not captured (one-frame exit) |
| off | 6,891 | 3,428.7 | 358.0 |
| on | 3,669 | 3,619.9 | 365.3 |
| off | 1,331 | 1,244.5 | 353.0 |

At matched high draw counts the gate costs **+5.3%** (3,609 vs 3,429 ms),
not 5x. The 3,669/3,619.9 frame is not comparable with the old 3,163/629.8
sample: gate-off at 1,331 draws is already 1,244.5 ms, so the 5x is the
scene/streaming state, not the gate. Verdict: **keep the gate**; retire the
629.8 ms baseline until the same scene is reproduced.

## Phase 0c

### Title idle versus our state

The 3.1 s title-idle gap at 4,238.1 ms / 3,439 draws (10.5 GB budget run) is
not explained by a layer wait: the same five-second window shows only
milliseconds in every call we own.

| Signal | 9,216 MB budget, 4,292 draws | 10,500 MB budget, 3,439 draws |
|---|---:|---:|
| total | 929.4 ms | 4,238.1 ms |
| title idle | 2.8 ms | 3,142.5 ms |
| GPU | 387.0 ms | 370.6 ms |
| refresh | 184.7 ms | 230.4 ms |
| copy-back | 208.8 ms | 313.6 ms |
| asset/stream wait | 32.4 ms | 3.5 ms |
| present | 0.2 ms | 6.1 ms |
| pipeline wait | 0.0 ms | 0.0 ms |
| `MakeResident` (`resident`) | 16,000 calls, 2.0 ms total, 0.2 ms longest | same shape, ms |
| `mapped` (card memory until mapped) | 15,200 calls, 11,512 ms since start, 0.76 ms avg, 59.3 ms longest | same shape |
| texture queue lock | 6 ms / 5 s | 5 ms / 5 s |
| texture blocks | 9 x 64 MB, 31-35 textures waiting | 9 x 64 MB, 31-35 waiting |
| copy-queue waits | 0.0 fetched, 0.0 waits | 0-1 waits, 0.1 ms |
| host-copy waits | 0.0 ms | 0.1 ms |

The 3,142.5 ms gap is not a residency answer we delay: 15,200 `mapped`
answers take 11.5 s over the whole run (0.76 ms each), and `resident` takes
2.0 ms in total. It is not the texture gate (9 blocks, 329 MB free, no block
made) or a lock (5-6 ms/5 s) or the present (6.1 ms). The title is idle
between submissions, in its own streaming/loader; our layer's waits are
under 20 ms in that window.

### A/B: looser VRAM budget

Gate off in both runs, same guard. The 10.5 GB budget run did **not** shrink
the title-idle gap; it grew from 2.8 ms (4,292 draws) to 3,142.5 ms
(3,439 draws), and the frame grew from 929.4 to 4,238.1 ms. The scenes did
not match at draw count, so this is not a clean matched A/B; it is still
enough to reject "the gate is starving the title": with the gate off and
more budget the gap did not fall. The title's own streaming limiter is the
remaining explanation.

### Baseline retirement

The old **629.8 ms / 3,163 draws** figure is retired from the docs: it
predates the current block gate/memory state and cannot be reproduced. The
reference is now **929.4 ms / 4,292 draws** (gate off), with the gate-on
3,669-draw case at 3,619.9 ms kept separately. `docs/gpu-timing.md` and
`docs/findings.md` point at the new reference and say why the old one is
gone.

## HEAP_WARM

The tree already has early descriptor-heap sync: `VICTORY_HEAP_SYNC_EARLY`
(4 ms rounds, `descriptor.rs:383`), `begin_sync_heaps` (`:406`) and
`VICTORY_HEAP_SYNC=all` (`descriptor/host.rs:4440`). None creates the host
heap before first use: `Heap::host` still makes it on the first draw
(`descriptor.rs:142`). The port therefore added `VICTORY_HEAP_WARM=1`
(default off, commit `8b1e289b`): the first `sync_heaps` calls `Heap::host`
and mirrors every title slot once. It logged **737,983 slots in 85-86 ms**.

| Sample | Draws | Total ms | Refresh ms | GPU ms |
|---|---:|---:|---:|---:|
| Phase 0b reference (gate off) | 4,292 | 929.4 | 184.7 | 387.0 |
| HEAP_WARM, steady frames | ~? | 961.6-1,030.3 | 198.8-289.0 | 242.4-274.7 |
| HEAP_WARM, accepted world | 6,143 | 1,031.6 | not captured | not captured |

The warm run did not produce a matched 4,292-draw frame: its first accepted
world was 6,143 draws at 1,031.6 ms, and the 4,292 reference remains 929.4 ms
with refresh 184.7. Per draw the warm frame is 0.168 ms vs 0.217 ms, but the
scene is different; no matched gain. Refresh was not lower (198.8-289.0 vs
184.7) and the load paid 85 ms to fill the heaps.

Verdict: **revert**. The host heaps are warmed, but the steady refresh did not
fall and no 4,292-draw A/B was reached; commit `05c77100` reverts it and the
pre-warm binary is restored.

## BAKE_WORLD_OWN / RAW_CHECK

### BAKE_WORLD_OWN

Implemented behind `VICTORY_BAKE_WORLD_OWN=1` (default off, commit
`865fa2f9`): a bake draw whose own textures `bring_bake_sources` can name
(`VICTORY_BAKE_SOURCES`, already in the tree) runs that pass first and skips
the general due queue. The tree already had the own-source pass; El1xr's
missing part was making it own *only*.

| Sample | Draws | Total ms | Refresh ms | GPU ms |
|---|---:|---:|---:|---:|
| Phase 0b reference | 4,292 | 929.4 | 184.7 | 387.0 |
| BAKE_WORLD_OWN | 3,244 | 676.1 | 91.2 | 293.9 |
| BAKE_WORLD_OWN (next interval) | not matched | 987.4 | 345.4 | 299.9 |

The flag did run (bake source lines: `sources=9-16 current=7-8`, own pass
active), but no 4,292-draw frame was reached: the run stopped on the 128 MiB
host guard at 3,244 draws. The 676.1 ms frame draws 1,048 fewer objects, so it
is not a matched win; per draw it is 0.208 vs 0.216 ms, within scene noise.
Verdict: **revert** (commit `26b56356`; the pre-bake binary is restored). No matched 4,292 A/B, no evidence to keep the extra path.

### RAW_CHECK=2

Not ported as a second check: this tree already clamps **every** indirect
record, including records shaders wrote. `draw.rs::execute_indirect` goes to
`batched` / `indirect::bound` / `bound_ahead` after `args.refresh`; the clamp
shader (`indirect.rs` `SOURCE`) enforces the budget and the same limits
(2^24 vertices/instances, 2^26 vertex instances, 65,535 groups, mesh 2^22).
There is no raw bypass for El1xr's 8-9 s freeze to take, so the flag would be
a no-op. Verdict: **keep native** — no code change, no A/B needed.

## Memory trims (HEAP_POOL_TRIM, TRIM_IDLE_RINGS)

`VICTORY_HEAP_POOL_TRIM=1` and `VICTORY_TRIM_IDLE_RINGS=1` (default off,
commit `a4b8dc2a`): the pools keep only two empty
blocks when either is set, so the once-a-second sweep gives the rest back,
and spare list scratch chunks are released every 5 s. `DROP_DXIL_AHEAD` was
**not** ported: `HostShader.dxil` is a plain `Vec<u8>` inside
`OnceLock<Translated>` and this tree has no disk-cache reload path for it;
clearing it would break pipeline creation/replay. That is a separate
translation-cache refactor, not a trim.

| Run | Draws | fps | ms | GPU ms | Refresh ms | RSS peak | MemAvailable min | Guard |
|---|---:|---:|---:|---:|---:|---:|---:|---|
| Phase 0b reference | 4,292 | 1.08 | 929.4 | 387.0 | 184.7 | not sampled | 127 MiB | fired |
| trims on | 4,529 | 1.60 | 625.19 | 304.7 | 200.7 | 13.1 GiB | 766 MiB | **did not fire** |

The trims run completed two accepted world frames at 4,529 draws and exited
on the test's two-frame hook, not the RAM guard; the 286 s run is the short
form of the 10-minute goal (the rules forbid a 10-minute run here). Peak RSS
was 13.1 GiB, **not lower** than the 12.5 GiB target: the trims buy free
headroom (766 vs 127 MiB) and no frame-time cost, not a smaller resident
title. Verdict: **keep** both flags as opt-in (default off) for the headroom,
but they do not solve the 12.5 GiB peak; the 10-minute run remains unproven.

## Copy-back and in-place memory

Existing `VICTORY_INPLACE` (level 2: windows outside buffers and title buffers)
places a host heap over title memory, so shaders read/write it directly; it
does **not** remove the remaining copy-back. `VICTORY_ALIAS_COPY` is a
texture-alias optimization, not this path.

| Sample | Draws | Total ms | Copy-back ms | Copy-back MB | In place |
|---|---:|---:|---:|---:|---|
| Phase 0b reference | 4,292 | 929.4 | 208.8 | 37.7 | off |
| `VICTORY_INPLACE=2` | 3,670 | 932.7 | 219.5 | 35.5 | 71 windows 336 MB + 3,600 buffers 67 MB |

The in-place run turned down **1,084** windows/buffers: 703 not committed
whole, 369 not one region (scattered pages), 12 not read-write. Those keep a
host copy. The 219.5 ms / 35.5 MB copy-back is the `Host::settle` /
`hand_back` path for them: the title's CPU read of a shader-written range in
a buffer whose pages are not one committed private region finds only the
host copy up to date, so it must be copied back before the read. Opening a
scattered buffer would need the title to allocate it whole, or a card-side
read; neither is available without changing what the title reads. No matched
4,292 sample was reached (guard at 106 MiB, 3,670 draws), and copy-back did
not fall.

Verdict: **leave `VICTORY_INPLACE` off** (revert/do not enable); it removes
copy-back only for the 336 MB + 67 MB it can open, not for the 369 scattered
buffers that force the remaining 208.8 ms. `VICTORY_ALIAS_COPY` does not
address buffer readbacks.

## GPU program breakdown (timing run)

Diagnostics build, `VICTORY_GPU_TIMING=1 VICTORY_D3D12_DRED=1
VICTORY_SHADER_NAMES=1`, one world sample: **4,890 draws, 0.35 fps /
2,865.16 ms** (the timing run sends every list on its own; the ranking is the
card's own). The card's noted commands summed **289.2 ms/frame**; top 15:

| # | Program | ms/frame | commands |
|---:|---|---:|---:|
| 1 | mesh `f0c7efd2aceb2aaa` + pixel `7d85c9cab3c80721` | 41.80 | 490 |
| 2 | compute `90a0692af4320129` (unnamed) | 19.03 | 3 |
| 3 | compute `72f552f4553fb5f9` (unnamed) | 13.83 | 1 |
| 4 | `CS_PedStandardSkinning_5` | 12.52 | 18 |
| 5 | `CS_DepthCopy` | 12.51 | 3 |
| 6 | compute `3cf39f4495b908d0` (unnamed) | 10.49 | 42 |
| 7 | compute `dd24ff46af3ae6ee` (unnamed) | 10.05 | 3 |
| 8 | mesh `7eefb872d56bb1d8` + pixel `8c5512c9589ff899` | 9.24 | 32 |
| 9 | `CS_PedStandardSkinning_8` | 7.56 | 74 |
| 10 | alias copy | 6.62 | 77 |
| 11 | `CS_SolvePerVertConstraint` | 5.89 | 22 |
| 12 | `CS_InterpolateStrands` | 5.85 | 17 |
| 13 | `CS_PedStandardSkinning_0` | 5.78 | 19 |
| 14 | `CS_WavePerSplineConstraint_32` | 5.09 | 19 |
| 15 | `CS_PedStandardSkinning_11` | 4.98 | 11 |

Top 15 = **171.24 ms** of the 289.2 ms noted; the other **118.0 ms** is 922
kinds (small mesh/compute/indirect commands), not one missing program. The
docs' 347 ms frame leaves ~176 ms outside the noted commands (the layer's own
lists, copies, preludes and waits). The "other ~185 ms" is therefore mostly
many small commands, not a single hot shader; the largest named item is the
unnamed world mesh pair at 41.8 ms, then the two unnamed compute programs at
19.0/13.8 ms. Ped skinning is 12.52 + 7.56 + 5.78 + 4.98 = 30.8 ms in this
run (plus the other Ped variants below the cut).

Verdict: **measurement only, keep no code changes**; diagnostic binary
restored to the stable `pre-gputiming` build.

## Native path — world opaque mesh material

The full per-command timing picks the world mesh pair `f0c7efd2aceb2aaa` +
`7d85c9cab3c80721` as the most expensive material: **41.80 ms/frame in 490
commands = 0.0853 ms/draw** at the 4,890-draw timing sample. `docs/native-path.md`
documents the native Pascal pipeline: the layer already provides the mesh
layout (`threads 128`, `max_vertices 128`, `max_primitives 128`,
`vertex_dwords 8`), root constants/table CBVs, the bindless view heap and
texture residency; the console shader expands 128 vertices/primitives per
group, carries position/clip distance/colour/four texcoords and writes two
targets. The native equivalent replaces the mesh/wave64 path with a 32-lane
compute cull/expand pass writing a compact vertex/index buffer and an
ordinary indexed draw + 32-lane pixel shader, with explicit material
textures instead of bindless heap indices. Target: ≤0.085 ms/draw against
the current 41.80 ms / 490 draws.

Verdict: **documentation only, no code change**; keep the document, no
runtime A/B was run.

## Copy-back allocation: why the 369 buffers cannot be one region

`VICTORY_INPLACE=2` already opens what it can: 71 windows / 336 MB and
3,600 title buffers / 67 MB. The copy-back stays **219.5 ms / 35.5 MB** at
3,670 draws because 1,084 ranges are turned down: 703 not committed whole,
**369 not one region**, 12 not read-write.

The 369 are title buffers whose pages are mapped in several section views,
so `inplace::committed_whole` (`VirtualQuery`) sees several regions. The
layout is not chosen by a D3D12 call: it is decided before D3D12 by
`XMemVirtualAlloc` (`crates/victory-hle/src/modules/xmem.rs:87`), which
makes a 64 KiB **placeholder** for `PAGES_64K`, and by
`XMemMapPhysicalPages` / `XMemMapPhysicalPagesScatter`
(`xmem.rs:1250/1319`), which maps the title's chosen physical-page numbers
through `MapViewOfFile3` one run of consecutive section slices at a time.
`ID3D12Device::CreateCommittedResource` (device slot 0xd8) and
`CreateCommittedResourceX` (0x260) only make the layer's host copies; they
never own the title's CPU pages, so they cannot make those pages one
region.

Making the 369 contiguous at allocation time would require the HLE to
replace the title's page pool with a single committed private allocation
and copy the section pages into it. That breaks the title's aliasing,
decommit and view semantics (`XMemMapPhysicalPages` maps and unmaps views
over placeholders) and the layer does not know at `XMemVirtualAlloc` which
buffers will later be read back. D3D12 has no managed resource for title
CPU memory and a persistent mapping is not available for a custom heap
made of scattered pages. The only safe fix is in the title's physical-page
allocator (consecutive pages for buffers it reads); the layer cannot force
it without changing what the title reads.

Verdict: **no code change**; copy-back remains 208.8 ms at 4,292 draws.

## Command-kind cost and batching

From the diagnostics timing run (4,890 draws, 289.2 ms of noted card
commands). Top 30 kinds by time; `us/command` is the card's time divided by
its commands, not pure overhead:

| # | Kind | cmds/frame | ms/frame | µs/cmd |
|---:|---|---:|---:|---:|
| 1 | mesh `f0c7efd2` + pixel `7d85c9ca` | 490 | 41.80 | 85.3 |
| 2 | compute `90a0692a` (unnamed) | 3 | 19.03 | 6,343 |
| 3 | compute `72f552f4` (unnamed) | 1 | 13.83 | 13,830 |
| 4 | `CS_PedStandardSkinning_5` | 18 | 12.52 | 695.6 |
| 5 | `CS_DepthCopy` | 3 | 12.51 | 4,170 |
| 6 | compute `3cf39f44` (unnamed) | 42 | 10.49 | 249.8 |
| 7 | compute `dd24ff46` (unnamed) | 3 | 10.05 | 3,350 |
| 8 | mesh `7eefb872` + pixel `8c5512c9` | 32 | 9.24 | 288.8 |
| 9 | `CS_PedStandardSkinning_8` | 74 | 7.56 | 102.2 |
| 10 | alias copy | 77 | 6.62 | 86.0 |
| 11 | `CS_SolvePerVertConstraint` | 22 | 5.89 | 267.7 |
| 12 | `CS_InterpolateStrands` | 17 | 5.85 | 344.1 |
| 13 | `CS_PedStandardSkinning_0` | 19 | 5.78 | 304.2 |
| 14 | `CS_WavePerSplineConstraint_32` | 19 | 5.09 | 267.9 |
| 15 | `CS_PedStandardSkinning_11` | 11 | 4.98 | 452.7 |
| 16 | `GenerateShadowMasks_HairOnly` | 1 | 4.87 | 4,870 |
| 17 | compute `82a2ad6d` (unnamed) | 1 | 4.62 | 4,620 |
| 18 | `CS_InterpolateStrandStyle` | 19 | 4.15 | 218.4 |
| 19 | indirect `Gather_Classified` | 1 | 3.49 | 3,490 |
| 20 | compute `21d27f78` | 7 | 3.10 | 442.9 |
| 21 | `CS_PedStandardSkinning_9` | 6 | 3.09 | 515.0 |
| 22 | compute `098fc28e` | 11 | 2.47 | 224.5 |
| 23 | `CS_PedStandardSkinning_1` | 26 | 2.46 | 94.6 |
| 24 | compute `b2b782b5` | 15 | 2.35 | 156.7 |
| 25 | compute `0e45e59e` | 7 | 2.26 | 322.9 |
| 26 | compute `8080af82` | 13 | 2.16 | 166.2 |
| 27 | compute `da1656ad` | 17 | 1.97 | 115.9 |
| 28 | compute `ae83305f` | 2 | 1.94 | 970.0 |
| 29 | compute `14264103` | 1 | 1.86 | 1,860 |
| 30 | compute `4115dd63` | 22 | 1.80 | 81.8 |

Top 30 = **213.83 ms in 980 commands**; the other 908 kinds hold
**75.4 ms** in ~4,742 commands (small indirect/mesh/compute). The 30 kinds
are 30 different pipelines, so a batched path can only collapse commands
within a kind, not all into one.

Per-command evidence: the cheapest high-count kinds are **3.3 µs** (512
indirect mesh commands, 1.68 ms) and **6.1 µs** (221 compute `e30970f1`,
1.34 ms). The Phase 0b list translation is **15.9 ms for 4,292 draws**
(~3.7 µs/draw); descriptor mirroring is 722 changed pages / 1.15M slots /
5,583 new records a frame; 588 indirect executions could be joined but
`VICTORY_INDIRECT_MERGE` is off.

Merging the top 30 kinds into 30 batches removes **950 command boundaries**:
at 3.3-6.1 µs each, **3.1-5.8 ms** of card time, plus ~3.5 ms of the list
translation's per-command work — a **~7-9 ms/frame upper bound**, not the
118/75 ms of shader work. The 41.80 ms mesh pair is 490 draws of shader work;
batching it saves its command boundaries, not its 41.8 ms. The real batching
wins are the 512 indirect mesh commands (1.68 ms) and 221 `e30970f1`
dispatches (1.34 ms), not the heavy compute.

Verdict: **measurement only, no code change**; a batched path would buy at
most ~7-9 ms at 4,890 draws, while the 213.8 ms top-30 is shader work.

## Pipeline dump: mesh `f0c7efd2aceb2aaa` + pixel `7d85c9cab3c80721`

One-shot `VICTORY_PIPELINE_DUMP` (diagnostics, default off; the log-only
instrumentation was reverted). Shader digests: **mesh
`f0c7efd2aceb2aaa`**, **pixel `7d85c9cab3c80721`**.

The dump is a **depth-only mesh prepass**, not a colour material:

- blend disabled on all eight targets, write mask 0;
- `NumRenderTargets: 0`;
- depth enable/write, `DepthFunc 4` (LESS_EQUAL), stencil off;
- cull 3 (none), fill 3 (solid), front counter-clockwise;
- depth format **55 = DXGI_FORMAT_D16_UNORM**, samples 1;
- `MeshLayout { threads: 128, max_vertices: 128, max_primitives: 128,
  vertex_dwords: 8 }`, `expanded=false`;
- host: **mesh fallback**, `"host mesh pipeline, run as compute"`, shaders
  `[mesh f0c7, pixel 7d85]`.

It draws the world's depth prepass for opaque geometry: the mesh program
expands 128 vertices/primitives per group, the pixel stage writes depth only
(no colour targets), and the host runs the mesh program as 128-thread
compute plus a fallback vertex/pixel draw.

**Correction to the 32-draw reading:** the 41.80 ms entry is **490
commands/frame** (85.3 µs each, longest 3.88 ms), not 32 draws. The
32-command entry is the other mesh pair `7eefb872d56bb1d8` +
`8c5512c9589ff899`, **9.24 ms / 32 commands = 288.8 µs/draw**, which is the
opaque colour candidate (six render targets in the slow-list listing). If a
different run has 32 draws of the `f0c7` pass, that is 1.31 ms/draw; the
timing run we have is 490.

Why 41.8 ms: 490 depth-only draws at 1280x720; the mesh fallback expands a
128-vertex/128-primitive group per draw, and the depth fill/alpha work runs
for each, with 490 command boundaries. It is not one hot shader: the
longest single command is 3.88 ms, and the total is the sum of 490
85 µs commands.

Native path: a 32-lane compute cull/expand pass writing a compact
vertex/index buffer, then one or a few indirect **depth-only** draws (no
colour targets, D16 depth). This removes the mesh fallback compute and 489
command boundaries; the depth fill remains. Target: **≤0.085 ms/draw** for
490 draws (41.8 ms/frame), or ≤0.289 ms/draw for the 32-draw colour pair
(9.24 ms); no native A/B was run.

Verdict: **measurement only, no code change**; dump instrumentation
reverted, stable binary restored.

## 10-minute run (Series S, trims on)

`VICTORY_CONSOLE_PROFILE=series-s`, stable own-upscaler output profile
(960x540, render scale 0.5), `VICTORY_HEAP_POOL_TRIM=1
VICTORY_TRIM_IDLE_RINGS=1`, captures off, both guards on (VRAM 11,180 MiB,
host RAM 128 MiB). `timeout 600` on the headless runner, no cache dropping.

- **Guard fired**: `host RAM available 103 MiB < 128 MiB` at 10 minutes. The
  run stopped there; the world was not reached.
- **Frames**: 4,447 presents (title frame at the last first-bind). The frame
  lines cover the last 238 s of loading/menu.
- **fps over time**: first 60 s **24.15 fps** (41.4 ms, 8 draws); last 60 s
  **0.36 fps** (2,772 ms, 1,405 draws); whole logged window 1.45 fps
  (688.5 ms, 379 draws). This is the loading/menu collapse, not a steady
  world; there is no world fps to compare over 10 minutes.
- **RSS peak**: **15.07 GB** (15,066,948 KiB); `MemAvailable` fell to the
  103 MiB that tripped the guard.
- **Device loss**: none (no `device removed`, no new kernel OOM/Xid; the
  only OOM in the boot log remains the 05:57:59 one).

The trims did not keep the host above the 128 MiB guard when the cache was
not dropped: the short 4,529-draw run's 766 MiB came with the cache dropper.
The 10-minute goal is **not met**; the run never reached the world.

Verdict: **revert the trims as a RAM-wall fix** (they remain opt-in, but do
not complete a 10-minute run); the 10-minute/long-session path is still
blocked by host memory.

## Native depth-prepass prototype: blocked at the input

Target: replace the mesh fallback depth prepass (`f0c7efd2` + `7d85c9ca`,
**41.80 ms / 490 commands = 85.3 µs/draw**) with a 32-lane cull/expand pass
plus one or a few indirect depth-only draws.

The tree has no native meshlet/vertex input to expand. The fallback path
(`draw.rs::dispatch_mesh_fallback`, `indirect_mesh_fallback`) only has the
**translated** console mesh program (`MeshFallback.compute`), its translated
fallback vertex shader, and the output rings (`u0` 8 dwords/vertex, `u1`
indices, `u2` primitives). The title's input buffers and their record layout
are root descriptors consumed inside that translated shader; the layer never
decodes them. `docs/native-path.md` describes the desired cull/expand, but
the actual meshlet/vertex format (stride, indices, per-group records) is not
in the tree, the cache or the docs.

A prototype that only replaces the final draw would still run the console
mesh compute, so it cannot answer the gate and is not the requested “no
console translation, no mesh fallback”. Implementing the real native pass
requires reverse-engineering the title's meshlet input layout from the
translated mesh program and its bound buffers — a separate project, not a
flag in this layer.

Gate: **not met / not measurable**. There is no 3x-cheaper measurement;
85.3 µs/draw is the current translated mesh-compute plus draw. **30 fps is
not reachable on this layer through this route** until that input format is
decoded and a native cull/expand exists; no code was shipped.

Verdict: **revert/no code**; the native-depth prototype is blocked on the
missing title meshlet format, not on a tuning or command-overhead limit.

## Memory growth: 10-minute run

Same run as the previous section (Series S, trims on, no cache dropping).
RSS is the summed RSS of `victory.exe run`/`game_scarlett_master`; draws are
the frame line's `draws/frame` (not cumulative); memory columns are from the
`the card's memory this process holds` line.

| time | draws/frame | RSS GiB | card MB | PC shared MB | host textures MB |
|---|---:|---:|---:|---:|---:|
| 21:22:40 | 0 | 2.71 | 855 | 209 | 365 |
| 21:23:17 | 10 | 2.93 | 1,166 | 205 | 602 |
| 21:24:29 | 1 | 4.78 | 2,382 | 1,019 | 1,393 |
| 21:24:53 | 1 | 6.48 | 8,470 | 969 | 7,366 |
| 21:25:30 | 1,114 | 13.02 | 10,848 | 11,617 | 7,562 |
| 21:26:02 | ~1,500 | **14.37** | 10,848 | ~18,000 | ~7,500 |
| 21:26:38 | 1,452 | 11.17 | 10,848 | 21,294 | 7,513 |

The growth is **time/streaming-driven, not draw-driven**: RSS rises from 2.7
to 14.4 GiB while draws/frame stay in the tens to ~1,500, then the last
samples fall as the guard kills the run. Peak RSS 14.37 GiB (15.07 GB
decimal); `MemAvailable` fell to 103 MiB.

Top three by bytes held:

1. **PC shared card memory: 21,294 MB** — the host memory WDDM shares with
   the card; grows 127 -> 21,294 MB. This is the dominant consumer and is
   not a layer pool.
2. **Host texture copies: 7,513 MB held** (peak 8,127 MB) — the layer's
   `host textures alive`; grew 194 -> 8,127 MB as the texture queue uploaded
   64,598 textures / 25,068 MB since start. This is the one layer-owned
   allocation that tracks the run.
3. **Page cache / staging and list pools**: no separate page-cache counter
   exists in the log; the remaining `MemAvailable` collapse is consistent
   with page cache but is not attributed. The layer's bounded pools are
   card copies 150 MB, texture blocks 3 x 64 MB, staging 3 blocks and list
   scratch under 128 MB — these do not grow with time.

No per-frame host allocation leak of comparable size is visible: new host
lists are ~100/frame and closed after the lists; descriptor mirroring is
~200-400 changed pages/frame with fixed host heaps; card copies stay 150 MB.
The growth is the title/card shared memory and the host texture copies, not
the descriptor/list/staging pools.

Verdict: **measurement only, keep no code change**; the guard death is
attributable to shared card memory + host textures + page cache, not a
per-frame list/descriptor leak.

## Small-object cull sweep: draws vs fps (steady world)

The existing `VICTORY_SMALL_CULL` was swept at the measurement profile
(`own-upscaler`, LOD 0.35, vehicle bias 0.5, 1280x720 at 0.75 render scale,
captures off, no cache dropping) with the host RAM guard at 512 MiB and the
VRAM guard at 11,180 MiB. Runs without `VICTORY_EXIT_AFTER_WORLD_FRAMES` were
allowed to settle; the depth-prepass `f0c7efd2` first bind and the per-second
frame lines separate the loading stream from the steady world.

**The 3-frame exit samples at cull 8/16 are not steady state.** They stopped
1.0-2.5 s after the depth prepass first bound, when the world was still
streaming: cull 8.0 gave 1,849 draws / 646.2 ms and cull 16.0 gave 1,603 /
631.8 ms, but the same cull settings later settle at 3,446 and 1,086 draws.
The full run needed ~80 s after the depth prepass bind to reach 3,860 draws.
Those early numbers must not be read as 50%/25%.

Steady points (last frames before the 512 MiB host guard stopped the run):

| cull | draws | ms/frame | fps | GPU ms | prep ms | copy-back ms | ms/draw |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 2.5 (full) | 3,860 | 1,007.1 (last); 3-frame 1,107.6 | 0.99; 3-frame 0.90 | 272.0 | 406.1 | 203.0 | 0.261 |
| 8.0 | 3,464 (3,446-3,496) | 1,094.3 median (706.3 best) | 0.91 (1.42 best) | 308.2 | 433.5 | 209.8 | 0.316 |
| 12.0 | 1,317 (1,170-1,370) | 1,018.4 median | 0.98 | 251.1 | 395.9 | 233.0 | 0.773 |
| 16.0 | 1,086 (918-1,166) | 672.4 median (624.2 best) | 1.49 (1.60 best) | 167.1 | 332.2 | 123.5 | 0.619 |

The 4,292/929.4 reference is a different streaming sample of the same
opening; the full re-measure here is 3,860/1,007.1 (0.99 fps). The direction
is unchanged.

**No stable 50% point.** The cull is a cliff, not a dial: 8.0 still draws
3,446-3,496 (89% of full) at essentially full cost; 12.0 and 16.0 fall to
1,170-1,370 and 918-1,166 (30-28%) but with GPU/prep/copy-back variance of
about +/-50%. Intermediate 9.0/10.0 oscillate between 468 and 4,385 draws
and 436-3,677 ms/frame in the same run; 12.0/16.0 are the only settled
low-draw states measured. Lowering `VICTORY_LOD_SCALE` to 0.1 did not help:
it settled at 4,390 draws / 922.0 ms, so LOD scale is not a cull lever in
this title.

Why the fps gain is small: at 1,086 draws the frame is still 672 ms, of which
GPU 167 ms, preparation 332 ms (copies 171 ms / 92 MB, textures 37 ms) and
copy-back 124 ms; at the best cull-16 frame (1,108 draws, 624.2 ms) the GPU
alone is 113 ms. The fixed cost is 6x the 100 ms 10 fps budget before any
draw work. Per-draw cost rises from 0.261 ms at full to 0.619 ms at 1,086
draws, so the 0.216 ms/draw linear model does not extrapolate downward.

Verdict: **revert the cull-as-fidelity path; keep no code change.** The
small-object cull cannot produce the requested 50%/25% steady draw counts,
and even its 28% point is 1.5 fps. **10 fps is not reachable on this layer by
culling small objects**; the next work must attack the fixed GPU compute,
copy-back and preparation, not draw count.

## Texture/card budget sweep: 4, 6 and 8 GB

Series S profile at 960x540 (render scale 0.5), own-upscaler, trims on,
captures off, no mip dropping, textures not placed in the PC, host RAM guard
128 MiB, VRAM kill 11,180 MiB, `VICTORY_TEXTURES_IN_PC=0`,
`VICTORY_TEXTURE_DROP_MIPS=0`. `VICTORY_TEXTURE_BUDGET_MB=B` and
`VICTORY_VRAM_BUDGET_MB=B` for B = 4096, 6144, 8192: the host-copy budget
and the card budget were moved together, so the card-side texture pool sits
under the same B while buffers and targets come out of it. Title data on
disk was untouched.

| B (MiB) | shared spill peak | RSS peak | host textures peak | card in use peak | world start | stopped | world fps median (last 60 s) | max draws |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 4,096 | 23,886 MB | 15.17 GiB | 2,852 MB | 10,807 MB | 165.5 s | 358 s | 0.87 (0.60) | 3,867 |
| 6,144 | 23,304 MB | 15.42 GiB | 2,775 MB | 10,800 MB | 155.3 s | 311 s | 0.90 (0.50) | 7,037 |
| 8,192 | 22,514 MB | 14.99 GiB | 2,755 MB | 10,801 MB | 149.6 s | 293 s | 0.96 (0.60) | 6,859 |

All three runs reached the world (depth-prepass `f0c7efd2` first bind) and
drew 3,867-7,037 in it. **None held 10 minutes**: the host-RAM guard fired
at 107, 79 and 120 MiB (below 128) after 358, 311 and 293 s, i.e. 193, 156
and 144 s into the world. No device loss. Swap used 6.0-8.1 GB.

The spill barely moves: **23.9 -> 22.5 GB (-1.37 GB, -5.7%)** while the
budget doubles from 4 to 8 GB. RSS stays 15.0-15.4 GiB in every case. The
layer's own host textures stay at **2.8 GB, far under all three caps**, and
the card's in-use stays **10.8 GB**: the cap starves the texture pool (the
title's card memory already fills the budget) but does not reduce the
title's card or shared memory. The shared spill is title memory, not
texture residency. A larger budget lets more of the world stream (max draws
3,867 -> 7,037 -> 6,859), but fps stays at 0.5-1.0 and the last minute is
0.5-0.6 fps.

Minimum VRAM: at the 8 GB cap the measured working set is **10.8 GiB on the
card + 22.5 GiB shared = 33.3 GiB**. A 32 GB card is short; the minimum is a
**36 GB-class card (34 GiB usable)** or larger, with headroom.

Verdict: **revert the budget-as-memory-fix; keep no code change.** Bounding
host/card texture residency does not stop the shared-memory wall; all three
budgets die on the 128 MiB host guard, and the remaining 22.5 GiB is the
title's working set. The budgets remain opt-in, not a 10-minute fix.

## Four upstream items: audit and A/B (T17)

Reference: **4,292 draws / 929.4 ms** (GPU 387.0, refresh 184.7,
copy-back 208.8). The 4,292-draw frame was not repeatable in the current
memory state: the same cull-2.5 profile's first world frame varied
4,087-7,006 draws and 527-1,172 ms between runs. The closest A/B samples
were cull 3.0 at **4,166 draws / 557.0 ms / 1.80 fps** (last 3,566 /
552.2, GPU 262.2, back 135.2) and cull 2.9 at **4,087 / 977.0 ms /
1.02 fps**. Protocol: 3 world frames >=4,000 draws, 128 MiB host guard,
11,180 MiB VRAM kill, captures off. The run-to-run spread is larger than
any change these items make.

| item | state in this tree | A/B at the closest 4k frame | verdict |
|---|---|---|---|
| (a) `32a688ad` name length/hash | not here; cherry-picked and built | 3,946 / 711.6 ms, GPU 334.1, back 124.3; 3,947 / 527.4, GPU 276.3, back 93.5; no 4k accepted at cull 2.5 | **revert**: no number; it hashes ambient/ray names, not the `f0c7` mesh pair |
| (b) `e46781c8` water tile slot / DS returns / LDS | already here: `85b56b990` `water_tile_append` (same container/program hash, one slot a lane), `ds_*_rtn_*` carry and `LdsOrder` in `lower.rs` | no port to A/B; existing fix default-on | **revert port**: already present |
| (c) `7b26ecba` WC_BAR + `673151e3` let-go CBV copies | already here: `b364baa70`/`d871a99fd` `VICTORY_WC_BAR` (with `WC_BAR_MIN_KB`), `4349ab56e` `ExactStore` recycling | `VICTORY_WC_BAR=1`, cull 2.9: 3,436 / 1,172.1 ms, back **237.2 ms** (baseline ~4,087 / 977.0, reference back 208.8) | **revert port; leave WC_BAR off**: no gain |
| (d) `f393a86d` overflow floor + `e8d6920d` 4/8 GB profile | not in this tree: `third_party/victory/.../windowup_floor.rs`, `commitline`, `Play-4GB-VRAM.cmd`; no `windowup` here | not applicable; T16 already measured the 4/6/8 GB caps | **revert/not applicable**: another tree; do not duplicate T16 |

(a) also does not unblock the 41.8 ms pair: its `Name` table covers the
ambient resolve/radiance/air/miss programs, and the mesh `f0c7` +
pixel `7d85` pair is still only known by digest. `VICTORY_SHADER_NAMES`
already names every compute container, so no new attribution came from it.

Verdict: **revert all four as ports; keep no code change.** (b) and (c)
are already in this tree, (a) moves no number, and (d) belongs to the
launcher tree. The 4,292 A/B itself is not stable enough to attribute
changes smaller than the 557-1,172 ms run spread; a replay/fixed-frame
harness is needed before the next port.

## T17 checked: merge blocked, water slots ported, WC_BAR already here

**(a) `32a688ad` / origin-main merge: blocked, not merged.** This fork and
`readmet3xt-lab/foxhound` have **no merge base**: `HEAD`'s root is
`b364baa70` (`foxhound 0.2.0-pre.3`) and `origin/main`'s is `4000506a1`.
`git merge --allow-unrelated-histories origin/main` produced **82 add/add
conflicts across 108 files, 16,067 deletions** (the whole Pascal tree
differs); a merge would take origin's tree over this fork. The v0.8.1
commits also differ by hash (`6c67166d` here, `e9e8f8dd` upstream). T17's
cherry-pick of `32a688ad` built and ran: 3,946 draws / 711.6 ms and 3,947 /
527.4 ms, no number moved; its `Name` table covers the ambient resolve/
radiance/air/miss programs, **not the `f0c7` mesh pair**, so the T5 unnamed
programs would not gain names from it. No merge, no code.

**(b) `e46781c8` water tile slots: ported (`43992550`).** New
`crates/victory-shader/src/emit/water_tile_slots.rs` (one list slot a lane,
same container digest and 2,112-byte program hash as our `water_tile_append`),
`emit::host_form`, the `VICTORY_WATER_TILE_SLOTS` cache key, the offline
`translate` call, and the fifth TransmissionVolumetrics digest
`c4 0b d9 53…` in the wave-wide allowlist. Our existing `water_tile_append`,
DS `_rtn_` carry and `LdsOrder` stay as the `VICTORY_WATER_TILE_SLOTS=0`
fallback. Build: release, Windows target, clean. A/B at cull 3.0 (3 world
frames >=4,000, guards on, captures off): slots-on run reached only
**1,254 draws / 820.4 ms** (last frame; no 4k world accepted), against the
stable baseline's **4,166 / 557.0 ms** and **4,087 / 977.0 ms** — the
run-to-run spread is larger than the water change. **Keep for the wave32
slot correctness**, not for an fps number.

**(c) `7b26ecba` / `673151e3`: already present.** WC_BAR is in `shadow.rs`
from `b364baa70`/`d871a99fd`, with the later `VICTORY_WC_BAR_MIN_KB`; the
let-go CBV buffer pool is `4349ab56e`'s `ExactStore`. A `VICTORY_WC_BAR=1`
run at 3,436 draws was 1,172.1 ms with **237.2 ms copy-back** (reference
208.8) — no gain, leave it off. No port.

**No-port items recorded:** `VICTORY_SKIP_PIPELINES` is implemented and
wired (`pipeline.rs:636/648`); `e8d6920d` is a Windows `.cmd` profile,
`f393a86d` needs `windowup.rs`/`ramline.rs` absent here, and `673151e3`
targets the `native/crates/vilocity-gpu` layout. None ported.

Verdict: **keep (b) only**; (a) is blocked by unrelated histories, (c) was
already present and stays off, and the do-not-port items are unchanged.

## Mesh output cache: 0% hit rate, gate failed

Prototype behind `VICTORY_MESH_CACHE=1` (256 MiB card cap): key the mesh
dispatch on the pipeline, group count, layout, the mesh stage's user data,
and the bytes/descriptor records of the root views and tables it reads; on
a hit skip the mesh compute and draw the cached vertex/index/primitive
rings; on a miss allocate a persistent card buffer, dispatch into it and
keep it. Keys were tried three ways: descriptor record words, user data
alone, and root-view bytes. All key variants keyed every dispatch (no
`no_key`), so this is a key-stability result, not a lookup failure.

Steady world, cull 3.0, 12 world frames, guards on, captures off:

| run | world | hit rate | hits | misses | entries | cache MB | clears |
|---|---|---:|---:|---:|---:|---:|---:|
| cache-on 1 | 0.9 fps / 1,091.2 ms, 3,578 draws | **0.0%** | 0 | 9,705 | 1,207 | 111 | 4 |
| cache-on 2 | 3,274 draws last | **0.0%** | 0 | 14,253 | 33 | 5 | 6 |
| cache-on 3 | 3,505 draws last | **0.0%** | 0 | 12,734 | 2,115 | 169 | 4 |

**(a) Hit rate: 0.0%.** Every dispatch missed; the cache never reused a
single expansion. The title rewrites the input record, descriptor table
record or user data every frame/dispatch even for static world geometry,
so the bytes are not stable to key on. **(b) ms saved: 0** — no compute
dispatch was ever skipped; the cache adds hashing and allocation work, and
the best run (1,091 ms) is not faster than the 557 ms no-cache sample.
**(c) Cache size/residency:** 111-169 MB of card buffers, 4-6 whole-cache
clears at the 256 MB cap; card use stayed ~10.7 GB and host textures
~1.4 GB, so the cache only consumed residency with no reuse.

Gate: **under 50% hit rate (0.0%), so stop.** The output-ring cache is not
worth the memory on this title; static geometry does not present a stable
input record. Dynamic geometry was expected to miss, but static geometry
missed too.

Verdict: **revert the cache prototype; keep no code.** The stable binary
(water-slots port, no cache) is restored; no game files touched.

## Mesh output rings are view-dependent: T19 dead

Before building any cache, the three rings of the depth-prepass mesh program
(`f0c7efd2aceb2aaa`, pixel `7d85c9ca`) were captured as bound after the
compute dispatch, four consecutive world frames, two runs. Diagnostic
`VICTORY_RING_DUMP=1` put u0/u1/u2 in a CPU-mapped writeback buffer, waited
for the previous frame's submissions (`settle_for_present`) and byte-compared
consecutive captured frames; the code was then removed. Cull 3.0, guards on,
captures off. Camera rotation: scripted key `L` (the stand-in pad's right
stick, camera) held from 230 s to 330 s.

| run | frames | ring | first diff | differing bytes | verdict |
|---|---|---|---:|---:|---|
| still | 1.77 fps / 566.0 ms, 8 world frames | u0 | 0 | 35,924 / 36,089 | differs |
| still | | u1 | 4 | 7,623 | differs |
| still | | u2 | – | 0 | identical |
| rotating | 0.93 fps / 1,077.6 ms, 8 world frames | u0 | 0 | 14,323 / 36,089 | differs |
| rotating | | u1 | 12,288 (then 4) | 51 (then 7,623) | differs |
| rotating | | u2 | – | 0 | identical |

Sample hashes (rotating, frames 4422 -> 4423): u0
`c6bf8af4dc48523d` -> `6dbe047fae3d0c44`; u1
`84629b040d53fdd8` -> `386949a214fd3b25`; u2
`cbf29ce484222325` unchanged. A later pair (4424 -> 4426) was identical in
all three rings, so this is not a broken capture or a stale read.

**u0 changed first, at byte offset 0** — the vertex ring's first record. The
mesh program bakes the world-to-clip transform into u0; u1 (corner indices)
also moves; u2 (primitive/cull records) does not. The rings are therefore
**view-dependent**: under camera motion u0 is never stable, and even with
the camera still it varies as the world streams. T19's premise — static
world geometry expands to the same bytes every frame — does not hold on
this title.

Verdict: **the output-ring cache is dead; stop T19.** This independently
confirms the earlier 0.0% cache hit rate. The cache and the capture code
were reverted; the stable water-slots binary is restored; no game files
touched.

## Title settings object: S/X dump, single-field flips (T22)

`VICTORY_SETTINGS_DUMP` on both profiles (Series S and Series X, 2 s and 6 s
snapshots) gave **39 differing u32 fields** in the 0x400-byte object (the
doc's 41 was from a different snapshot state). `VICTORY_SETTINGS_SET=<off>:<X
value>` flipped one field at a time on the Series S profile; cull 3.0,
3-frame world sample, both guards on, captures off, one short run each.
Pictures were not captured, so "picture" below is the draw count and whether
the world-frame hook fired; no device loss or guard stop occurred in any run.

Baseline: **1,184.1 ms, 3,427 draws, 3-frame world**. Deltas below are the
world 3-frame ms; rows marked "no" did not accept a world frame (the last
frame line is used).

| field | S | X | ms (delta vs base) | draws | world |
|---|---:|---:|---:|---:|---|
| +0x050 | 1 | 2 | 977.5 (-206.6) | 3281 | yes |
| +0x054 | 0 | 2 | 945.1 (-239.0) | 3424 | yes |
| +0x060 | 1 | 2 | 1108.9 (-75.2) | 3556 | yes |
| +0x068 | 0 | 2 | 1249.9 (+65.8) | 4714 | yes |
| +0x080 | 0 | 2 | 700.6 (-483.5) | 1502 | no |
| +0x084 | 1 | 2 | 1305.8 (+121.7) | 3580 | yes |
| +0x0a8 | 0 | 2 | 1301.9 (+117.8) | 3894 | yes |
| +0x0b4 | 1 | 0 | 1136.2 (-47.9) | 4145 | yes |
| +0x0c8 | 1061997773 | 1065353216 | 3092.3 (+1908.2) | 1828 | no |
| +0x0cc | 0 | 2 | 734.6 (-449.5) | 3008 | yes |
| +0x0d0 | 0 | 2 | 1431.9 (+247.8) | 4540 | yes |
| +0x114 | 0 | 1 | 1333.3 (+149.2) | 3331 | yes |
| +0x128 | 0 | 2 | 1329.8 (+145.7) | 2315 | no |
| +0x14c | 0 | 1 | 1784.0 (+599.9) | 3710 | yes |
| +0x150 | 0 | 1 | 1530.9 (+346.8) | 4006 | yes |
| +0x154 | 0 | 1 | 1226.7 (+42.6) | 3505 | yes |
| +0x16c | 0 | 1 | 821.5 (-362.6) | 1409 | no |
| +0x178 | 0 | 1 | 1152.7 (-31.4) | 3510 | yes |
| +0x180 | 0 | 1 | 1395.7 (+211.6) | 4209 | yes |
| +0x188 | 1 | 3 | 1102.3 (-81.8) | 3475 | yes |
| +0x18c | 0 | 2 | 1840.7 (+656.6) | 3771 | yes |
| +0x190 | 0 | 1 | 1151.4 (-32.7) | 3511 | yes |
| +0x1b4 | 1 | 2 | 1283.0 (+98.9) | 3504 | yes |
| +0x1b8 | 1 | 2 | 1277.4 (+93.3) | 3386 | yes |
| +0x1c0 | 0 | 1 | 592.9 (-591.2) | 848 | no |
| +0x1cc | 0 | 1 | 994.0 (-190.1) | 3586 | yes |
| +0x1d0 | 3217031168 | 0 | 684.7 (-499.4) | 1546 | no |
| +0x1e8 | 1 | 0 | 1185.1 (+1.0) | 3984 | yes |
| +0x1ec | 3840 | 0 | 0.0 (-1184.1) | 0 | no |
| +0x1f0 | 2160 | 0 | 0.0 (-1184.1) | 0 | no |
| +0x224 | 2365587539 | 2365587544 | 2502.5 (+1318.4) | 7528 | no |
| +0x238 | 1 | 2 | 862.9 (-321.2) | 3793 | yes |
| +0x23c | 1 | 2 | 792.4 (-391.7) | 1886 | no |
| +0x240 | 1 | 2 | 1282.2 (+98.1) | 3530 | yes |
| +0x244 | 1 | 2 | 1166.2 (-17.9) | 3071 | yes |
| +0x280 | 1 | 2 | 1552.2 (+368.1) | 4677 | yes |
| +0x284 | 1 | 2 | 877.5 (-306.6) | 1116 | no |
| +0x298 | 1 | 2 | 1116.4 (-67.7) | 3838 | yes |
| +0x2a0 | 3735928559 | 3203381950 | 3456.4 (+2272.3) | 7191 | no |

Families by observed effect (draw count is the picture proxy):
- **Draw distance / crowd / particles** (large draw-count changes):
  `+0x068` 4,714 draws (+66 ms), `+0x0d0` 4,540 (+248), `+0x150` 4,006
  (+347), `+0x180` 4,209 (+212), `+0x1e8` 3,984 (~0), `+0x280` 4,677
  (+368). More objects, more ms — consistent with visibility/crowd controls.
- **Quality levels with fewer draws and less ms** (candidates, but change
  content): `+0x050` -207 ms / 3,281 draws, `+0x054` -239 / 3,424,
  `+0x0cc` -449 / 3,008, `+0x1cc` -190 / 3,586, `+0x238` -321 / 3,793,
  `+0x298` -68 / 3,838.
- **Quality levels that cost ms without more draws** (likely shader work):
  `+0x14c` +600, `+0x18c` +657, `+0x114` +149, `+0x084` +122,
  `+0x1b4` +99, `+0x240` +98.
- **Non-quality / structural fields**: `+0x2a0` `deadbeef`/`beefbabe` is a
  sentinel, `+0x224` a bitmask, `+0x1ec`/`+0x1f0` resolution-like
  (3840/2160 -> 0), `+0x0c8`/`+0x1d0` floats. Flipping these either stopped
  world acceptance or changed ms with no clean attribution. `+0x080`,
  `+0x0c8`, `+0x128`, `+0x16c`, `+0x1c0`, `+0x1d0`, `+0x1ec`, `+0x1f0`,
  `+0x224`, `+0x23c`, `+0x284`, `+0x2a0` all failed the world hook.

**Below-S profile**: 30 fields with S=1/2 set to 0. Result: no accepted world
frame; last frame **907.6 ms**, 1,980 draws, GPU **263.8 ms** (+24.8 vs the
baseline's 239.0), copy-back 166.4 ms. It neither reached a steady world nor
lowered GPU time.

Verdict: **revert / keep no field.** Every single-field change that lowered
ms also changed the world's draw count (content), and the below-S profile
broke world acceptance and raised GPU time. These fields are not a clean GPU
lever without a fixed-frame replay harness; no game files were touched and
the stable binary is unchanged.

## Fixed-scene measurement harness and the noise floor

Built as a measurement tool only (`67ae9c838`; no optimisation). `VICTORY_HARNESS=1`
with `VICTORY_HARNESS_FRAMES=N`, `..._WARM=K`, `..._SPREAD=P` and
`..._REPORT=<file>`: after the depth-prepass pipeline (`f0c7efd2`) first
binds, the layer waits for K consecutive accepted frames whose draws are
within P% and whose texture-queue due count is stable, then captures N
frames, writes each frame's ms/draws/due plus median/p10/p90 and a
`verdict=OK|REFUSE`. If the captured draws vary by more than P%, the report
says `REFUSE` and the number is not used for attribution. The camera is held
(no rotation key), the spot is the opening world, cull 8.0, guards on,
captures off. `VICTORY_HARNESS_FORCE=1` skips the stability wait and is used
only to measure the noise floor.

With stability on (P=5%, K=4-6), **no stable window was found** in several
short runs: accepted draws moved 1,074 -> 3,029 and gaps up to 2.9 s, and the
guard fired before K stable frames. The harness therefore refuses the
current "steady" scene.

Noise-floor pair: the same scene run twice back to back, no code change,
N=4, force mode, cull 8.0, 512 MiB host guard:

| run | frame ms | median | p10 | p90 | draws | draw spread | verdict |
|---|---|---:|---:|---:|---|---:|---|
| 1 | 1,099.5 / 569.8 / 753.4 / 925.7 | **925.7** | 569.8 | 1,099.5 | 1,689 / 1,506 / 1,538 / 1,544 | 11.85% | REFUSE |
| 2 | 825.7 / 944.2 / 1,126.3 / 1,051.8 | **1,051.8** | 825.7 | 1,126.3 | 1,074 / 1,179 / 1,335 / 3,029 | 146.44% | REFUSE |

**Noise floor: 126.1 ms** between the two back-to-back medians (13.6%);
within-run p10-p90 spans 301-530 ms, and draw counts vary 12-146%. The
harness refused both runs. No A/B smaller than **126 ms** (and no run whose
draw count moves more than a few percent) can be attributed; the earlier
557-1,172 ms spread is confirmed as run-to-run noise, not a code effect.

Verdict: **keep the harness, keep no optimisation.** All prior A/B verdicts
below the noise floor are unproven and must be re-measured with a stable
scene or a replay/fixed-frame harness before any port is judged.

## Copy-back attribution: in-place reason 4 is holed, not one region

**Correction first.** The 184.7 ms called "refresh" in Phase 0b is
`SPLIT[6]+SPLIT[8]` (`host.rs:9526`): refresh of the host copies of **title
memory** before submission (`shadow.rs Step::Refresh`, ~20,000 refreshes of
~4,500 copies a frame, GetWriteWatch included). It is **not** the descriptor
mirror. The mirror has `SYNCED[3]` (`descriptor.rs:903`), measured here at
70.8-161.0 ms/frame with 416-1,051 changed pages and 573k-1.53M slots
(58-137 ms asking, 5-12 ms reading/comparing, 6-10 ms making); the repo's
~13 ms figure is for 230 pages, and a full 737,983-slot mirror cost 85-86 ms
**once** (HEAP_WARM). Do not shrink the mirror to chase 184.7 ms. BAR-mapped
card memory is also refuted (237 ms vs 208.8), and intercepting
CreateCommittedResource/XMemVirtualAlloc is refuted: the title's CPU pages
are never owned by the layer.

One short world run (cull 2.5, 3 frames, guards on, captures off,
`VICTORY_INPLACE=1 VICTORY_INPLACE_WALK=1`): 0.87 fps / 1,146.7 ms world,
last frame 7,557 draws / 1,999.2 ms with **37.3 MB copy-back** (reference
37.7 MB / 208.8 ms). The diagnostics only add logging.

**(a) The 369 "not one region" buffers are holed.** The VirtualQuery walk
followed 251 of them before the run ended: **1,080 MB span, only 153 MB
committed (14%), 251/251 holed, ~11.9 regions each** (the walk capped at 12,
so real region counts are at least that). Regions alternate committed 64 KiB
`MEM_MAPPED / PAGE_READWRITE` pages (`state=0x1000 type=0x40000 protect=0x4`)
with `MEM_RESERVE / MEM_PRIVATE / no-access` gaps up to 2 MB
(`0x2000 / 0x20000 / 0x0`). Neighbouring 4 MiB spans are contiguous in VA
but **not** "every page committed, one protection"; `OpenExistingHeapFromAddress1`
cannot take them. Opening reason 4 in place would fail.

**(b) Bytes by refusal class** (cumulative MiB, `[placed, not committed,
not private/mapped, not read-write, not one region, query failed]`):
`[0, 2,372, 0, 40, 1,080, 0]`. Already in place: **74 windows / 364 MB, 0
title buffers** — no copy, refresh or copy-back for those. The per-frame
37.3 MB is not classed by a counter; proportionally it is ~25 MB in the
"not committed whole" class, ~11 MB in the scattered class and ~0.4 MB in
the not-read-write class (an estimate, not a measurement). The only bytes
a deferred route can actually fetch are the committed pages: 153 MB of the
1,080 MB reason-4 span (14%), and the committed subset of reason 1 was not
walked.

**(c) Where the 208.8 ms goes.** `CARD_STATS[5]/[6]`: 133 fetch calls
(7.4 MB) with **1.8 ms** of waits in the last frame (0.5-13.4 ms across
frames). With `VICTORY_LATE_WAIT=1` (a second short diagnostic run), the
settled line reports **title memory read 0.0 ms** in every settle; waits for
the card in settles were 13.4-21.5 ms. So the copy-back number is **not** a
D2H wait: it is CPU-side refresh/merge/copy work (preparing 427-509 ms, of
which refreshes 247-318 ms and copies 57-395 ms) plus descriptor mirroring
(70.8-161.0 ms), living on other threads. Removing copy-back would not show
as a smaller settle wait; the two costs must not be added as if serialised.

**Decision rule (written now, before any change):** the 369 do **not** carry
>=50% of the bytes as committed pages and the span is **not** usable in VA,
so **do not open them in place (route 2 is closed)**. Go to **deferred
landing**: copy-back fetched on first observed read, 64 KiB pieces per range
generation, with catch-up before a later flight overwrites; expected
**208.8 -> 50-90 ms**. Do not budget that as a serial 158 ms saving.

Verdict: **keep the opt-in walk diagnostics; keep no optimisation.** Route 2
is rejected on evidence; deferred landing is the next route to build and
measure, with this noise floor and the two-thread accounting above.

## Replay gate for the 387 ms GPU: blocked by the recorder

Premise accepted: the 387.0 ms "GPU" in Phase 0b comes from a mode that
submits each list separately, waits the fence after each and writes 4,292
timestamps a frame; the probe manufactures the non-overlap it reports. The
named posts also sum to ~498 ms for a 387 ms GPU, so the attribution does
not close. The intended check is `VICTORY_RECORD` + `victory replay`:
`--loops 5 --pace 0` for the real card span, a pace sweep for saturation vs
starvation, single `--skip-shader` posts, and `--timing detailed` minus
default for the probe cost. Gate written in advance: pace-0 span >=300 ms
means the card is saturated and phase D applies; collapse under 200 ms means
the 387 ms is an artefact and the plan reorders to CPU first.

**Blocker.** `victory replay` is `#[cfg(all(windows, feature = "diagnostics"))]`
(`apps/victory/src/main.rs:158`) and the `VICTORY_RECORD` recorder is
diagnostics-only (`host.rs:1141`). Both release+`--features diagnostics`
and `--profile diag --features diagnostics` builds were made and installed.
With `VICTORY_RECORD=<folder>` (`ALWAYS=1`, `AT=240`, `FRAMES=1`) the folder
and a 432 KB `shaders.bin` are created, the log says "frame recorder on",
and **0.9 s later the title crashes**: unhandled exception `0xc0000005` in
`d3d12core.dll+0x5910ed` (read of an unmapped address) while the recorder's
device hooks are handling unimplemented pipeline-creation methods (slots
`0x218`/`0x1c8`). WER writes a crash log; no `frame.bin`, no `notes.txt`.
Without `ALWAYS` the recorder still installs the same hooks at device
creation and behaves the same. No `frame.bin` exists anywhere under
`/home/faster` or `/run/media/faster`: the `captures/*` folders are
`VICTORY_CAPTURE` image/ops dumps, not replay captures.

Therefore none of the four requested numbers (pace-0 span, pace sweep,
skip-shader deltas, timing-delta) could be taken. The gate is **not
evaluated**: do not treat 387 ms as proven card saturation, and do not
start phase D on it. The next step is a tooling fix — defer the recorder's
device hooks until the capture trigger so boot pipeline creation is not
intercepted — then re-run this same gate. This is a measurement-tool
blocker, not evidence for either CPU-first or GPU-first.

Verdict: **no optimisation, no behaviour change**; the stable release
binary (without diagnostics hooks) is restored; game files untouched.
