# foxhound-pascal

A local port of [FoxHound](https://github.com/readmet3xt-lab/foxhound), itself derived from
[VIctory](https://github.com/Marvisak/VIctory), to run an Xbox Series title on an **NVIDIA Pascal**
card under Linux/Proton, with no window and no system input injection.

> This repository contains no file, code or asset from the game. A legally obtained copy of the
> title is required. This project is not affiliated with the game, NVIDIA, or the upstream projects.

## Current state

The port reaches the 3D world, draws the opening beach and leaves the character visible, but **it is
neither smooth nor validated over a long play session**. Menus hold 30 fps; the measured world scene
runs at **1.3 to 1.6 fps** at 960x540 (4,292 draws, 929 ms frames). Every run is still an automated
headless test, not proof of fully controllable gameplay.

> **What the measurements established (30/11 - 01/12).** The frame is not a maximum, it is a **sum**:
> `929.4 ms ≈ GPU 387.0 + CPU 539.3`, with a 3.1 ms residual, i.e. 0.3 % overlap. The host waits for
> the fence after every submission, so the card is idle during all of the preparation and the
> preparation waits for the card. Consequence: even with an infinitely fast GPU the frame stays at
> 539 ms, and even with an infinitely fast CPU it stays at 387 ms. The full measurement log is in
> [`PASCAL-AB.md`](PASCAL-AB.md); the plan that follows from it is in [`PLAN.md`](PLAN.md).

> **Known blocker (29/11).** Seven world compute programs still overflow the pipeline workers' stack
> (1 GiB is not enough) inside vkd3d-proton's compilation. One of them is the title's temporal
> upscaler: with `VICTORY_UPSCALER=6` the world is black while the interface still draws. The profile
> therefore uses `VICTORY_UPSCALER=7` (FidelityFX fallback), which produces the image. The seven stay
> in `VICTORY_LEAVE_OUT`; putting them back kills the workers and the world pipelines never finish
> (run own18).

Reference hardware:

- Linux, Proton Experimental, gamescope headless;
- Ryzen 7 3700X, 32 GB of RAM;
- NVIDIA GeForce GTX 1080 Ti, 11 GB of VRAM;
- Series S profile, title build `v1.0.2.1`.

## What this fork adds

- **PR #961 mesh fallback**: mesh shaders that Pascal cannot run are translated to compute and then
  drawn by a fallback vertex shader.
- **Barycentrics emulation**: `SV_Barycentrics` and `attributeAtVertex` are replaced by interpolated
  corner varyings plus a per-vertex reconstruction of the values.
- **DXC fallback** for the internal HLSL shaders that the system compiler under Proton refuses, or
  whose root signature it drops.
- **FSR4 fallback**: colour-only bilinear upscale, neutral tone map and compositing of the UI's
  second plane. The neutral curve keeps 1.0 as white, compresses highlights above 0.8 and encodes in
  sRGB for an 8-bit swapchain; `VICTORY_TONEMAP=log|off` goes back to the old curve or drops it
  entirely. The title's native temporal FSR4 is not reproduced. This is the visible path of the
  720p profile: the title's own upscaler produces a black world.
- **`VICTORY_TEXTURE_DROP_MIPS` actually applied**: the switch was documented but missing from the
  code. Dropping two mips takes the world textures from 5.7 GB to 1.7 GB and the pending copies from
  8.9 GB to 793 MB (21,134 copies, 424 MB, run own11). Textures below
  `VICTORY_TEXTURE_DROP_MIN_KB` KiB (512 by default) keep all their levels.
- **The title's own engine settings** (PR #3817, sites checked byte by byte): `VICTORY_LOD_SCALE=0.35`,
  `VICTORY_SMALL_CULL=2.5`, `VICTORY_VEHICLE_LOD_BIAS=0.5`, `VICTORY_LOW_SHADOWS=1024`. World draws
  go from about 6,000 to 4,500.
- **Renderer port `VICTORY_PORT_VIEWS` + `VICTORY_INPLACE=1`**: title memory windows that are a
  single committed region (private or section view) are used in place instead of being copied.
  68 windows (324 MB) go in place; scattered views keep their copy.
- **Card memory**: `VICTORY_CARD_BUFFERS=1` and `VICTORY_CARD_WINDOWS_MB=2048` place the title's
  buffers and windows on the card. World GPU time goes from 258 ms to 105 ms; without them the
  shaders read several GB of title memory over PCIe.
- **Pipeline deduplication**: several identical pipeline objects now share a single D3D12 compile.
- **Prewarming the pipelines actually used**: `VICTORY_PIPELINE_BOOK=1` records the pipelines it
  meets and `victory warm --used` precompiles them into the driver cache. Useful in particular with
  vkd3d-proton, which does not provide `ID3D12PipelineLibrary1`.
- **Headless VRAM guard**: a clean stop before the card saturates.

## Building

Requirement: Rust `1.88` or newer. On Windows, with MSVC installed:

```powershell
cargo build --locked --release -p victory
```

For captures, the D3D12 debug layer and diagnostics:

```powershell
cargo build --locked --release -p victory --features diagnostics
```

Cross-compiling Linux to Windows with `cargo-xwin`:

```bash
cargo xwin build --locked --release -p victory --target x86_64-pc-windows-msvc
cargo xwin build --locked --release -p victory --features diagnostics --target x86_64-pc-windows-msvc
```

`dxcompiler.dll` and `dxil.dll` must be reachable at run time. The headless script currently looks
for them in `/run/media/faster/gta6/victory`.

## Headless runs

`scripts/run-headless-perf.sh` is the entry point used for measurements:

```bash
scripts/run-headless-perf.sh my-run
```

It sets up, automatically:

- `VICTORY_KEYS_FILE` for keyboard input;
- `VICTORY_CAPTURE` and `VICTORY_CAPTURE_WORLD` for images;
- `VICTORY_BARYCENTRICS=0` and `VICTORY_FSR_FALLBACK=1`;
- `VICTORY_TEXTURE_DROP_MIPS=2`, `VICTORY_TEXTURE_AWAY_MS=8000` and a 512 MB texture budget in the
  720p profile (256 MB outside it) so the world stays textured without saturating the card;
- `VICTORY_WIDE_MERGE=1` and `VICTORY_MESH_BYTES_MB=2`;
- the CPU switches of the 4 GB profile (`VICTORY_TEXTURE_NO_WAIT`, `VICTORY_JOIN_COPIES`,
  `VICTORY_CARD_REHASH_RUNS`, `VICTORY_RELAY_COPY`, `VICTORY_INDIRECT_WINDOW`,
  `VICTORY_INDIRECT_BATCH=2`, `VICTORY_CARD_STEPS=2`, `VICTORY_SHOW_AFTER`, `VICTORY_UPLOAD_AHEAD`,
  `VICTORY_MAP_THREADS=1`);
- four pipeline workers with a 1 GiB stack (`VICTORY_PIPELINE_STACK_MB`);
- a VRAM guard at 9.5 GB.

The `own-upscaler` profile is the 720p profile used for measurements:

```bash
VICTORY_PROFILE=own-upscaler scripts/run-headless-perf.sh my-run
```

It sets `VICTORY_OUTPUT=1280x720`, `VICTORY_DISPLAY_MODE=1280x720`, `VICTORY_RENDER_SCALE=0.75` and
`VICTORY_UPSCALER=7` (FidelityFX fallback). The title renders at 853x480 and the fallback presents at
1280x720. `VICTORY_UPSCALER=6` (the title's own) is black as long as its compute programs overflow
the stack. Patch sites are compared byte by byte before patching and left untouched if the title
build differs.

The script contains paths specific to the development machine. Before using it elsewhere, adapt at
least:

- `STEAM_COMPAT_MOUNTS` and `STEAM_COMPAT_INSTALL_PATH`;
- `VICTORY_CONFIG`, `VICTORY_DXC` and `VICTORY_DXIL`;
- the `cd /d ...` line and the path to `game_scarlett_master.exe` in `v-run.cmd`;
- `PROTONPATH` and `WINEPREFIX`.

### Captures

With a `diagnostics` binary, images are written to:

```text
~/.local/share/victory/captures/<run-name>/
```

To disable the regular world captures:

```bash
VICTORY_CAPTURE_WORLD=0 scripts/run-headless-perf.sh my-run
```

To capture specific frames:

```bash
VICTORY_CAPTURE_WORLD=0 VICTORY_CAPTURE_FRAMES=1700,1800 scripts/run-headless-perf.sh my-run
```

The Windows runtime logs are in:

```text
~/.local/share/victory/proton/pfx/drive_c/v-run.log
```

### Keyboard

Keys are read from `~/.local/share/victory/keys.txt`, one per line, for example:

```text
Enter
Down
Enter
Y
Enter
```

The script empties that file at start; lines can be appended during a run.

### VRAM guard

The default threshold is **9,500 MB**, polled every 0.5 s. It can be changed:

```bash
VICTORY_VRAM_KILL_MB=8500 scripts/run-headless-perf.sh my-run
```

The test machine has already wedged the system once around 11.1 GB of VRAM. The 9 GB threshold
leaves margin, but it is riskier than the old 8.5 GB one.

## Fast development loop

Three tools so a trial no longer waits for the VRAM guard:

- **Stop after the first world frame.** `VICTORY_EXIT_AFTER_WORLD_FRAMES=N` (or
  `VICTORY_EXIT_AFTER_FRAMES`) ends the run after N frames of 1,000 draws or more, under 800 ms and
  not black. The hook writes `fps`, `ms` and the frame count into `VICTORY_WORLD_REPORT` and exits
  with 0. Without it, a trial only ever ended on the guard.
- **Automatic measurement.** `scripts/measure.sh <label> [KEY=VALUE ...]` starts the run without
  captures, waits for the stop, extracts fps/GPU/copies/readback/VRAM and appends a row to
  `~/.local/share/victory/metrics.tsv`. The launcher log (and the guard, if it cut the run) is in
  `~/.local/share/victory/measure-launch.log`.
- **Prewarmed pipelines.** `scripts/measure.sh --warm baseline` does a recording run
  (`VICTORY_PIPELINE_BOOK=1`), then `VICTORY_MODE=warm scripts/run-headless-perf.sh warm`, which runs
  `victory.exe warm --used --jobs 8` in the same prefix. The cache lives in
  `~/.cache/victory/cache/pipelines` (`warm-done.txt`, `warm-bad.txt`: the seven overflowing shaders
  are recorded there as "hung"). Measured load went from ~198 s cold to ~163 s with this cache.

The guard stays at 10.4 GB for these runs: nvidia-smi also counts shared memory (the title's window
copies, ~4 GB) and the first load peaks at 10.4-10.8 GB while the process itself only holds
6-6.5 GB. With 768 MB of windows and 256 MB of buffers on the card, the first measured run went
through: **3 world frames at 2.82 fps (355 ms/frame) in 171 s**, instead of 6-8 min. If the peak goes
back above the guard before the world frame, lower `VICTORY_CARD_WINDOWS_MB` or
`VICTORY_CARD_BUFFERS_MB` again from one run to the next, one variable at a time. `victory replay`
remains the few-second path for GPU-layer changes (descriptors, textures, tone map), with no boot and
no streaming.

## Preloading pipelines

After a run that recorded the pipelines with `VICTORY_PIPELINE_BOOK=1`, in the same Proton
environment:

```text
victory.exe warm --used --jobs 8
```

This can take several minutes after a change to the translator or the graphics driver. Files are kept
in `~/.cache/victory/cache/pipelines`.

## Latest measurements

### Frame breakdown (01/12/2026, 4,292 draws, 929.4 ms)

| Post | ms | share | What it is |
|---|---:|---:|---|
| GPU | 387.0 | 41.6 % | card work, detailed below |
| copy-back | 208.8 | 22.5 % | copy back to the host of what shaders write (37.7 MB/frame) |
| refresh | 184.7 | 19.9 % | refresh of the host copies of title memory before submission |
| other | 97.5 | 10.5 % | submission-thread work outside the counters |
| asset / streaming | 32.4 | 3.5 % | waiting for residency |
| list | 15.9 | 1.7 % | translating the title's command lists |

GPU time does not depend on the draw count: 353 ms at 1,331 draws, 365 at 3,669, 358 at 6,891. That
is a fixed cost of dispatch and emulation, not raster. The heaviest posts on the card:

| Program | ms | commands | Role |
|---|---:|---:|---|
| mesh `f0c7` + pixel `7d85` | 41.80 | 490 | depth prepass only (D16), 85.3 us/draw |
| anonymous compute `90a0692a` | 19.03 | 3 | unidentified |
| anonymous compute `72f552f4` | 13.83 | 1 | unidentified |
| `CS_PedStandardSkinning_5` | 12.52 | 18 | pedestrian skinning, 64-lane form |
| `CS_DepthCopy` | 12.51 | 3 | depth copy |

### The 29/11 series

GTX 1080 Ti, Series S profile, 1280x720 output, 853x480 render, FidelityFX fallback:

| Scene | Result |
|---|---|
| Menus | 30 fps, 10 draws, 0.7-0.9 ms GPU, 1.6-2.1 GB on the card |
| World, steady frame (own21) | 2.0 fps, 4,533 draws, GPU 258 ms, preparation 106 ms |
| World, 2 GB of windows on the card (own22) | **3.0 fps**, 4,581 draws, GPU 105 ms, preparation 112 ms |
| World, + 324 MB in place (own23) | 2.5 fps, 4,578 draws, GPU 128 ms, preparation 152 ms |
| Fast loop (3 frames, warm cache, 768 MB of windows) | **2.82 fps, 355 ms/frame, 171 s per trial** |
| own22 detail | copies 66 ms (113 MB), textures 8 ms, readback 49 ms (43 MB) |
| own22 VRAM | 8.35 GB inside the process, 9.63 GB total, guard stop |
| World loading | peaks at 6,000-7,500 draws and 3-6 s/frame |

The GPU gain from 258 to 105 ms comes from `VICTORY_CARD_WINDOWS_MB=2048`: without it the shaders read
several GB of title memory over PCIe. The CPU stays dominated by the mirror (copies and readbacks),
and the VRAM guard still stops runs after a few steady frames.

## Known limits

- **Performance is not there** : 1.6 fps at best in the world; the frame is the sum of the CPU and the
  GPU (929 ms = 387 + 539) because the host waits for the fence after every submission. 393 ms of
  memory bookkeeping (copy-back + refresh) does not depend on the card.
- **Seven compute shaders do not compile**: the vkd3d-proton stack overflows even at 1 GiB. They stay
  out of the run; one of them is the title's own upscaler, hence the FidelityFX fallback.
- **No validated long session**: the VRAM guard stops runs around 9.6-10 GB; stability, controls and a
  full playthrough remain to be proven.
- **Degraded visual quality**: the image is very bright (the sunset sky saturates), the bilinear
  upscale leaves grain, a white artefact rectangle sits near the character, and the compute effects
  are missing.
- **Simplified FSR4**: no temporal history, no detail reconstruction, no full motion-vector handling.
- **No DLSS/Frame Generation on Pascal** in this port.
- **Ray tracing stays off**.
- **Machine-specific headless paths**: the script is not portable as it stands.

## Priorities

The order comes from a ten-expert review (low-level GPU, console porting, reverse engineering, Rust,
shader compiler, virtual memory, profiling, recompilation, assets, sceptic). The detail and the
decision gates are in [`PLAN.md`](PLAN.md).

1. **Measure properly before spending months.** The 387 ms of GPU comes from a mode that submits each
   list separately, waits for the fence and writes 4,292 timestamps per frame: the probe creates the
   absence of overlap it claims to measure, and the named posts sum to 498 ms for a 387 ms GPU. Four
   replays (`--pace 0/30/60/120/300`, `--skip-shader`) settle it in an afternoon.
2. **Give the title its memory budget back.** `XMemGetWorkingSetStatistics` reports the right ceiling
   (13.5 GB) but returns the process `PagefileUsage` (27 GB) and never refuses an allocation: the
   title believes it is twice over its own budget and never self-evicts. That is the likely origin of
   the 21 GB of shared memory and of the runs dying at 175 s.
3. **Settle at 64 KiB pieces** instead of the copy span: `stale_under_flights` merges every range of a
   copy into one (min,max), so a byte at each end of a multi-MB buffer settles the whole copy and the
   flight pipeline degenerates into serial work. Expected: 929 -> 430-550 ms.
4. **Title memory in place** (in reserve): 1,084 windows refuse in-place, 369 of them in scattered
   pages; `OpenExistingHeapFromFileMapping` refuses our pool in `SEC_RESERVE`. This is the route that
   removes the 393 ms at the root, provided an architecture with no copy at all does not make it moot
   — see [lowtide-vi](https://github.com/tsssgoofy/lowtide-vi).

## Documentation

- [`PASCAL-AB.md`](PASCAL-AB.md) — measurement log: every task, its number, its verdict
  (keep / revert), including the dead ends already proven.
- [`PLAN.md`](PLAN.md) — the phased plan, with decision gates and expected numbers.

## Credits and licence

- [FoxHound](https://github.com/readmet3xt-lab/foxhound)
- [VIctory](https://github.com/Marvisak/VIctory)
- [VIctory PR #961](https://github.com/Marvisak/VIctory/pull/961)
- [FF7 Rebirth Mesh-Shaderless patch](https://github.com/JimmyMcThiccus/FF7-Rebirth-Mesh-Shaderless-patch),
  used as the reference for the meshless scheme.

Licence: `GPL-3.0-or-later`, as the upstream projects.
