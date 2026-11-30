#!/usr/bin/env bash
# Run the title headless: no window, no keyboard grab, no OS input injection.
# Frames are saved by VIctory itself (VICTORY_CAPTURE); keys come from a file
# (VICTORY_KEYS_FILE), so the desktop session is never touched.
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
run=${1:-run1}
cap_linux="$HOME/.local/share/victory/captures/$run"
cap_win="Z:${cap_linux//\//\\}"
keys_linux="$HOME/.local/share/victory/keys.txt"
mkdir -p "$HOME/.cache/victory/vkd3d" "$HOME/.cache/victory/dxvk" "$cap_linux"
: > "$keys_linux"

# Windows paths for the layer (Proton's Z: is the host root).
keys_win="Z:${keys_linux//\//\\}"
config_win='Z:\home\faster\.config\victory\victory.toml'

export WINEPREFIX="$HOME/.local/share/victory/proton"
export PROTONPATH="$HOME/.local/share/Steam/steamapps/common/Proton - Experimental"
export GAMEID=umu-victory
export STORE=none
export WINEDLLOVERRIDES='d3d12,d3d12core,dxgi=n,amdxcffx64=d'
export VKD3D_SHADER_CACHE_PATH="$HOME/.cache/victory/vkd3d"
export VKD3D_DEBUG="${VKD3D_DEBUG:-err}"
export DXVK_STATE_CACHE_PATH="$HOME/.cache/victory/dxvk"
export STEAM_COMPAT_MOUNTS=/run/media/faster/gta6
export STEAM_COMPAT_INSTALL_PATH=/run/media/faster/gta6/victory
export WINEDEBUG=-all

