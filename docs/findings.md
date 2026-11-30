# What was learned on the RX 7900 XTX (2026-11-23 to 2026-11-25)

One PC: i9-12900K (8 fast cores, 8 slow ones, 24 threads), 64 GB, Radeon RX 7900 XTX
24 GB, Windows 11, 1440p, Series X profile. Figures are of diagnostics builds with a
screenshot a second. Scenes are not the same from run to run, so read differences
under about 5 % as nothing. What a switch does is in the comment where it is read.

## Where a frame goes

Median of whole runs, same part of the prologue: 280 ms, then 124, 103, 75, now 46-65.
On the water (first boat mission) 46-53 ms.

The title needs 33 ms. Of a 55 ms frame on the water:

- **The thread that prepares submissions: 48 ms.** It is the wall. Steps of the lists
  18 (refreshes of host copies 10), steps done on the card 7, waiting for descriptor
  records 6, asking the write watch 5, copies in the card's memory 4, the title's bytes
  under shader writes 4.
- **The card: about 41 ms busy**, the next wall.
- **List calls: 36,000 a frame, 230 ms of work** spread over eight threads. In a street
  chase 67,000 calls and 430 ms.
- Descriptor records copied as plain bytes: 400,000 slots looked at, 40,000 mirrored a
  frame, most of them empty.
- Landing what shaders wrote: 16 MB a frame put as dwords, on a thread of its own.

## The one idea behind most of it

On the console the CPU and the graphics processor share memory. Here they do not, so
everything one writes and the other reads must be noticed and moved. Every large cost
is one of four: **noticing** writes of the title (write watch, guards), **noticing**
writes of shaders (hashes on the card, compares on the CPU), **moving** them, and
**waiting** until an order is safe. Gains came from making each of them narrower
(dwords, not pages), wider (threads, AVX2) or later (on the card, behind the frame),
in that order of size:

| What | Frame before | after |
|---|---|---|
| Descriptor records of draws' tables left to the draws | 280 ms | about 124 |
| Our hash passes over card copies, 64 threads a piece | card 79 ms | 66 |
| Preparing on a thread of its own, refreshes and records spread | 103 | 75 |
| List calls written down and translated by eight threads (`VICTORY_THIN`) | 75 | 68 |
| Submissions joined, card steps, textures sent ahead | 68 | about 63 |
| Title bytes under shader writes compared with AVX2 on six threads | 14 ms of it | 4-7 |
| Stores into guarded memory looked at first, fewer guards reset | 69 ms of threads' time | about 6 |

(Each figure is from the run in which it was measured; they overlap and do not add up.)

## Faults found, and what they were

- **Boats sank, the sea plane went under.** The ocean's height and displacement maps are
  textures that compute passes write and the title's physics sample on the CPU. They were
  never brought back to title memory. Fixed by Geckomacabre's read-back as merged in
  fxceless/victory-fork f5c03f3b; on by default here (`VICTORY_TEXTURE_BACK=0`: off).
  With it the boat stays up through a whole run; without it sank in every one.
- **A device loss about every 16 minutes**: a page fault inside a texture made in the same
  tenth of a second. A slot showed it before its upload had run.
  `VICTORY_SHOW_AFTER=1`; none in the sessions since (likely fixed, not proven).
- **A rare lost write** (6 of 200 runs of a stress test): a view was mapped between our
  look at its guards and our lock, and views were opened one after another. None in 603
  runs after.
- **Blocky patches**: indirect dispatches cut at 65,535 groups.
- **Square holes and dashed edges in shadows**: pixel shaders that read their quad's
  neighbours with wave reads; on AMD helper lanes take no part in them.
- **Cube reflections too blurred, wrong materials**: DXIL's `Log` is base 2, and
  normalized buffer codes were one step off.
- **Every ray missed**: the dispatch flag that says counts are threads, not groups.

## Measured and not worth it

- Unordered early pipelines for everything (AMD's compiler crashed).
- Series S profile, smaller textures, a second drawing queue, `ASYNC_SUBMIT` off.
- Mapping pages on sixteen threads: no more pages mapped, frames longer.
- Scalar buffer loads four dwords a call (`VICTORY_SHADER_OPT=127`): no gain on this card.
- Wave sizes, fused multiply-adds, fast reciprocals, raw picked buffers, leaving out
  barriers: nothing to 0.1 ms each. Exact RDNA float rules (`VICTORY_RDNA_FLOAT`): 0.8 ms.
- Running the console's shader code natively on the card: the Windows driver takes no raw
  code, the two generations differ, and a Vulkan host layer ends at the same compiler. What
  is left to gain from shader code was guessed at under 1 ms.
- An on-screen panel of numbers (`VICTORY_PANEL`): it helps finding where a frame goes but
  costs some, so it is off and F3 shows it.

## What is next

1. The preparing thread: split what one submission does over two threads in a row; ask
   for the next submission while this one is sent; view the card's own buffers where fills
   copy them now.
2. The card: small buffers' copies in its own memory (`VICTORY_CARD_BUFFERS_MIN_KB=64`,
   after fxceless c36971b2; not measured here yet), and the passes that run for nothing
   without rays.
