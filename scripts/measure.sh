#!/usr/bin/env bash
# One fast measurement run, one table row.
#
#   scripts/measure.sh baseline
#   scripts/measure.sh lod02 VICTORY_LOD_SCALE=0.2 VICTORY_SMALL_CULL=4.5
#   scripts/measure.sh --warm baseline            # record + warm pipelines once
#
# The run stops itself after VICTORY_EXIT_AFTER_WORLD_FRAMES (8 here) frames
# with 64 draws or more, so a test takes the boot, the account picker and the
# world load, not the minutes of streaming after the first world frame.
# Without captures the whole loop is about 3-4 minutes cold and less warm.
#
# The last world frame line, the last full frame line and the card's memory
# are cut into a row in ~/.local/share/victory/metrics.tsv and printed.
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd)
log="$HOME/.local/share/victory/proton/pfx/drive_c/v-run.log"
table="$HOME/.local/share/victory/metrics.tsv"
report="$HOME/.local/share/victory/world-report.txt"
frames=${VICTORY_EXIT_AFTER_WORLD_FRAMES:-3}

warm=0
if [ "${1:-}" = "--warm" ]; then
    warm=1
    shift
fi
label=${1:-run}
shift || true
# Remaining arguments are KEY=VALUE overrides for this run.
for pair in "$@"; do
    case "$pair" in
        *=*) export "$pair" ;;
        *) echo "measure: expected KEY=VALUE, got: $pair" >&2; exit 2 ;;
    esac
done

# Baseline kept the same from run to run: one variable at a time.
export VICTORY_PROFILE="${VICTORY_PROFILE:-own-upscaler}"
export VICTORY_UPSCALER="${VICTORY_UPSCALER:-7}"
export VICTORY_CAPTURE="${VICTORY_CAPTURE:-none}"
export VICTORY_EXIT_AFTER_WORLD_FRAMES="$frames"
# The measurement profile is the one that reached the world at 2-3 fps and
# 9.6 GB of total card use (nvidia-smi counts the shared copies too). The
# exit after 8 world frames is what keeps it under the guard: the manual runs
# died only after seconds of streaming past the first world frame. A low
# texture budget is worse here: the textures that do not fit wait in the
# PC's memory, which the card's use counts as well.
export VICTORY_LOD_SCALE="${VICTORY_LOD_SCALE:-0.35}"
export VICTORY_SMALL_CULL="${VICTORY_SMALL_CULL:-2.5}"
export VICTORY_VEHICLE_LOD_BIAS="${VICTORY_VEHICLE_LOD_BIAS:-0.5}"
export VICTORY_TEXTURE_BUDGET_MB="${VICTORY_TEXTURE_BUDGET_MB:-512}"
# Textures that do not fit wait for the card instead of taking a copy in the
# PC's memory: nvidia-smi counts those shared copies too, and they are what
# took the load's total past the guard while the card's own use was 7.4 GB.
export VICTORY_TEXTURES_IN_PC="${VICTORY_TEXTURES_IN_PC:-0}"
export VICTORY_CARD_WINDOWS_MB="${VICTORY_CARD_WINDOWS_MB:-768}"
export VICTORY_CARD_BUFFERS_MB="${VICTORY_CARD_BUFFERS_MB:-256}"
export VICTORY_VRAM_BUDGET_MB="${VICTORY_VRAM_BUDGET_MB:-9216}"
export VICTORY_VRAM_KILL_MB="${VICTORY_VRAM_KILL_MB:-10400}"
export VICTORY_PIPELINE_BOOK="${VICTORY_PIPELINE_BOOK:-0}"
# The account picker arrives around 90 s; Enter selects the only player.
# Repeats cover a slower boot.
export VICTORY_KEYS="${VICTORY_KEYS:-90:Enter,120:Enter,150:Enter,200:Enter,240:Enter,300:Enter}"
# The exit hook writes the world's own fps here (the log's writer may not
# have flushed when the process leaves).
export VICTORY_WORLD_REPORT="Z:${report//\//\\}"

stop_leftovers() {
    ps -eo pid,args | grep -E 'gamescope --backend headless|umu-run cmd.exe|victory.exe run' | grep -v grep | awk '{print $1}' |
        while read -r p; do kill -9 "$p" 2>/dev/null || true; done || true
    sleep 1
}