export VICTORY_CONFIG="$config_win"
# Pascal has no fragment-shader barycentrics; the translator recovers them
# from interpolated corner varyings. FSR4 is replaced by a colour upscale.
export VICTORY_BARYCENTRICS=0
export VICTORY_FSR_FALLBACK="${VICTORY_FSR_FALLBACK:-1}"
export VICTORY_DXC='Z:\run\media\faster\gta6\victory'
export VICTORY_DXIL='Z:\run\media\faster\gta6\victory\dxil.dll'
export VICTORY_FALLBACK_DUMP="${VICTORY_FALLBACK_DUMP:-Z:\run\media\faster\gta6\victory\fallback-dump}"
export VICTORY_DYNAMIC_SLOTS="${VICTORY_DYNAMIC_SLOTS:-65536}"
# Four workers with 1 GiB stacks: the world's compute programs still
# overflowed 256 MiB, and eight workers compile enough at once to fill the
# card with driver memory.
export VICTORY_PIPELINE_WORKERS="${VICTORY_PIPELINE_WORKERS:-4}"
export VICTORY_PIPELINE_BOOK="${VICTORY_PIPELINE_BOOK:-0}"
export VICTORY_PIPELINE_LOWEST=0
export VICTORY_PIPELINE_WAIT_MS=0
# Title buffers and windows of title memory in the card's own memory: with
# every copy in the PC's, shaders read vertices, indices and constants over
# PCIe (the fork measured 3 -> 21-25 fps when 1 GiB of windows moved to the
# card). 4 KiB and up, 256 MiB in all, as the 4 GB profile has them.
export VICTORY_CARD_BUFFERS="${VICTORY_CARD_BUFFERS:-1}"
export VICTORY_CARD_BUFFERS_MIN_KB="${VICTORY_CARD_BUFFERS_MIN_KB:-4096}"
export VICTORY_CARD_BUFFERS_MB="${VICTORY_CARD_BUFFERS_MB:-256}"
export VICTORY_CARD_WINDOWS_MB="${VICTORY_CARD_WINDOWS_MB:-1024}"
export VICTORY_NO_WATCHDOG=1
export VICTORY_SHADER_LOOP_LIMIT=256
export VICTORY_RELAY="${VICTORY_RELAY:-2}"
export VICTORY_LATE_WAIT="${VICTORY_LATE_WAIT:-0}"
export VICTORY_WIDE_BACK="${VICTORY_WIDE_BACK:-1}"
# The 4 GB profile's CPU switches, all off by default upstream.
export VICTORY_TEXTURE_NO_WAIT="${VICTORY_TEXTURE_NO_WAIT:-1}"
export VICTORY_JOIN_COPIES="${VICTORY_JOIN_COPIES:-1}"
export VICTORY_CARD_REHASH_RUNS="${VICTORY_CARD_REHASH_RUNS:-1}"
export VICTORY_RELAY_COPY="${VICTORY_RELAY_COPY:-1}"
export VICTORY_INDIRECT_WINDOW="${VICTORY_INDIRECT_WINDOW:-1}"
export VICTORY_INDIRECT_BATCH="${VICTORY_INDIRECT_BATCH:-2}"
export VICTORY_CARD_STEPS="${VICTORY_CARD_STEPS:-2}"
export VICTORY_CARD_AWAKE="${VICTORY_CARD_AWAKE:-1}"
export VICTORY_SHOW_AFTER="${VICTORY_SHOW_AFTER:-1}"
export VICTORY_UPLOAD_AHEAD="${VICTORY_UPLOAD_AHEAD:-1}"
export VICTORY_MAP_THREADS="${VICTORY_MAP_THREADS:-1}"
export VICTORY_LIST_POOL_MOST="${VICTORY_LIST_POOL_MOST:-128}"
# Performance profile measured on the 1080 Ti. Two mips gone (the low-end
# guide's setting) keeps the world textured instead of black; the 1 GiB
# budget is a starting point, not the old 32 MiB starvation budget.
export VICTORY_TEXTURE_DROP_MIPS="${VICTORY_TEXTURE_DROP_MIPS:-2}"
export VICTORY_COPY_PLAIN="${VICTORY_COPY_PLAIN:-1}"
export VICTORY_WIDE_MERGE="${VICTORY_WIDE_MERGE:-1}"
# Keep a texture slot's last host copy for eight seconds when its pages are
# streamed out (the code's default is three): at one frame a second, three
# seconds is three frames, which is not enough for arms, hands and posters.
export VICTORY_TEXTURE_AWAY_MS="${VICTORY_TEXTURE_AWAY_MS:-8000}"
# Drain the streaming backlog at the old default (a larger 384 MiB budget
# brought the stable binary to 9.3 GiB of VRAM while the world loaded).
export VICTORY_TEXTURE_STAGE_MB="${VICTORY_TEXTURE_STAGE_MB:-192}"
# The 720p profile: the FidelityFX fallback upscales the world from the
# title's 853x480 to 1280x720. The title's own upscaler (VICTORY_UPSCALER=6)
# is skipped here: its compute programs are among the seven that still
# overflow the pipeline workers, and without them it presents black.
if [ "${VICTORY_PROFILE:-}" = "own-upscaler" ]; then
    export VICTORY_OUTPUT="${VICTORY_OUTPUT:-1280x720}"
    export VICTORY_RENDER_SCALE="${VICTORY_RENDER_SCALE:-0.75}"
    export VICTORY_UPSCALER="${VICTORY_UPSCALER:-7}"
    # The layer reports a 4K television by default; the title sizes some of
    # its targets from it. Report the set the profile renders for.
    export VICTORY_DISPLAY_MODE="${VICTORY_DISPLAY_MODE:-1280x720}"
    # 720p output leaves room on the 1080 Ti for the world's copies.
    export VICTORY_TEXTURE_BUDGET_MB="${VICTORY_TEXTURE_BUDGET_MB:-512}"
    # The layer sizes its own copies from this, so the process stays under
    # the card's 11 GiB while the system and the compositor take theirs.
    export VICTORY_VRAM_BUDGET_MB="${VICTORY_VRAM_BUDGET_MB:-8192}"
    # Below the 11.1 GiB that hung this machine once.
    export VICTORY_VRAM_KILL_MB="${VICTORY_VRAM_KILL_MB:-9500}"
    # 512 MiB of staging drains the load's backlog without the 9 GiB peak a
    # larger budget reached.
    export VICTORY_TEXTURE_STAGE_MB="${VICTORY_TEXTURE_STAGE_MB:-512}"
    # PR #3817's measured profile (RTX 3060 Laptop 6 GB: 106 -> 84 ms of
    # preparation, 8.8 -> 10.5 fps, correct image without low volumetrics).
    export VICTORY_LOD_SCALE="${VICTORY_LOD_SCALE:-0.35}"
    export VICTORY_SMALL_CULL="${VICTORY_SMALL_CULL:-2.5}"
    export VICTORY_VEHICLE_LOD_BIAS="${VICTORY_VEHICLE_LOD_BIAS:-0.5}"
    export VICTORY_LOW_SHADOWS="${VICTORY_LOW_SHADOWS:-1024}"
    # Card memory only for the texture levels the title actually holds; the
    # community measures up to 3 GiB less VRAM with this on. Off while the
    # drop below is on: the tile path reads from the held levels, the drop
    # path from a level further down, and together they would fight.
    export VICTORY_LEVELS_ON_DEMAND="${VICTORY_LEVELS_ON_DEMAND:-0}"
    # Renderer port: windows of title memory outside buffers (what shaders
    # reach by raw address, 3.5 GB while the world loaded in run own12) are
    # used where the title has them instead of copied to the PC's memory
    # and pinned. Host pages are locked while such a window stands.
    export VICTORY_PORT_VIEWS="${VICTORY_PORT_VIEWS:-1}"
    # The 174 MB buffer at the ring base in place removes 365 MB of
    # compares and ~8.6 GB of write-watch a frame, but the card then reads
    # and writes it over PCIe. The stable A/B on the 1080 Ti (benchmark hook
    # timing only the accepted frames) was 1.51 fps / 660 ms without it and
    # 1.57 fps / 639 ms with it: neutral. Off by default; opt in with =1
    # when the CPU copies are the limit and the bus is not.
    export VICTORY_PORT_CONSTANTS="${VICTORY_PORT_CONSTANTS:-0}"
