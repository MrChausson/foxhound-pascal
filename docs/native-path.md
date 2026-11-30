# Native Pascal path for the world's opaque mesh material
> **Correction (2026-11-30):** the 41.80 ms mesh pair `f0c7efd2` +
> `7d85c9ca` is a **depth-only prepass** (0 render targets, D16 depth, 490
> commands), not the colour material. The 32-command colour pair is
> `7eefb872` + `8c5512c9` at 9.24 ms (288.8 µs/draw); the colour design
> below applies to that pair, while the depth prepass needs only the
> compute cull/expand and a depth-only draw. The 41.8 ms/490 = 0.085 ms/draw
> number is the depth-pass target; the colour target is 0.289 ms/draw.


## The material and the number to beat

The heaviest single entry in the full per-command timing (`PASCAL-AB.md`,
GPU breakdown) is the world mesh pair:

- mesh `f0c7efd2aceb2aaa`
- pixel `7d85c9cab3c80721`

**41.80 ms/frame in 490 commands**, i.e. **0.0853 ms per draw** at the
4,890-draw timing sample. This is an opaque world material: it writes the
world's depth/colour path and is not a post-process or a bake. The native
pipeline has to beat **0.085 ms/draw** while producing the same two targets.

The two unnamed compute programs next to it (19.0 ms and 13.8 ms) and the
other Ped/hair compute are separate work; they are not part of this
material's draw.

## What the layer already provides

The layer already translates the console mesh program to compute on Pascal
(no mesh-shader stage) and draws its output through a host vertex/pixel
pipeline. For this pair the pipeline log gives:

- `MeshLayout { threads: 128, max_vertices: 128, max_primitives: 128,
  vertex_dwords: 8, primitive_dwords: 0 }`, `expanded: false`;
- mesh stage `user_data=3`, `samplers=0`;
- pixel stage `user_data=1`, `samplers=0`.

So the layer provides, per draw:

- **Mesh input**: the title's meshlet/record buffers and their root
  constants, already copied/uploaded through the same title-memory and
  view-heap paths as every other draw.
- **Mesh output**: a 128-vertex / 128-primitive group written to the mesh
  output spaces (`MESH_OUT_SPACE`, vertex and primitive rings); the host
  runs the mesh program as compute and then a fallback vertex shader feeds
  a normal indexed draw.
- **Vertex format**: the mesh output is 8 dwords per vertex in the
  console's layout; the fallback pipeline already reads position, clip
  distance, colour and texture coordinates from it.
- **Indices**: the primitive ring's corner indices, built by the mesh
  program, not a title index buffer.
- **Material constants**: the root constants and table CBVs the title
  binds (the pipeline cache and root-signature path already carry them).
- **Textures**: the title's bindless view heap; this pixel stage has no
  static sampler, so its textures and sampler come from the descriptor
  heaps the layer mirrors and uploads. The layer already owns host copies,
  residency, streaming and the texture queue for those slots.

## What the console shader does

The console mesh program expands one meshlet group into 128 vertices and
128 primitives, computes `SV_Position` and `SV_ClipDistance`, carries the
interpolants (colour and four texture-coordinate sets), and writes the
primitive ring. The pixel program is an opaque material pass: it samples
the material's textures through the bindless descriptor heaps and writes
two render targets (the world's colour/GBuffer pair). It uses wave-level
operations and descriptor-heap indexing; on the console those are 64-lane
wave operations and a console descriptor model.

On Pascal the layer cannot run a mesh shader or a 64-lane wave. It runs the
mesh program as a 128-thread compute group (four 32-lane host waves) and
the pixel as an ordinary 32-lane pixel shader. That is correct but leaves
the mesh expansion, the bindless lookup and the wave-level material code in
the translated path.

## The Pascal-native equivalent

A native pipeline should remove the console mesh/wave emulation, not merely
make it faster:

1. **Geometry**: replace the mesh program with a compute cull/expand pass
   over the same meshlet records, writing a compact vertex buffer (position,
   clip distance, colour, four texcoord sets) and a 16-bit/32-bit index
   buffer. The pass uses 32-lane groups and one thread per meshlet, with a
   prefix sum for the output offsets; it writes the same 128-vertex groups
   but no mesh output rings and no mesh fallback vertex shader.
2. **Draw**: one indexed `DrawIndexedInstanced` per visible meshlet batch,
   or an indirect draw whose arguments the cull pass writes. No mesh
   shader, no `ExecuteIndirect` mesh signature, no 128-thread mesh
   fallback.
3. **Vertex format**: a packed 32- or 48-byte vertex: position (3×f32),
   clip distance (f32), colour (2×u32 or 4×f16), four texcoords (4×2×f16
   or 4×f32 as the material needs). The layer already has the console
   values; the native pass only changes their storage.
4. **Material constants**: one small CBV per material with the same
   constants the console pixel reads (material parameters, texture indices,
   alpha-test threshold if any). The layer already tracks the CBV contents;
   the native path can upload them once per material rather than mirroring
   the console root tables.
5. **Textures**: a bounded table of the material's textures (albedo,
   normal, ORM/mask, detail) instead of bindless heap indices. The layer
   already resolves the view-heap slots; a native descriptor table of four
   to eight SRVs is enough. Residency/streaming stays the layer's existing
   texture path.
6. **Pixel shader**: a 32-lane HLSL/ DXIL shader that samples the explicit
   table, evaluates the same BRDF/alpha-test and writes the two targets.
   Wave-level operations become 32-lane `WaveActive*`/`WaveReadLane*` or
   scalar per-pixel code; no wave64, no cross-half exchange, no
   descriptor-heap indexing.
7. **Depth/state**: the same depth test, two targets and blend state the
   layer already sets; no change to the world's render-target formats.

## What to measure

The target is the same two targets at **≤0.085 ms/draw** (the current
41.80 ms / 490 draws). Measure the native path on the same 4,890-draw
sample, with the same guards and no captures:

- ms/draw for the cull/expand pass, the draw and the pixel stage;
- GPU time for the whole material against 41.80 ms/frame;
- whether the two targets are bit-identical (or the same within the
  material's tolerances) to the translated path.

If the native pass cannot reach 0.085 ms/draw, the fallback is the current
mesh-as-compute path; the native path should then be kept only for the
opaque world material and not for the rest of the frame.