# One recording run (pipelines kept) and one warm pass: after this, the
# driver's cache has the pipelines the world creates, and later runs do not
# pay the cold compiles.
if [ "$warm" = 1 ]; then
    echo "measure: recording pipelines (one run, stops after 3 world frames)"
    stop_leftovers
    : > "$log"
    VICTORY_PIPELINE_BOOK=1 VICTORY_EXIT_AFTER_WORLD_FRAMES=3 \
        timeout 420 "$root/scripts/run-headless-perf.sh" warm-record >/dev/null 2>&1 || true
    echo "measure: warming"
    stop_leftovers
    VICTORY_MODE=warm VICTORY_WARM_JOBS="${VICTORY_WARM_JOBS:-8}" \
        timeout 1800 "$root/scripts/run-headless-perf.sh" warm >/dev/null 2>&1 || true
fi

echo "measure: $label (exit after $frames world frames)"
stop_leftovers
: > "$log"
rm -f "$HOME/.local/share/victory/proton/pfx/drive_c/v-run.exit" "$report"
started=$(date +%s)
launcher="$HOME/.local/share/victory/measure-launch.log"
: > "$launcher"
timeout 420 "$root/scripts/run-headless-perf.sh" "measure-$label" >>"$launcher" 2>&1 || true
elapsed=$(( $(date +%s) - started ))
stop_leftovers

python3 - "$log" "$table" "$label" "$elapsed" "$report" <<'PY'
import re, sys, datetime
log, table, label, elapsed = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
report = sys.argv[5]
text = open(log, "rb").read().decode("utf-8", "replace")
text = re.sub(r"\x1b\[[0-9;]*m", "", text)
lines = text.splitlines()

def last(pattern):
    rx = re.compile(pattern)
    for line in reversed(lines):
        m = rx.search(line)
        if m:
            return m
    return None

world = last(r"world frames: (\d+) frames, ([\d.]+) fps, ([\d.]+) ms/frame")
full = last(r"([\d.]+) fps, ([\d.]+) ms/frame \(([\d.]+) preparing: copies ([\d.]+) ms ([\d.]+) MB, textures ([\d.]+) ms ([\d.]+) MB; ([\d.]+) on the GPU; ([\d.]+) copying back ([\d.]+) MB\), (\d+) draws/frame")
mem = last(r"holds: (\d+) MB of (\d+) MB.*host textures alive (\d+) MB.*card (\d+) MB")
inplace = last(r"in place: (\d+) windows (\d+) MB")
def g(m, i, default="-"):
    return m.group(i) if m else default

# The exit hook's file is authoritative: the log's last line may predate
# the exit. Fall back to the line for older binaries.
wfps = wms = wframes = "-"
import os
if os.path.exists(report):
    vals = {k: v.strip() for k, v in (line.split("=", 1) for line in open(report) if "=" in line)}
    wframes, wfps, wms = vals.get("world_frames", "-"), vals.get("fps", "-"), vals.get("ms", "-")
elif world:
    wframes, wfps, wms = g(world, 1), g(world, 2), g(world, 3)

row = [
    datetime.datetime.now().isoformat(timespec="seconds"), label, str(elapsed),
    wfps, wms, wframes,
    g(full, 1), g(full, 2), g(full, 11), g(full, 3),
    g(full, 4), g(full, 5), g(full, 6), g(full, 7), g(full, 8), g(full, 9), g(full, 10),
    g(mem, 1), g(mem, 2), g(mem, 3), g(mem, 4), g(inplace, 1), g(inplace, 2),
]
header = ["time","label","seconds","world_fps","world_ms","world_frames","fps","ms","draws","prep_ms",
          "copies_ms","copies_mb","textures_ms","textures_mb","gpu_ms","back_ms","back_mb",
          "vram_mb","budget_mb","host_tex_mb","card_copies_mb","inplace_windows","inplace_mb"]
import os
if not os.path.exists(table):
    with open(table, "w") as f:
        f.write("\t".join(header) + "\n")
with open(table, "a") as f:
    f.write("\t".join(row) + "\n")

print(f"measure: {elapsed}s")
print(f"  world   {row[5]} frames, {row[3]} fps, {row[4]} ms/frame")
print(f"  last    {row[6]} fps, {row[7]} ms, {row[8]} draws; GPU {row[14]} ms, prep {row[9]} ms "
      f"(copies {row[10]} ms/{row[11]} MB, textures {row[12]} ms/{row[13]} MB), back {row[15]} ms/{row[16]} MB")
print(f"  card    {row[17]} MB of {row[18]} MB; host textures {row[19]} MB; card copies {row[20]} MB; "
      f"in place {row[21]} windows/{row[22]} MB")
print(f"  row     {table}")
PY