fi
export VICTORY_LOG=info
# Seven compute programs still overflow a 1 GiB pipeline-worker stack inside
# the host driver's shader compile (256 MiB did too). One of them is the
# title's own temporal upscaler, which is why VICTORY_UPSCALER=7 and the
# FidelityFX fallback are the profile: with 6 the world presents black while
# the UI still draws. With all seven back in, the workers die and the world's
# pipelines never finish (run own18: 1,393 being made for minutes).
# The last two are the volumetrics / in-scattering pass the low-end guide
# leaves out on a 4 GB card: no haze, no dark water blocks, fewer draws and
# fewer textures to stream through the mirror.
export VICTORY_LEAVE_OUT="${VICTORY_LEAVE_OUT:-32ed072b9f845048,fdd56d97a806bcca,afeea48bbb9913ad,17829ac71aab4e8d,e8c962358d862e3f,a1b20bc47e3c9597,559d9f0184e15fe3,6f225b641c5b0708,5dc3b25986622949}"
export VICTORY_D3D12_BACKGROUND="${VICTORY_D3D12_BACKGROUND:-0}"
export VICTORY_POKE="${VICTORY_POKE:-71b6340:1}"
# Memory: 2 MiB of mesh scratch a list (only indirect mesh uses it), and 1 GiB
# of texture copies. The watcher polls every 0.5 s and stops at the guard.
export VICTORY_MESH_BYTES_MB="${VICTORY_MESH_BYTES_MB:-2}"
export VICTORY_TEXTURE_BUDGET_MB="${VICTORY_TEXTURE_BUDGET_MB:-256}"
export VICTORY_VRAM_KILL_MB="${VICTORY_VRAM_KILL_MB:-9000}"
export VICTORY_KEYS_FILE="$keys_win"
# `VICTORY_CAPTURE=none` keeps a measurement run from writing frames: the
# fast loop tests behaviour and numbers, not the picture.
if [ "${VICTORY_CAPTURE:-}" = "none" ]; then
    unset VICTORY_CAPTURE VICTORY_CAPTURE_WORLD
