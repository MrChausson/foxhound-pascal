# Upstream scan — 1080 Ti / Pascal path

2026-11-30. Fetch-only (`git fetch --no-tags`), no game run, no game files
downloaded. Filtered to what can move the visible/Pascal path: wave64
lowering, wave pin and `opt.rs`, mesh fallback, low-RAM/streaming, and GPU
cost without RT hardware.

Baseline we measure against: **1.34 fps / 748 ms**, 6,605 draws, GPU 424.7 ms
(visible `descriptor-notify`); RHI **1.0 fps / 1,014 ms**, 6,655 draws. Pascal
is 32-lane waves with no mesh-shader stage and no RT cores; everything below
is judged against that, not against the RTX cards the upstream authors used.

Legend for “Touches”:

- **L** = `crates/victory-shader/src/emit/lower.rs`
- **O** = `crates/victory-shader/src/emit/bitcode/opt.rs`
- **M** = mesh path (`mesh_rest.rs`, mesh pipeline/link, `native.rs`,
  `mesh_indirect.rs`, or mesh groups in `lower.rs`)
- **—** = none of L/O/M

## Ranges scanned

| Repo | Ref | Last sync -> now | New commits |
|---|---|---|---:|
| `readmet3xt-lab/foxhound` | `origin/main` | `6c67166` -> `6c427ed` | 30 |
| `fxceless/victory-fork` | `origin/main` | `e4245f3` -> `368967f` | 59 |
| `trustno1-coder/VIctory-NVIDIA` | `main` | local bundle `02a47cd` -> `41adb551` | 2,563 (1,631 non-merge) |

`trustno1` is mostly a large PR-wave merge; the rows below are the pieces that
matter here, not the merge count. No upstream commit supersedes our own
`d050c3b` pin or `02bc893` double-buffer exchange; the new wave work is the
fold backend and `opt.rs`.

## 1. Wave64 lowering, pinning and `opt.rs`

