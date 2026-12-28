# Sourced by the scripts beside it. Bash 3.2: macOS ships nothing newer, and no `timeout`.

SIM_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
. "$SIM_DIR/lane.env"

BRIDGE=http://127.0.0.1:8765

# A phone-shaped model: the app is drawn for a phone, and a folding or dual-screen one (the image
# lists "iPhone Duo") has a wide first display, which draws every screen with the top bar as a
# rail. `rank` scores a device or device type name, 0 for a wide one and for anything that
# is not an iPhone; among the rest the newest "Pro" wins, then the newest plain model.
#
# With SIM_FAMILY=ipad the device is an iPad instead: the largest "Pro" first, since a layout meant
# for a wide window shows most there.
SIM_FAMILY=${SIM_FAMILY:-iphone}
PHONE_RANK_PY="
import re
def rank(name):
    if '$SIM_FAMILY' == 'ipad':
        if 'iPad' not in name: return (0, 0)
        size = re.search(r'(\\d+(?:\\.\\d+)?)-inch', name)
        return (3 if 'Pro' in name else 2 if 'Air' in name else 1, float(size.group(1)) if size else 0)
    if 'iPhone' not in name or re.search(r'Duo|Fold|Flip', name, re.I): return (0, 0)
    m = re.fullmatch(r'iPhone (\\d+)( Pro)?', name)
    if m: return (3 if m.group(2) else 2, int(m.group(1)))
    return (1, 0)
"

# What the image offers, in the log: every runtime, device type and device. A wrong pick is then
# settled by reading the log, not by another run.
sim_describe() {
  echo '--- simulator runtimes' >&2
  xcrun simctl list runtimes available >&2 || true
  echo '--- simulator device types' >&2
  xcrun simctl list devicetypes >&2 || true
  echo '--- simulator devices' >&2
  xcrun simctl list devices available >&2 || true
}

# The udid of the best existing phone-shaped device, or nothing.
sim_pick_device() {
  xcrun simctl list devices available -j | python3 -c "
import json, sys
$PHONE_RANK_PY
devices = json.load(sys.stdin)['devices']
found = []
for runtime in sorted(devices, reverse=True):
    if 'iOS' not in runtime: continue
    for d in devices[runtime]:
        if d.get('isAvailable') and rank(d['name'])[0] > 0:
            found.append((rank(d['name']), d['udid'], d['name'], runtime))
for rk, udid, name, runtime in found:
    print('candidate:', runtime, name, rk, file=sys.stderr)
if found:
    print(max(found, key=lambda f: f[0])[1])
"
}

# Creates the best phone-shaped device the image has a device type for, on the newest iOS runtime
# that accepts it, and prints its udid. Every attempt and its answer go to the log.
sim_create_phone() {
  local pairs udid
  pairs=$(TYPES_JSON=$(xcrun simctl list devicetypes -j) RUNTIMES_JSON=$(xcrun simctl list runtimes available -j) \
    python3 -c "
import json, os
$PHONE_RANK_PY
types = json.loads(os.environ['TYPES_JSON'])['devicetypes']
runtimes = json.loads(os.environ['RUNTIMES_JSON'])['runtimes']
phones = sorted((t for t in types if rank(t['name'])[0] > 0), key=lambda t: rank(t['name']), reverse=True)
ios = sorted((r for r in runtimes if r.get('isAvailable', True) and r.get('platform', 'iOS') == 'iOS'),
             key=lambda r: r.get('version', ''), reverse=True)
for t in phones:
    for r in ios:
        print(t['identifier'], r['identifier'], t['name'])
") || return 1
  while read -r type runtime name; do
    [ -n "$type" ] || continue
    echo "create: $name on $runtime" >&2
    if udid=$(xcrun simctl create "PAI sweep $SIM_FAMILY" "$type" "$runtime") && [ -n "$udid" ]; then
      echo "created: $name ($udid)" >&2
      echo "$udid"
      return 0
    fi
  done <<< "$pairs"
  return 1
}

# `simctl io screenshot` refuses a device with more than one display (a foldable's two panels) and
# lists them as `--display=<id>  <name> (<role>) <w>x<h>`. Photograph the one marked `(primary)`;
# a device with a single display needs no flag, so the plain call comes first. The simulator's
# own listing goes to the log so the chosen display can be checked against it.
sim_screenshot() {
  local udid=$1 file=$2 out display
  out=$(xcrun simctl io "$udid" screenshot "$file" 2>&1) && return 0
  display=$(printf '%s\n' "$out" | sed -n 's/^ *--display=\([0-9][0-9]*\)  *.*(primary) [0-9x]*$/\1/p' | head -1)
  if [ -z "$display" ]; then
    printf '%s\n' "$out" >&2
    return 1
  fi
  echo "screenshot: $udid has several displays, using --display=$display" >&2
  xcrun simctl io "$udid" screenshot --display="$display" "$file" > /dev/null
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

# Turns the device to `landscape` or `portrait` and answers once the app on screen has that shape.
# `simctl` cannot turn a device and an iPad app in a window may not turn itself, so a UI test does
# it (`Tooling/sim/turn`).
sim_turn() {
  local udid=$1 want=$2 test log=artifacts/turn-$2.log attempt
  case $want in landscape) test=testLandscape ;; *) test=testPortrait ;; esac
  _sim_is_turned() {
    curl -sS --max-time 3 "$BRIDGE/window" 2> /dev/null \
      | python3 -c "import json,sys; sys.exit(0 if json.load(sys.stdin)['landscape'] == ('$want' == 'landscape') else 1)" 2> /dev/null
  }
  xcodebuild test -project "$SIM_DIR/turn/Turn.xcodeproj" -scheme Turn -destination "id=$udid" \
    -derivedDataPath build/turn -only-testing:"Turn/TurnTests/$test" > "$log" 2>&1 \
    || { echo "::error::the UI test that turns the device failed, see turn-$want.log" >&2; tail -25 "$log" >&2; }
  # The test runner is in front now; the app takes the device's shape as it opens.
  xcrun simctl terminate "$udid" "$BUNDLE" > /dev/null 2>&1 || true
  xcrun simctl launch "$udid" "$BUNDLE" -PaiFixtureMode > /dev/null
  for attempt in $(seq 1 15); do sleep 1; _sim_is_turned && return 0; done
  echo "::error::the window is not $want: $(curl -sS --max-time 3 "$BRIDGE/window" | tr -d '\n')" >&2
  return 1
}

# One UI test of the `Turn` project against the installed app, or a class of them, as often as asked; its
# pictures land in `artifacts/`. Every failed assertion is an error of its own in the log.
sim_uitest() {
  local udid=$1 test=$2 log=artifacts/uitest-${2//\//-}.log
  TEST_RUNNER_PAI_SHOTS="$PWD/artifacts" xcodebuild test -project "$SIM_DIR/turn/Turn.xcodeproj" -scheme Turn \
    -destination "id=$udid" -derivedDataPath build/turn -only-testing:"Turn/$test" \
    ${3:+-test-iterations "$3"} > "$log" 2>&1 \
    || { echo "::error::UI test $test failed, see $(basename "$log")" >&2
      grep -E "error: -\[" "$log" | sed 's/^.*error: /::error::/' >&2
      tail -40 "$log" >&2; return 1; }
}

sim_find_app() {
  find "$1/Build/Products" -name '*.app' -maxdepth 3 | head -1
}
