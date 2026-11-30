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
