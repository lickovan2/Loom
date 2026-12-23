set -u
export LOOM_GPUI_BUNDLE="$PWD/Devkit/gpui/target/LoomGPUI.bundle"
bench=$(find .build/bench -type f -name LoomLayoutBench -perm +111 | grep -v dSYM | head -1)
out=$(mktemp -d)
cat > "$out/peak.py" <<'PY'
import json, sys
def find(value, path=""):
    if isinstance(value, dict):
        for name, inner in value.items():
            if isinstance(inner, (int, float)):
                if name in ("peakMegabytes", "p50", "p95", "mean", "instructions"): yield path + name, round(inner, 2)
            else: yield from find(inner, path + name + ".")
    elif isinstance(value, list):
        for inner in value: yield from find(inner, path)
rows = {}
for name, value in find(json.load(open(sys.argv[1]))): rows.setdefault(name, []).append(value)
print("PEAK", sys.argv[2], json.dumps(rows)[:900], flush=True)
PY
biggest() { for pid in $(pgrep -f LoomLayoutBench); do echo "$(ps -o rss= -p $pid) $pid"; done | sort -rn | head -1 | awk '{print $2}'; }
run() {
  scene=$1; keep=$2; mode=$3; backend=$4
  if [ "$keep" = off ]; then unset LAB_KEEP; else export LAB_KEEP=$keep; fi
  LOOM_BACKEND=$backend perl -e 'alarm 200; exec @ARGV' "$bench" --backend $backend --scenario $scene --runs 3 $mode --json "$out/r.json" > "$out/log" 2>&1 || { echo "FAILED $*"; tail -5 "$out/log"; }
  python3 "$out/peak.py" "$out/r.json" "$scene keep=$keep $mode $backend"
  grep "$scene" "$out/log" | tail -1
  rm -f "$out/r.json"
}
for round in 1 2; do
  for keep in off 1 0; do
    for mode in --unpaced --paced; do
      [ $mode = --paced ] && set -- "" || set -- $mode
      run window-resize $keep $mode gpui
    done
  done
done
run window-resize off --unpaced ca
run window-resize off --paced ca
echo "##### parts"
for scene in window-resize media-viewer-morph media-grid-zoom chat-emoji-wall sticker-grid-fling everything-window; do
  for keep in off 1; do
    if [ $keep = 1 ] && [ $scene != window-resize ] && [ $scene != media-viewer-morph ]; then continue; fi
    if [ "$keep" = off ]; then unset LAB_KEEP; else export LAB_KEEP=$keep; fi
    rm -f "$out/lab"
    LAB_LOG="$out/lab" LOOM_BACKEND=gpui "$bench" --backend gpui --scenario $scene --loop 13 --unpaced > "$out/loop" 2>&1 &
    started=$!
    sleep 5
    best=0
    for sample in $(seq 9); do
      sudo footprint -p $(biggest) > "$out/now" 2>&1
      size=$(sed -n 's/.*Footprint: \([0-9]*\) MB.*/\1/p' "$out/now" | head -1)
      if [ "${size:-0}" -gt $best ]; then best=$size; cp "$out/now" "$out/best"; sudo vmmap $(biggest) 2>/dev/null | grep -iE "surface|IOAccel|owned" | awk '{print $1,$2,$3,$4,$5,$6,$7}' | sort | uniq -c | sort -rn | head -25 > "$out/map"; fi
      sleep 0.4
    done
    pkill -f LoomLayoutBench; wait $started 2>/dev/null
    echo "PARTS $scene keep=$keep $best MB"
    grep -E "MB|KB" "$out/best" | sed 1d | head -8 | sed 's/^/  /'
    sort -t' ' -k6 -n "$out/lab" | awk '{print "  LAB", $0}' | sort -k7 -n | tail -3
    tail -3 "$out/lab" | sed 's/^/  LAST /'
    head -12 "$out/map" | sed 's/^/  MAP /'
  done
done
echo "##### done"
