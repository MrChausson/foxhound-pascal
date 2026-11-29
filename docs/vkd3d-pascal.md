# vkd3d-proton on Pascal: the seven world compute shaders

The title's seven largest world compute programs (among them its own
temporal upscaler) made a pipeline worker die with `overflowed its stack`
inside vkd3d-proton's shader compile, even with a 1 GiB worker stack. The
cause is not our translator and not the DXIL parser: dxil-spirv's CFG
structurizer recurses without bound when one block has two back-edge
successors, or two latches target one header. The generated DXIL has such a
CFG; LLVM/DXIL allows it.

Fixed upstream by dxil-spirv `b540c8a2` / vkd3d-proton `89439562`
(2026-11-25). Proton Experimental `11.0-20261123b` ships the older
`34f0ff8` and is affected.

## The build used here

vkd3d-proton `30b0eb9` (the installed Proton's version) with dxil-spirv
`34f0ff8` and the four-line back-edge workaround in
[`vkd3d-backedge.patch`](vkd3d-backedge.patch) (upstream PR #381):

```sh
cd vkd3d-proton
cd subprojects/dxil-spirv && git apply /path/to/vkd3d-backedge.patch && cd ../..
# Vulkan-Headers and SPIRV-Headers submodules must be present.
meson setup build.fast --cross-file build-win64.txt --buildtype release \
  --prefix /tmp/opencode/vkd3d/vkd3d-fast --libdir x64 --bindir x64
ninja -C build.fast
```

Artifacts: `build.fast/libs/d3d12/d3d12.dll` and
`build.fast/libs/d3d12core/d3d12core.dll`.

## Install under Proton (reversible)

Proton copies the DLLs from its own tree into the prefix on start; replace
both, with backups:

```sh
PROTON="$HOME/.local/share/Steam/steamapps/common/Proton - Experimental"
V="$PROTON/files/lib/wine/vkd3d-proton/x86_64-windows"
P="$HOME/.local/share/victory/proton/drive_c/windows/system32"
for f in d3d12.dll d3d12core.dll; do
  cp -a "$V/$f" "$V/$f.orig"; cp -a "$P/$f" "$P/$f.orig"
done
install -m755 build.fast/libs/d3d12/d3d12.dll "$V/"
install -m755 build.fast/libs/d3d12core/d3d12core.dll "$V/"
install -m755 build.fast/libs/d3d12/d3d12.dll "$P/"
install -m755 build.fast/libs/d3d12core/d3d12core.dll "$P/"
```

Verify: `md5sum` of the core is `4cc8a15b874d65b4d29766ee3b27da20` for the
build above; the stock `20261123b` backups here are
`d3d12core.dll.orig-20261129` (`e5b63bd0…`) and the master build is
`…master-20261129` (`8c4b2ea8…`).

With this build, a run with all seven shaders enabled shows **0**
`overflowed its stack`, and the layer's card-buffer compare still works
(`no host copies in the card's memory` = 0). The master build fixes the
seven too but its compiler path leaves the compare shader's root signature
out, so the fast base loses its card copies (run `heap-submit`).