else
    export VICTORY_CAPTURE="${VICTORY_CAPTURE:-$cap_win}"
    export VICTORY_CAPTURE_WORLD="${VICTORY_CAPTURE_WORLD:-1}"
fi
# Dense captures: one every second of a 30 fps run, for about five minutes.

# `VICTORY_MODE=warm`: make the host pipelines the book recorded ahead of a
# run, in the same prefix and with the same paths, then leave. A compiler
# that dies costs one pipeline here, not the title.
if [ "${VICTORY_MODE:-}" = "warm" ]; then
    gamescope --backend headless -W 1280 -H 720 -w 1280 -h 720 -r 30 -- \
        umu-run 'Z:\run\media\faster\gta6\victory\victory.exe' warm --used --jobs "${VICTORY_WARM_JOBS:-8}" || true
    exit 0
fi

# Run through cmd.exe so the title's log is written inside the prefix where
# it can be read from the host, instead of being swallowed by gamescope.
console_profile=${VICTORY_CONSOLE_PROFILE:-series-s}
printf '@echo off\r\ncd /d Z:\\run\\media\\faster\\gta6\\GTA6\\GTA6.Xbox.v1.0.2.1-CYBERLEEK\r\nS:\\victory\\victory.exe run "Z:\\run\\media\\faster\\gta6\\GTA6\\GTA6.Xbox.v1.0.2.1-CYBERLEEK\\game_scarlett_master.exe" --execute --console %s > C:\\v-run.log 2>&1\r\necho %%ERRORLEVEL%% > C:\\v-run.exit\r\n' "$console_profile" > "$WINEPREFIX/pfx/drive_c/v-run.cmd"

# Stop the run before the card's memory fills: a hard hang here rebooted
# the PC at 11.1 GiB used.
watch_vram() {
    while :; do
        used=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits 2>/dev/null | head -1 | tr -d ' ')
        if [ -n "$used" ] && [ "$used" -ge "$VICTORY_VRAM_KILL_MB" ]; then
            echo "VIctory: VRAM ${used} MiB >= ${VICTORY_VRAM_KILL_MB} MiB: stopping the run" >&2
            pkill -f 'victory.exe run' 2>/dev/null || true
            pkill -f 'gamescope --backend headless' 2>/dev/null || true
            return
        fi
        # The desktop crashed on 2026-11-30 with the kernel OOM killer (49 MB
        # free, 5.4 GB in zswap) while the VRAM guard was green. Stop before
        # the host runs out: MemAvailable, the kernel's own reclaimable figure.
        avail=$(awk '/^MemAvailable:/ {print int($2/1024)}' /proc/meminfo)
        if [ -n "$avail" ] && [ "$avail" -lt "${VICTORY_RAM_KILL_MB:-2048}" ]; then
            echo "VIctory: host RAM available ${avail} MiB < ${VICTORY_RAM_KILL_MB:-2048} MiB: stopping the run" >&2
            pkill -f 'victory.exe run' 2>/dev/null || true
            pkill -f 'gamescope --backend headless' 2>/dev/null || true
            return
        fi
        sleep 0.5
    done
}
watch_vram &
watcher=$!
trap 'kill "$watcher" 2>/dev/null || true' EXIT
nice -n 10 ionice -c2 -n7 gamescope \
    --backend headless -W 1280 -H 720 -w 1280 -h 720 -r 30 -- \
    umu-run cmd.exe /d /c 'C:\v-run.cmd' || true
kill "$watcher" 2>/dev/null || true
trap - EXIT
