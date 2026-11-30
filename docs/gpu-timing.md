# Where the frame's GPU time goes (GTX 1080 Ti, stable profile)

> **Baseline retired (2026-11-30):** the old `1.59 fps / 629.8 ms / 3,163
> draws` sample is not a comparison point any more. It predates the current
> block gate and memory state and cannot be reproduced; the same
> neighbourhood now measures **929.4 ms at 4,292 draws** (`VICTORY_ATTRIB`,
> gate off) or 3,619.9 ms at 3,669 with the gate on. Use the 4,292-draw
> frame; the 629.8 ms figure is historical only. See `PASCAL-AB.md`
> Phase 0b/0c.

The stable frame is 1.5-1.7 fps (600-660 ms). The CPU side has been the
subject of the ring/port/guard work; this is the card's side. Run with:

```sh
VICTORY_EXIT_AFTER_WORLD_FRAMES=2 \
VICTORY_GPU_TIMING=1 VICTORY_D3D12_DRED=1 VICTORY_WORLD_MAX_MS=30000 \
scripts/measure.sh gpu-timing VICTORY_WORLD_MIN_DRAWS=4000
```

`VICTORY_GPU_TIMING` sends each list on its own and timestamps every noted
command (`VICTORY_D3D12_DRED` supplies the notes). It is slower than a normal
run, but the ranking is the card's own. `VICTORY_WORLD_MAX_MS` raises the
800 ms world gate so those slower frames can be accepted; the report then
still times only accepted frames.

## The ranking (346.8 ms/frame on the card)

| Kind | ms/frame | commands/frame |
|---|---:|---:|
| dispatch | **237.5** | 2,147 |
| indirect | 53.9 | 6,260 |
| mesh | 48.5 | 509 |
| alias copy | 4.0 | 83 |
| the rest | ~3 | — |

The raster/mesh path is not the limit. The compute dispatches are, and they
are character work. The heaviest compute programs, named from the shader
containers (`VICTORY_SHADER_NAMES=1`; the `.cdxil` files carry the same
names):

| Shader | ms/frame | commands |
|---|---:|---:|
| CS_PedStandardSkinning_5 | 27.4 | 49 |
| CS_InverseFFT_Y (water) | 18.1 | 4 |
| CS_PedStandardSkinning_0 | 17.25 | 94 |
| (unnamed, 25 KB) `82a2ad6d07417d36` | 17.0 | 4 |
| CS_PedStandardSkinning_8 | 15.3 | 191 |
| CS_InterpolateStrandStyle (hair) | 14.0 | 89 |
| CS_PreSkinSimNodes | 10.3 | 42 |
| CS_PedStandardSkinning_11 | 10.2 | 28 |
| CS_Primary_GatherCopy | 9.5 | 1 |
| CS_ClearTileSingleRender | 8.4 | 1 |
| CS_UpdatePosePosition | 7.2 + 6.1 | 12.7 + 6 |
| CS_PedStandardSkinning_1 | 5.7 | 12.7 |
| CS_InterpolateStrands (hair) | 5.3 | 1 |
| CS_ComputeMinMax | 5.3 | 1 |

Ped skinning alone is ~76 ms, hair/strands ~33 ms, pose updates ~13 ms and
the water FFT 18 ms. The rest of the dispatches are smaller.

## What was tried and what it did

- **Leave out `24f989b98dcb03f0` (PedStandardSkinning_5)**: stable 2.06 fps /
  486 ms (against 1.57 / 639), but pedestrian characters lose their skinning.
  Not acceptable for a functional game.
- **Leave out hair/strand + the unnamed 17 ms compute**: 1.59 fps / 627 ms,
  last frame 1.7 / 591, GPU 276 ms. Within noise: cosmetic, no real gain.
- **Small-object cull 4.0**: 1.57 fps / 635 ms, more draws, no gain.
- **`VICTORY_BARRIER_TEST=both`**: 1.66 fps / 602 ms; 714 barrier-group waits
  removed but the GPU time did not fall, and it is unsafe. The waits are not
  the limit.
- **Render scale 0.5** (853x480 -> 1280x720): GPU did not fall (145 ms against
  127 ms in that sample). The work is not pixel-bound.

## Why the skinning is slow

The console skinning programs use wave64. On the 32-lane GTX 1080 Ti the
translator keeps 64-lane waves for them: with `VICTORY_WAVE_WHY=1` the
retries report:

```
WAVE64-SHADER digest=[c4, 0b, d9, 53, ...]
WAVE64-RETRY without early-outs: wave Some(64)
WAVE64-RETRY without skips: a wave reduction where not every lane runs is not supported
WAVE64-RETRY local waves: not the allocation idiom at 0x75c: a value that depends on the wave on some paths only
WAVE64-RETRY local waves (APPROXIMATE, any mask): wave Some(64)
```

