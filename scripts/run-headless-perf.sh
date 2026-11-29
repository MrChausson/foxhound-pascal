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
export VICTORY_PIPELINE_WORKERS="${VICTORY_PIPELINE_WORKERS:-8}"
export VICTORY_PIPELINE_BOOK=1
export VICTORY_PIPELINE_LOWEST=0
export VICTORY_PIPELINE_WAIT_MS=0
export VICTORY_CARD_BUFFERS="${VICTORY_CARD_BUFFERS:-0}"
export VICTORY_CARD_BUFFERS_MIN_MB="${VICTORY_CARD_BUFFERS_MIN_MB:-1}"
export VICTORY_CARD_BUFFERS_MB="${VICTORY_CARD_BUFFERS_MB:-1024}"
export VICTORY_NO_WATCHDOG=1
export VICTORY_SHADER_LOOP_LIMIT=256
export VICTORY_RELAY="${VICTORY_RELAY:-2}"
export VICTORY_LATE_WAIT="${VICTORY_LATE_WAIT:-3}"
export VICTORY_WIDE_BACK="${VICTORY_WIDE_BACK:-1}"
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
# Optional experiment: let the title's own temporal upscaler draw the world
# at 960x540 inside a 1280x720 output, instead of the FidelityFX fallback.
# `VICTORY_PROFILE=own-upscaler scripts/run-headless-perf.sh run` turns it on.
if [ "${VICTORY_PROFILE:-}" = "own-upscaler" ]; then
    export VICTORY_OUTPUT="${VICTORY_OUTPUT:-1280x720}"
    export VICTORY_RENDER_SCALE="${VICTORY_RENDER_SCALE:-0.75}"
    export VICTORY_UPSCALER="${VICTORY_UPSCALER:-6}"
fi
export VICTORY_LOG=info
# Seven compute programs overflow the 256 MiB pipeline-worker stack inside
# the host driver's shader compile on a cold cache (the translation itself
# now succeeds). Leave their pipelines out until vkd3d-proton/the translator
# is fixed; the rest of the menu and world still draw.
export VICTORY_LEAVE_OUT="${VICTORY_LEAVE_OUT:-32ed072b9f845048,fdd56d97a806bcca,afeea48bbb9913ad,17829ac71aab4e8d,e8c962358d862e3f,a1b20bc47e3c9597,559d9f0184e15fe3}"
export VICTORY_D3D12_BACKGROUND="${VICTORY_D3D12_BACKGROUND:-0}"
export VICTORY_POKE="${VICTORY_POKE:-71b6340:1}"
# Memory: the default 8 MiB of mesh scratch a list (only indirect mesh uses
# it, but it is nearly free), and 1 GiB of texture copies. The watcher polls
# every 0.5 s and stops at 9 GiB, below the 11.1 GiB that hung this machine.
export VICTORY_MESH_BYTES_MB="${VICTORY_MESH_BYTES_MB:-8}"
export VICTORY_TEXTURE_BUDGET_MB="${VICTORY_TEXTURE_BUDGET_MB:-256}"
export VICTORY_VRAM_KILL_MB="${VICTORY_VRAM_KILL_MB:-9000}"
export VICTORY_KEYS_FILE="$keys_win"
export VICTORY_CAPTURE="$cap_win"
export VICTORY_CAPTURE_WORLD="${VICTORY_CAPTURE_WORLD:-1}"
# Dense captures: one every second of a 30 fps run, for about five minutes.

# Run through cmd.exe so the title's log is written inside the prefix where
# it can be read from the host, instead of being swallowed by gamescope.
printf '@echo off\r\ncd /d Z:\\run\\media\\faster\\gta6\\GTA6\\GTA6.Xbox.v1.0.2.1-CYBERLEEK\r\nS:\\victory\\victory.exe run "Z:\\run\\media\\faster\\gta6\\GTA6\\GTA6.Xbox.v1.0.2.1-CYBERLEEK\\game_scarlett_master.exe" --execute --console series-s > C:\\v-run.log 2>&1\r\necho %%ERRORLEVEL%% > C:\\v-run.exit\r\n' > "$WINEPREFIX/pfx/drive_c/v-run.cmd"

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
