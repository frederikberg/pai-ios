# Sourced by the scripts beside it. Bash 3.2: macOS ships nothing newer, and no `timeout`.

SIM_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
. "$SIM_DIR/lane.env"

BRIDGE=http://127.0.0.1:8765

# Chosen from what the machine actually has: device lists change between images, and a hardcoded
# name fails late and confusingly. The app is drawn for a phone, so a folding or dual-screen model
# (its first display is a wide one) comes last; among the rest the newest "Pro" wins, then the
# newest plain model, then whatever is left. The candidates go to stderr, so a log shows what the
# choice was made from.
sim_pick_device() {
  xcrun simctl list devices available -j | python3 -c "
import json, re, sys
devices = json.load(sys.stdin)['devices']
wide = re.compile(r'Duo|Fold|Flip', re.I)
def rank(name):
    m = re.fullmatch(r'iPhone (\d+)( Pro)?', name)
    if wide.search(name): return (0, 0)
    if m: return (3 if m.group(2) else 2, int(m.group(1)))
    return (1, 0)
found = []
for runtime in sorted(devices, reverse=True):
    if 'iOS' not in runtime: continue
    for d in devices[runtime]:
        if d.get('isAvailable') and 'iPhone' in d['name']:
            found.append((rank(d['name']), runtime, d['name'], d['udid']))
    if found: break
for rk, runtime, name, udid in found:
    print('candidate:', runtime, name, rk, file=sys.stderr)
if found:
    print(max(found, key=lambda f: f[0])[3])
"
}

# `bootstatus -b` can wait forever on a simulator that hung during boot, so it runs in the
# background under a deadline. Returns non-zero when the deadline passes.
sim_wait_booted() {
  local udid=$1 deadline=$((SECONDS + $2)) pid
  xcrun simctl bootstatus "$udid" -b > /dev/null &
  pid=$!
  while kill -0 "$pid" 2> /dev/null; do
    if [ "$SECONDS" -ge "$deadline" ]; then
      kill "$pid" 2> /dev/null
      wait "$pid" 2> /dev/null
      return 1
    fi
    sleep 2
  done
  wait "$pid"
}

sim_find_app() {
  find "$1/Build/Products" -name '*.app' -maxdepth 3 | head -1
}