So the hottest shader runs the slow 64-lane emulation, not two 32-lane host
waves. The RHI fork's translator has the same `wave_local` at the same place;
it is not a newer fix.

## The exact wave-wide fallback (`VICTORY_WAVE_WIDE=1`)

The translator's last exact form for a stuck wave64 compute program is
`widen`: the per-lane branches around the wave operations are taken by the
whole wave, at group barriers. Forced on for every program, the same stable
profile gave **1.64 fps / 611 ms**, last frame 1.5 / 675, and **433 ms on the
GPU** (against 305 ms with the default 64-lane form): the barriers cost more
than the emulation they replace. No crash, but not the answer.

The program's console group is **32 threads**, and the compute I/O says
`threads: [32, 1, 1]`. A console wave64 therefore spans two console groups;
a host wave32 cannot be one console wave without changing the cross-group
values. The translator's dataflow check refuses exactly that (`a value that
depends on the wave on some paths only`), and the local-wave forms still end
at `wave 64`. This is not a missing flag: a 32-lane lowering here changes
what the shader computes.

## Outside this tree

The public PC-port hub's C-6 workstream calls this **wave64-on-wave32** and
lists it as a shared, measured risk (30+ GPU matrix in one project, 749
programs at risk in another). The Five Star Recomp project translates every
shader and still reports frames at "several a second"; the independent
projects that boot this title are not at 30 fps either. The 1080 Ti's 32-lane
subgroups are the common denominator, not a configuration mistake.

## What this means

The card needs 305-347 ms of work a frame; 30 fps allows 33 ms. The CPU
copies/ring/port/guards cannot close a 10x GPU gap. The next project is
either:

1. a correct/fast 32-lane lowering for the wave64 cross-lane operations in
   the skinning/hair compute (the biggest single lever, ~76-130 ms), or
2. a native PC renderer that does not emulate console wave64/mesh/XG
   features (the RHI branch), or
3. a much lower-fidelity mode that removes the character/hair simulation,
   which is no longer "95% correct".

The title's settings object also differs between Series S and Series X in 41
u32 fields (Series X uses 1/2/3 where S uses 0/1); `VICTORY_CONSOLE_PROFILE`
selects the profile and `VICTORY_SETTINGS_DUMP` writes the object. The fields
are unlabelled, so this is for a later mapping.

## The group-size pin and the form the wrapper needs

Five Star Recomp's public `docs/shader-waves.md` states the rule this port
was missing: *a wave64 compute program whose group has at most 32 threads is
pinned to 32 lanes, since lanes 32..63 never exist*. `VICTORY_WAVE_PIN32=1`
implements that pin in `lower.rs` (opt-in; the stable profile keeps the old
form). A boot with it logs **53 pinned programs** (groups 1, 25 and 32) and
no crash; the stable sample is 1.53 fps / 655 ms against 1.57 / 639, within
noise. It does **not** touch the pedestrian skinning: that program's wrapper
is `group=64` (`WAVE64-WHY group=64 lds=true [LDS in a group over 32, ...]`),
one console wave made of two 32-thread halves, so the pin's `group <= 32`
condition is false.

The form that program needs is the **one-console-wave group-wave variant**,
which Five Star implements as `HlslTranslator.GroupWaveVariant` with
`VW_GROUP_WAVE` (GPL-3.0, `src/FiveStar.Shaders/Translation/` and
`docs/shader-waves.md`): the group runs as the wave, every wave operation
stores to groupshared memory, passes one barrier and reads back (lane masks
with `InterlockedOr`). It is right on any hardware wave size because the
group is one console wave. The same document warns that some one-wave
group-wave forms broke the strand hair and the figure in the prologue on an
RTX 4090, so the ped/hair programs must be validated one by one.

That port is the next concrete translator project: implement the group-wave
form in our emitter (or adapt Five Star's HLSL form with its notices), enable
it for `CS_PedStandardSkinning*` and the strand programs, compare a capture
and the stable frame. The `0x75c` "value that depends on the wave on some
paths only" and the `0x7e0`/`0x2010` refusals are the operations that form
has to carry.

## The one-barrier exchange (VW_GROUP_WAVE's double buffer), measured

Our group-64 exchange (`Lower::exchange_halves`) wrote one LDS pair, passed a
barrier, read it, and passed a second barrier before the next exchange could
reuse it. Five Star's group-wave form double-buffers the groupshared slots so
one barrier serves each operation. `VICTORY_EXCHANGE_TWO_BUFFERS=1` is that
form (four dwords per console wave, alternating pairs, one barrier); it is
off by default, so the stable path is unchanged.

GPU timing, same profile, two accepted frames each:

| Exchange | `CS_PedStandardSkinning_5` | commands | per command | total card |
|---|---:|---:|---:|---:|
| one pair, two barriers (default) | 29.03 / 28.52 ms | 52 | 0.55 ms | 295.5 ms |
| two pairs, one barrier (`=1`) | 21.05 / 22.49 ms | 37–41 | 0.52–0.60 ms | 315.4 ms |

The lower total follows the lower command count (the scene submitted fewer
ped-skinning dispatches), not a faster dispatch: per command the two forms
are within noise. Stable frames were 1.57–1.72 fps off and 1.56–1.68 fps on.
The double buffer is therefore an experiment, not a default.

The per-dispatch cost (~0.55 ms, 52 dispatches = ~28.5 ms) is the actual work
of the 64-lane form; removing a barrier does not change it. A full group-wave
port may improve correctness on the ped/hair programs, but the measurements
give no reason to expect it to close the ~10x GPU gap.

## The indirect clamp and the missing mesh records (2026-11-30)

The title's indirect and emulated-mesh draws need the argument clamp. Its HLSL
uses `RWByteAddressBuffer` methods (`InterlockedOr`, `Load`, `InterlockedAdd`);
the system compiler under Wine (vkd3d-shader) supports none of them, and the
COM `IDxcCompiler3::Compile` in `dxc.rs` returns `0x80004005` for every shader
in this prefix. The clamp was therefore `None`, and every indirect record was
dropped: `3,419` kind-10 mesh records a frame in the RHI, and the visible base
stopped at ~4,000 draws.

`dxc::compile` now tries the official **`dxc.exe`** from
`VICTORY_DXC` first (DirectXShaderCompiler v1.9.2609, `dxc_2026_09_29.zip`,
`bin/x64/dxc.exe` + `dxcompiler.dll` + `dxil.dll`, installed beside the game
binary with the console DLLs backed up as `*.console-20261130`). The CLI
compiles the clamp; `make_from` in the RHI got the same fallback. The DXC COM
path remains as the second try.

Verified on the visible profile:

| | before | after |
|---|---:|---:|
| draws/frame | ~4,000 | **6,605** |
| indirect clamp | `None`, records dropped | compiled |
| world stable | 1.57 fps / 639 ms | 1.34 fps / 748 ms |
| capture | missing geometry | lamps, bench, trees, more of the scene |

The mesh records are the missing geometry, so the ~15% cost is the price of
the correct draw set. The character is still dotted: that is the wave64 ped
skinning and the shaders left out, not the clamp.

The RHI run with the same fix went from 787 black draws to **6,655 draws**
with a dark but visible 3D scene (tower, fence), 1.0 fps / 1,014 ms last
frame; the 3D-black stage is closed.

## Host memory: the desktop OOM (2026-11-30)

The desktop crash was not VRAM. The kernel log shows:

```
kswapd0 invoked oom-killer ...
Out of memory: Killed process 1795330 (main)
  total-vm:72655944kB, anon-rss:315596kB, file-rss:6439308kB