3. Stalls: 270-660 s of a session were full of frames over 200 ms, almost all while new
   pipelines were made. `victory warm`, and a quarter of the workers for the slow ones.
4. Outdoor flicker: suspected to be one bad indirect record that uses up its list's
   budget, so that every later draw of it is empty. The log's frame line counts them;
   `VICTORY_INDIRECT_REST=0` is the experiment.
5. Memory, 40-46 GB private: lists' allocators 9 GB, windows 7, uploads 4
   (`VICTORY_MEMORY_MAP=1` lists it).

## The other repositories, compared

Read up to 2026-11-25: Marvisak/VIctory, fxceless/victory-fork, DexNom/VIctory,
Belobug/VIctory-Belobug-AMD, FQY55kai/ZJOU-VICTORY. What was taken is in the history,
each commit naming its source. In short:

- Marvisak's commits hardly apply any more; nearly all of what they fix is here, often
  another way. Taken: nearest normalized codes, d16 views, shader model flags.
- fxceless: the base. Newest taken: texture read-back, small buffers on the card, hashes
  over a buffer's own bytes.
- DexNom: thread counts of ray dispatches, cube gradients, joined sparse ranges.
- Belobug: pipeline workers for screen passes, the ambient stand-in's idea, pipeline and
  constant buffer bookkeeping (romainhedouin).
- ZJOU: render targets not set again; some shader corrections are being looked at.

# What was learned on the RTX 4070 SUPER (2026-11-28)

