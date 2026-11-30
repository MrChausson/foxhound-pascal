# The constant ring in upload memory (measured on Pascal)

`VICTORY_RING_UPLOAD=1` mirrors the title's constant ring in one persistent
`D3D12_HEAP_TYPE_UPLOAD` buffer the card reads directly. It is **off** by
default: on the GTX 1080 Ti it is neutral to negative, because every draw's
constants then come over PCIe instead of from a copy in card memory.

## What the ring is

The title carves it in its 32-bit graphics memory at `0x1E86440`: at runtime
the retail build uses **216 blocks of 128 KiB = 27 MiB** (the 32 x 256 KiB
defaults in the settings are not what this build runs). The CPU writes every
draw's constants and descriptor tables into it; the GPU address is
`[0x75DF138] + (pointer - [0x75DF140])`.

The layer used to treat it as any title buffer: a copy in the card's memory,
write-watched and refreshed. That cost 120-170 ms a frame in the RHI map and
is part of the `copies` line here.

## What this does

- `ring.rs` makes one upload buffer of the ring's size and maps it.
- The ring bump body `0x4D9D9A0` is replaced by our native version (the same
  arithmetic: base, per-context cursor/room, bump down aligned). The compute
  allocator reaches the same body through `0x555DF00`, so both are covered.
  The block that holds each returned range is marked in a dirty bitmap.
- Before a submission, only the dirty 128 KiB blocks are copied from the
  title's ring to the upload buffer (0.1-14 MB, 0.01-1.4 ms a frame, against
  113 MB / 9-64 ms when the whole ring was copied).
- `shadow::find` returns the mirror for an address inside the ring, so root
  views and buffer views bind the upload buffer's GPU address. No per-range
  refresh, write watch or copy-back is done for the ring.

Descriptor tables also live in the ring; the layer reads their bytes on the
CPU and builds its host heap from them, so they need no mirror.

## Measurements (visible profile, 7 shaders left out, 720p)

| Run | Ring | Port | Last frame | GPU | Copies |
|---|---|---|---|---|---|
| visualfix | off | off | 1.2 fps / 858 ms | 273 ms | 249 ms / 127 MB |
| ring-only | upload | off | 1.3 fps / 744 ms | 360 ms | 153 ms / 135 MB |
| portconst | off | 174 MB in place | **2.1 fps / 484 ms** | **127 ms** | 211 ms |
| port + ring (whole copy) | upload | on | 1.9 fps / 532 ms | 152 ms | 180 ms |
| port + ring (dirty blocks) | upload | on | 1.8 fps / 571 ms | 164 ms | 272 ms |

The ring mirror itself is cheap (copies 1 ms) but the GPU pays for reading
constants over the bus. The port already places the whole 174 MB buffer that
holds the ring, which is the better way on this card. The switch stays for
machines where the buffer cannot be placed and the copy is the larger cost.

The first instrumented hook (a trampoline around `0x4D9D9A0`) returned 0 with
a valid cursor/room; the native rewrite of the bump fixed it, and the compute
path needs no separate hook. The two `0x4E32460` bytes are the slow allocator,
not another bump: do not hook it.