free:49664kB ... zspages:5460800kB ... Free swap = 17928060kB
```

The card guard was green; the host's 32 GiB ran out (49 MB free, 5.4 GB in
zswap). The RT-shadow/BVH experiment (0.2 fps, 4.6 s frames, 1.9 s preparing,
1.1 s copying back) was the run that exhausted it. The long 20-frame world
run was terminated during loading afterwards (158 draws, 5 GB card), before
it could settle.

Both headless runners now stop the game when `MemAvailable` falls below
`VICTORY_RAM_KILL_MB` (2 GiB by default), beside the VRAM guard. A run that
needs more host memory than the machine has is stopped instead of taking the
desktop with it.

## The stipple is texture streaming

The dotted character and trees remain with the ped-skinning program left out
(`leave-24f-cap`) and with the RT shadow/BVH path on (`rt-shadows`). The
visible log at the same time says:

```
textures picked by index: 29,116 uploaded so far (1,043 MB),
  14,917 waiting, 2,780 passed over unmapped
```

The dots are the waiting textures' placeholder, not the wave64 skinning and
not the RT shadow mask. At 1.3 fps the stream cannot catch up in the three
world frames the benchmark keeps; the card (10.8 GB of 11 GB) and the host
(32 GB, OOM under the RT load) are at their limits.

The RT-shadow/BVH path is not usable on this machine: 0.2 fps, 4.6 s frames,
and the host OOM. The stable profile stays at 1.34 fps / 748 ms, 6,605 draws;
the RHI at 1.0 fps / 1,014 ms, 6,655 draws.