One PC: Ryzen 7 7800X3D, 32 GB, RTX 4070 SUPER 12 GB, Series X profile, 1440p, DLSS Quality. Short launches
from one save (80 s, measured in the opening's cutscenes), timelines of 60 frames 55 s and 70 s after the start,
a stack profile of 12 s in a heavy cutscene, and one played session of 20 minutes.

## Where a frame goes now

Gameplay standing still holds the title's 33.3 ms. What is over it:

- **A scene's first seconds**: frames of 40 to 100 ms. In their chains: the title's own threads, streaming
  requests (16 workers unpack what the console's hardware unpacks; below normal priority already), the title's
  page mapping calls, threads woken with no processor free, texture refreshes.
- **Heavy scenes** (6,000 to 10,000 draws): the submitting thread needs 32 to 37 ms a frame, 18 to 25 fps. Its
  profile has no single place left: the refreshes spread over helpers and the wait for them about 30 %, the
  guards' lock about 10 %, the write watch 8 %, the driver and the runtime about 25 %.
- **Long play**: the card stands at its budget (11.3 GB in use of 11.0), 1.1 to 1.9 GB of that free inside
  texture blocks, and textures go to the PC's memory (24,000 of them, 2.4 GB, in 20 minutes).

## Found and fixed

| What | Before | After |
|---|---|---|
| Retired objects released by the thread that tells the title the card is done | that stage 533 ms in 60 frames, 12 stalls of 10-27 ms | about 100 ms, none or one |
| Single-channel one-level textures uploaded by every list every frame | 21 % of the submitting thread, frames 48-69 ms | 2 %, 33-43 ms |
| Stores into guarded memory (`VICTORY_STORE_BESIDE`, `VICTORY_GUARD_HOT`) | guards waited for 8.7 ms a frame, protections 14.3 ms | 2.5 ms, 8.7 ms |

What the thread that releases retired objects does, counted: 1.0 to 1.5 million slot references a second at about
40 ns each, and at a scene's start some 4,700 objects whose last reference it is, 0.1 to several ms each (2.2 s
of 5 s). The count is cheap; the end of host objects is what costs.

## Measured and not worth it

- `VICTORY_PORT_CONSTANTS=1`: constant fills 4,693 to 68 a frame and the submitting thread 31.5 to 27.5 ms, but
  the frame 34.3 to 37.2 ms and the card 98 % busy (it reads the title's memory over the bus). **On the Pascal
  GTX 1080 Ti the 174 MB buffer at the ring base is placed in place** (365 MB of compares and 8.6 GB of write-watch
  a frame disappear), but the card reads and writes it over PCIe. Noisy samples suggested 2.1 fps / 484 ms against
  1.2 fps / 858 ms; the **stable A/B** (the hook now times only accepted frames) is 1.51 fps / 660 ms without it
  and 1.57 fps / 639 ms with it, within noise. Off by default; opt in where the CPU copies are the limit.
- `VICTORY_RING_UPLOAD=1` (the constant ring in upload memory, `docs/ring-upload.md`): the mirror's own copies
  are 0.1-14 MB / ~1 ms a frame, but the GPU reads every draw's constants over PCIe; port + ring was 1.8-1.9 fps
  against 2.1 fps for port alone. Off by default.
- `VICTORY_PORT_HIGH=1` (also port buffers above 4 GiB): many 16 KiB-25 MB buffers were placed in place, but the
  two largest remaining ranges cannot be: `0xd549f0000+0x3200000` is scattered over 800 pages (one page elsewhere
  breaks the run), `0x9a0890000+0x2d00000` is not a section at all. Opt-in; the frame sample was 1.6 fps / 610 ms.
- A stable benchmark is missing: the same port profile gave 1.5, 1.8, 1.9 and 2.1 fps last-frame samples, and the
  three world frames include 18-68 s streaming stalls. The write-watch guards alone varied 539-648 ms per ten
  frames. The next step is a fixed save and a warm, no-streaming run before judging further changes.
- `VICTORY_WC_BAR=1` (buffers in card memory the CPU maps): flicker, broken faces.
- `VICTORY_COPY_BESIDE=1`: textures waiting 3,800 to 13,000, slower frames.
- `VICTORY_GUARD_HOT` alone: nothing; with `VICTORY_STORE_BESIDE` a little.
- `VICTORY_DSTORAGE_WORKERS=8` in place of 16: each request three times shorter, no fewer long frames.
- mimalloc for the layer's own code, and the fills' destinations read in one walk: no change in frame time (the
  allocator's share of the submitting thread's samples, about a tenth in an older profile, is gone).
- List translation: its eight threads are about 90 % idle. It is not a limit.
- A pass of clippy's performance lints over the workspace: nothing in the paths a frame runs.

## The title's own settings

Its graphics settings object (the one that holds the frame rate) differs between the console profiles in some
38 fields: levels of 1 to 3 on Series X where Series S has 0 or 1, one scale of 1.0 against 0.8, the output size.
`VICTORY_SETTINGS_DUMP` writes them out; `VICTORY_SETTINGS_SET` sets single ones, for finding which of them a
lighter profile at the Series X output size could use.

# GPU timing on Pascal (2026-11-30)

The stable frame is GPU-bound: with `VICTORY_GPU_TIMING=1 VICTORY_D3D12_DRED=1`
the card spends 237.5 ms in compute dispatches, 53.9 in indirect and 48.5 in
mesh a frame (346.8 ms total). The heaviest programs are pedestrian skinning
(~76 ms), hair/strand simulation (~33 ms), pose updates (~13 ms) and the water
FFT (18 ms). Dropping the top skinning program gives 2.06 fps but breaks the
characters; dropping hair is within noise. The accounting, the named
programs, the wave64 retries and the experiments are in
[`gpu-timing.md`](gpu-timing.md).

The group-wave variant for one-console-wave programs (Five Star Recomp's
`VW_GROUP_WAVE`) is the missing form for the group-64 ped-skinning wrapper;
the group-size pin (`VICTORY_WAVE_PIN32=1`) only covers groups of at most 32
threads and is neutral in the stable sample. See `gpu-timing.md`.

The one-barrier double-buffered exchange (`VICTORY_EXCHANGE_TWO_BUFFERS=1`)
was measured against the two-barrier form: per ped-skinning dispatch 0.52-0.60
ms against 0.55 ms, within noise; the lower total came from fewer commands in
the scene. It stays opt-in. The 64-lane work itself (~0.55 ms a dispatch) is
the cost, not the second barrier.

## The clamp and the missing mesh records (2026-11-30)

The indirect clamp needs `RWByteAddressBuffer` methods the system compiler
lacks, and the COM DXC returns `0x80004005` in this prefix. The official
`dxc.exe` CLI works: `dxc::compile` now tries it first. The visible base went
from ~4,000 to 6,605 draws (the mesh records run), 1.57/639 to 1.34/748 ms;
the RHI went from 787 black draws to 6,655 with a visible 3D scene. The
character is still dotted (wave64 ped skinning/left-out shaders). See
[`gpu-timing.md`](gpu-timing.md).

## Host OOM and the texture stipple (2026-11-30)

The desktop crash was a host OOM (`Out of memory: Killed process main`,
49 MB free, 5.4 GB zswap), not VRAM; the RT-shadow/BVH experiment (0.2 fps,
4.6 s frames) caused it. The runners now stop below 2 GiB `MemAvailable`
(`VICTORY_RAM_KILL_MB`). The dotted character/trees persist without the ped
skinning and with RT shadows, while 14,917 textures wait and 29,116 are
uploaded: the stipple is texture streaming, not the wave64 skinning or RT.
The 32 GB host / 11 GB card are at their limit. See `gpu-timing.md`.

## Baseline retired (2026-11-30)

The `1.59 fps / 629.8 ms / 3,163 draws` sample is retired: it predates the
current block gate and memory state and cannot be reproduced. The reference
is now **929.4 ms at 4,292 draws** (`VICTORY_ATTRIB`, gate off), with the
gate-on 3,669-draw case at 3,619.9 ms recorded separately. The title-idle
gap at 6,000+ draws is the title's own streaming limiter, not a residency
or gate wait (see `PASCAL-AB.md` Phase 0c).