| Repo | Commit | One line | Touches |
|---|---|---|---|
| trustno1 | `8f0a0c24` | Exact 64-lane-to-32-lane fold (two console lanes per host lane); 22 -> 1 refusals, fixed dotted character trails and staircase shadows on RTX 5070 Ti, at ~2x ALU/register cost. | fold.rs / emit/mod.rs (not L/O/M) |
| trustno1 | `5c262d7b` | Turns fold-first off unless `VICTORY_WAVE_FOLDED=1`: folded programs cost 15-20 -> <=3 fps for players; 25.3 vs 21.5 fps on the author's run. | fold.rs / emit/mod.rs |
| trustno1 | `05d1c564` | With folding off, folds only stuck programs before wave-wide/approximate forms and once as last resort; fixes foliage flicker from an empty shader cache. | fold.rs / emit/mod.rs |
| trustno1 | `9bba2a20` | Automatic wave-wide fallback for otherwise refused wave64 programs (77 of 79); lighting and shadows return, at 23 fps where the same walk was 29 on RTX 5070. | L |
| trustno1 | `33027354` | A wave64 program the LDS analysis refuses falls back to the write-only shortcut instead of being dropped. | lds.rs / emit/mod.rs (not L/O) |
| trustno1 | `6bbb6bca` | Mesh groups rounded up to whole console waves (`threads.next_multiple_of(64)`), mesh loop limits moved to the loop exit, missing 16-bit halves zeroed; directly the group-64 ped/strand wrapper. | L + M |
| trustno1 | `94ed6d21` | `VICTORY_LDS_MESH_FREE=1` treats all LDS in mesh programs as in bounds, so outputs passed through the rings read back and peds animate. | L + M |
| trustno1 | `c27a20ab` | `VICTORY_UNIFORM_LOADS=1` skips the two-wave LDS exchange for a first-lane read of a uniform buffer load; opt-in, unproven. | L |
| trustno1 | `00d5623c` | 4,752-line `opt.rs`: DXIL folds, pure LICM, load/store reuse, redundant-barrier elimination; default becomes 447. | O |
| trustno1 | `1f6fa783` | A volatile load is never hoisted out of a loop. | O |
| fox | `03ab739` | NVIDIA exact host forms for `v_max/v_min/v_med3/v_mul_legacy` (`VICTORY_HOST_FLOAT`, on); two of four replays 50.7 -> 40.3 and 44.4 -> 36.5 ms, lighting pipeline 4.1 -> 0.2 ms. | L |
| fxceless | `8a32d0b` | Ordered paired FP32 reductions for wave64 water programs on 32-lane hosts (the two refusals); moves lower.rs packing helpers to `signature_packing.rs`. | L + wave64_after_loop |
| fxceless | `a918163` | LDS slots that every write sets to one constant/identity are initialised by every thread behind a group barrier; fixes water tiles whose corner thread skipped the min/max init. | L |
| fxceless | `17533c5` | `VICTORY_WAVE_PAIRS_SPILLED=1` tries the paired form on spilled DispatchX wave64 programs (off; the structure builder's three). | emit/mod.rs (not L/O) |
| fxceless | `62a8d51` | Opt/default tuning: fast-math flag with NaN/infinity tests kept, merge runs 4096, join copies/fills, texture refresh 8 ahead, 128 MiB heap lists. | O |
| fxceless | `0a40a00` | Raw loads ask only for the dwords actually read; `VICTORY_SHADER_OPT` bit 128 writes float ops with fast-math (off). | O |

## 2. Mesh fallback and skinned draws

| Repo | Commit | One line | Touches |
|---|---|---|---|
| trustno1 | `8622dc37` | `VICTORY_CHARACTER_WAIT=1` makes skinned skin/hair/body draws wait as screen passes instead of being dropped while their pipeline is cold (off by default). | — (skinned graphics pipeline; not L/O/M) |
| trustno1 | `64c07418` | Preserve pixel-mask metadata when an oversized mesh shader is linked to its pixel consumer. | M |
| trustno1 | `216bca96` | Indirect mesh dispatches no longer lose Y/Z when the console supplies only X. | M |
| trustno1 | `d84252e1` | Direct mesh dispatches forward all dimensions instead of only X. | M |
| trustno1 | `63d8873c` | Rest pipeline replaces a bound mesh pipeline before other recording work; Intel device-hang workaround, default off on NVIDIA. | M (not for Pascal) |

## 3. Low-RAM and streaming load behaviour

| Repo | Commit | One line | Touches |
|---|---|---|---|
| fxceless | `2eade68` | Hard gate: no new texture block past the texture line; prevents the card sitting 0.8-1.0 GB over budget, where frames went 90 -> 160 ms with >1 s submitting-thread stalls. | — |
| fox | `b90bb90` | Texture pool takes the tightest hole first, does not count resting pieces as room, and puts PC textures back at the room line; less fragmentation on a full card. | — |
| fox | `97f379e` | Textures with no room go into free space of existing card blocks before host memory; avoids 407,000 textures / 43 GB in the PC's memory, 50-75 ms bus reads and 27 -> 10 fps. | — |
| fox | `39e33eb` | Small unordered-access textures get host copies with their views; fixes the terrain page table reading page 0 and black ground beside water (`VICTORY_UNORDERED_NOW_KB`, 1024 default). | — |
| fox | `cdacce2` | Aliasing barrier only for textures cut from a block, not their own allocations; fixes the `E_INVALIDARG` state prelude with small texture blocks. | — |
| fox | `d871a99` | Tunables for the 11 GB card: 8-256 MB texture blocks (default 64), fullest-block packing, WC_BAR minimum, upload-heap probe. | — |
| trustno1 | `1b4b6cd4` | Restores idle host-list trimming, scratch release at landing and fetch-buffer shrinking; stops trees flashing in daylight. | — |
| trustno1 | `789d1ed0` | Replaces the QPC spin loop in the opening fault wait with a bounded fast spin and yield; load-time host stall. | — |

Already in our tree, do not re-port: `99b28552` (`VICTORY_PLANE_SAME`/
`PLANE_PIN`) and `de2d4ba1` (`VICTORY_ROOM_REAL`) are present, and
`30c1466`'s 128 MiB scratch cap is already our `SPARE_MOST`.

## 4. GPU cost cuts without RT

| Repo | Commit | One line | Touches |
|---|---|---|---|
| fox | `85b56b9` | Water tiled-light fix on 32-lane hosts: `_Tiled_LocalLights` no longer runs away (8.5 ms dispatch, 35/49 tiles dark); replayed frame 55.6 -> 45.9 ms, dark block gone. | — (water emit) |
| fox | `03cd747` | Card compare/rehash ranges batched into one dispatch (`VICTORY_CARD_BATCH`, on); compare passes were 5.3 ms/frame before, gain to be measured. | — |
| fox | `4ec928a` | Four GPU particle-emitter wave64 programs from models now translate (widened) instead of having their dispatches dropped every frame. | — |
| fxceless | `f299fba` | Water light on 32-lane cards, cheaper ray walkers, no dropped draws (ray-walker part is not for Pascal). | L |
| trustno1 | `d1486134` | SSR/reflection programs are left out of the wave-wide fallback by default (they wrote green garbage into glossy surfaces); needed if `9bba2a20` is enabled. | L |

## 5. What is not relevant here

- `soldsawn/victory-nvidia-8gb`: `origin/main` unchanged at `c09a44e`; no new
  commits since the last local sync.
- `cyberclanker/victory-rhi`: no `upstream/main` ref and no new commit to
  fetch; the Pascal RHI branch is unchanged.
- ScarlettPort and klbf-lab: no local clone and no matching remote in
  `/home/faster`; nothing to scan.
- Most of the other new `foxhound` commits are launcher, DLSS/FSR, input,
  Windows runtime or CI; most of the other `fxceless` work is ray tracing.
  The `fxceless` tip `368967f` is an **RT-on-by-default** build: do not merge
  the branch wholesale for Pascal.

## Suggested order for our path

1. **`03ab739` + `00d5623c` + `1f6fa783`** — pure translation/GPU-cost work,
   no visual policy change; A/B against 424.7 ms. `03ab739` already measured
   ~20% on the lighting pipeline on an NVIDIA card.
2. **`6bbb6bca` + `8622dc37` + `94ed6d21`** — exactly the group-64 wrapper and
   dropped-skinned-draw gaps; `6bbb6bca` is the one-console-wave form the ped
   and strand wrappers need.
3. **`9bba2a20` + `d1486134`** — recover the seven left-out world shaders with
   the wave-wide fallback, but expect the upstream ~20% card cost and keep the
   reflection skip list.
4. **`2eade68` + `97f379e` + `b90bb90` + `1b4b6cd4`** — target the 14,917
   waiting textures and the 10.8 GB card directly before another long run.
5. **`8f0a0c24`/`5c262d7b`/`05d1c564`** — keep the exact fold as a
   correctness reference; do not enable fold-first globally on Pascal (2x
   ALU/register and the upstream 3 fps regression). It fixed dotted character
   trails, not the texture placeholder we see.

## Commands used

```sh
git -C /home/faster/gta6-fox fetch --no-tags origin
git -C /home/faster/gta6/research/victory-fork fetch --no-tags origin
git -C /tmp/opencode/scan-trustno1 fetch --no-tags \
  https://github.com/trustno1-coder/VIctory-NVIDIA.git '+refs/heads/*:refs/remotes/scan/*'
git -C /home/faster/gta6-fox log --oneline 6c67166..origin/main
git -C /home/faster/gta6/research/victory-fork log --oneline e4245f3..origin/main
git -C /tmp/opencode/scan-trustno1 log --oneline bundle-main..refs/remotes/scan/main
```
