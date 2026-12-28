#!/usr/bin/env bash
# Launch the app once per screen in fixture mode, photograph it, and check what only the running
# app can answer. Every screen is attempted even after one fails, and the script fails once at the
# end: a run that stops at the second screen has spent the minutes and answered the fewest
# questions it could have.
#
# Fixture mode, the launch-argument router and the debug bridge are all `#if DEBUG`, so a Release
# build has none of this. The first launch (no route, the root session list) also asks the bridge
# for `/screens`, so a screen becomes photographable the moment its `Route` case exists.
#
# Environment:
#   SIM_UDID  the booted simulator
#   ONLY      comma-separated sections and route names to run; empty runs everything, `none` only
#             the root screen. `routes` selects every route screen. A name matching nothing fails.
#             On an iPad, empty runs the iPad's own sections.
#   SIM_FAMILY  `iphone` (default) or `ipad`: which device the udid is
#   PROBE     a script sourced after the sections; `screenshot`, `want`, $udid and $bundle are in scope
set -o pipefail
# shellcheck source=lib.sh
. "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

SECTIONS="none routes measure note-bench auth-rejected fullscreen-image fullscreen-pdf secret-prompt compact-chip person-settings playback playback-voice
transcript-views transcript-switch transcript-steps steps-pressed list-pressed today-pressed turning new-session-landing notes-filtering notifications-filter scheduler-task-push settings-notes-cache
note-uncached-online notes-offline jump-landing deep-link-landing warm-jump clamped-landing note-refused
watch-keys alarm-facts alarm-sheet weather-states location-settings location-launch watch-key-create watch-key-revoke-ask watch-key-revoke
camera-import-result me-screens session-filters sessions-waiting todo-page new-session-usage usage-guest guest-ultrafast feedback quick-actions apps settings-owner settings-guest sleep-mode
reminders-feed reminders-scheduler me-where todos-screens report-bar goes-along start-root start-home session-actions app-switch arrival-banner
encryption trainer kinds"
# The iPad's sections, and what a run on one does when it is asked for nothing else. A phone runs
# none of them.
IPAD_SECTIONS="ipad-start ipad-landscape ipad-portrait ipad-narrow ipad-sheets"

mkdir -p artifacts
udid="${SIM_UDID:?SIM_UDID is required}"
# Which device the pictures come from: its display size decides every layout in them.
xcrun simctl list devices available | grep "$udid" || true
bundle=$BUNDLE
ONLY=${ONLY:-}
if [ "$SIM_FAMILY" = ipad ]; then
  SECTIONS="$SECTIONS $IPAD_SECTIONS"
  [ -n "$ONLY" ] || ONLY=$(echo $IPAD_SECTIONS | tr ' ' ',')
fi
fail=0

# True when nothing was selected, or any of the given names was.
want() {
  [ -z "$ONLY" ] && return 0
  local name
  for name in "$@"; do
    case ",$ONLY," in *",$name,"*) return 0 ;; esac
  done
  return 1
}


chrome_assert() {
  curl -sS --max-time 5 "http://127.0.0.1:8765/screen/scroll-views" -o "artifacts/scroll-views-$1.json" || true
  python3 - "artifacts/scroll-views-$1.json" <<'PY' || { echo "::error::$1: a scroll view besides the list, see scroll-views-$1.json"; fail=1; }
import json, sys
views = json.load(open(sys.argv[1]))["views"]
print(views)
sys.exit(0 if views and all(v["height"] > 300 for v in views) else 1)
PY
}

screenshot() {
  name="$1"; shift
  shot_start=$SECONDS
  xcrun simctl launch "$udid" "$bundle" -PaiFixtureMode "$@" > /dev/null
  ok=0
  for attempt in $(seq 1 10); do
    if curl -sS --max-time 3 "http://127.0.0.1:8765/health" -o "artifacts/health-$name.json"; then
      # Why the app is on whatever screen it is on. A gate that never opens renders a
      # real screen, passes every check and satisfies the size floor — so without this
      # a wrong screen is indistinguishable from the right one.
      curl -sS --max-time 3 "http://127.0.0.1:8765/fixture" -o "artifacts/fixture-$name.json" || true
      # The route the running app was launched with must be the one asked for: a launch onto an
      # app that was still running ignores its arguments and photographs whatever was on screen.
      want_route=""
      prev=""
      for arg in "$@"; do
        [ "$prev" = "-PaiFixtureRoute" ] && want_route=$arg
        prev=$arg
      done
      if [ -n "$want_route" ]; then
        got_route=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1])).get('requestedRoute',''))" \
          "artifacts/fixture-$name.json" 2>/dev/null || echo "")
        if [ "$got_route" != "$want_route" ]; then
          echo "::error::$name: launched for route '$want_route' but the app reports '$got_route' — a previous instance was still running"
          fail=1
        fi
      fi
      ok=1
      break
    fi
    sleep 2
  done
  if [ "$ok" -ne 1 ]; then
    echo "::warning::$name: debug bridge never answered"
    fail=1
  fi
  # 🚨 The bridge starts listening in `PAIApp.init()`, BEFORE the first frame is drawn —
  # so "/health answered" proves the process is alive and proves nothing about the
  # screen. Without this settle the screenshot is a race the app usually wins and
  # occasionally loses, producing a black PNG that is indistinguishable from a genuinely
  # broken screen and costs an investigation to dismiss.
  sleep 6
  sim_screenshot "$udid" "artifacts/screen-$name.png"
  # Asked of every screen rather than of one guessed to be a transcript: the endpoint
  # answers with an empty list anywhere else, and the evaluation below takes whichever
  # report actually has rows in it. Guessing which screenshot leaves a transcript on top
  # is how this check came to run against no rows at all and report a warning nobody
  # would have read as "it proved nothing".
  curl -sS --max-time 10 "http://127.0.0.1:8765/transcript/row-agreement" \
    -o "artifacts/rowagree-$name.json" || true
  # A screen caught before its first frame is a black PNG that still compresses to tens
  # of kilobytes, so the size floor below cannot see it — and it is indistinguishable
  # from a screen that genuinely renders nothing, which would otherwise cost another
  # whole run to tell apart. One retake settles it: a real blank screen is blank twice.
  if [ "$(stat -f %z "artifacts/screen-$name.png")" -le 100000 ]; then
    sleep 5
    sim_screenshot "$udid" "artifacts/screen-$name.png"
  fi
  # Read AFTER the screenshot, not with the health probe: the bridge answers the moment
  # it is listening, which is before the screen has fetched, measured or drawn anything
  # worth logging. This is what distinguishes "nothing arrived" from "nothing measured"
  # from "nothing drawn" — three causes a picture cannot tell apart.
  curl -sS --max-time 3 "http://127.0.0.1:8765/logs?level=info&limit=200" \
    -o "artifacts/logs-$name.json" || true
  # Behind the sign-in gate every route is the sign-in screen, whatever it was asked for; only
  # the run that asks for a refused sign-in expects that.
  case " $* " in
    *" -PaiFixtureAuthState "*) ;;
    *)
      gate=$(curl -sS --max-time 5 "http://127.0.0.1:8765/fixture" \
        | python3 -c "import json,sys; print(json.load(sys.stdin).get('gate',''))" 2> /dev/null || echo "")
      if [ "$gate" != "ready" ]; then
        echo "::error::$name: the app is behind its sign-in gate ('$gate'), not on the screen asked for"
        fail=1
      fi
      ;;
  esac
  bytes=$(stat -f %z "artifacts/screen-$name.png")
  echo "$name: ${bytes} bytes, $((SECONDS - shot_start))s"
  # A wholly blank screen still produces a valid PNG, just a small one — the one thing
  # every other check here can pass while the screen renders nothing.
  #
  # 🚨 It catches only a screen that is blank ALL OVER. A screen that draws its
  # navigation bar and composer but none of its content is several times this size and
  # sails past — which has happened. The size floor is the cheap half; `logs-<name>.json`
  # above is the half that actually distinguishes an empty screen from a full one.
  if [ "$bytes" -le 20000 ]; then
    echo "::warning::$name: screenshot suspiciously small — the screen may be blank"
    fail=1
  fi
}

# Asserts on what the screen on display reported about itself (`fixtureFact`), read after the
# screenshot has settled. A screen can render, pass every size check and still be the wrong one.
fact_assert() {
  local name=$1 key=$2 want=$3 got
  got=$(curl -sS --max-time 5 "http://127.0.0.1:8765/fixture" \
    | python3 -c "import json,sys; print(json.load(sys.stdin).get(sys.argv[1], ''))" "$key" 2>/dev/null || echo "")
  if [ "$got" != "$want" ]; then
    echo "::error::$name: expected $key='$want' but the app reports '$got'"
    fail=1
  else
    echo "$name: $key=$got"
  fi
}

screenshot root
curl -sS --max-time 5 "http://127.0.0.1:8765/screens" -o artifacts/screens.json \
  || echo '{"screens":[]}' > artifacts/screens.json
names=$(python3 -c "import json; print('\n'.join(json.load(open('artifacts/screens.json'))['screens']))")

# `simctl launch` on a running app does nothing, launch arguments included: without this the first
# screenshot after the root one photographs the root screen again, labelled with its own route.
xcrun simctl terminate "$udid" "$bundle" || true

# A selection that matches nothing would pass by doing nothing.
for item in $(echo "$ONLY" | tr ',' ' '); do
  case " $(echo "$SECTIONS $names" | tr '\n' ' ') " in
    *" $item "*) ;;
    *) echo "::error::--only: '$item' is neither a section nor a screen"; exit 1 ;;
  esac
done

if want measure; then
  # Does the measured row height agree with what the view actually draws? Nothing checked
  # that until a nested list proved it false — the transcript lays out from analytic
  # heights and never asks a cell its size, so a disagreement is invisible to every other
  # check here and shows up as the reader being dragged around. Nested lists and a quote
  # are the shapes that were wrong; keep an easy case first so a failure is legible.
  printf 'Plain paragraph.\n' > /tmp/m1.md
  printf -- '- one\n- two\n  - nested a\n  - nested b\n    - deeper\n' > /tmp/m2.md
  printf -- '> quoted\n>\n> - a list inside a quote\n>   - and deeper\n' > /tmp/m3.md
  for m in 1 2 3; do
    curl -sS --max-time 5 --data-binary "@/tmp/m$m.md" \
      "http://127.0.0.1:8765/markdown/measure?width=360" \
      -o "artifacts/measure-$m.json" || true
  done

  # The Thinking card's block wraps through TextKit when measured and through SwiftUI `Text`
  # when drawn, and nothing else compares the two. A plain paragraph, a long unbroken
  # token and a run of short words are the shapes where the two wrap differently; a
  # non-zero `delta` in these reports is a Thinking card clipping or leaving a gap.
  python3 -c "
open('/tmp/t1.txt', 'w').write(
    'Thinking through the plan step by step, weighing each option against the others. ' * 40)
open('/tmp/t2.txt', 'w').write(
    'before ' + '/very/long/path/with/no/break/opportunities/' * 12 + ' after ' + 'x' * 300)
open('/tmp/t3.txt', 'w').write(' '.join('w%d' % i for i in range(600)))
"
  for t in 1 2 3; do
    curl -sS --max-time 5 --data-binary "@/tmp/t$t.txt" \
      "http://127.0.0.1:8765/markdown/measure?width=360&block=preformatted" \
      -o "artifacts/measure-thinking-$t.json" || true
  done
fi

if want note-bench; then
  # What a keystroke costs in the open editor on a note the size of the largest real ones, and
  # whether its heights hold still, with the line numbers off and on. Nothing else runs beside it:
  # a sampler pauses the app it measures.
  bench() {
    local name=$1 query=$2
    xcrun simctl terminate "$udid" "$bundle" || true
    screenshot "note-bench-$name" -PaiFixtureRoute noteLarge
    curl -sS --max-time 90 -X POST "http://127.0.0.1:8765/notes/editor-bench?keys=60&$query" \
      -o "artifacts/note-editor-bench-$name.json" || true
    cat "artifacts/note-editor-bench-$name.json" || true
    echo
    sim_screenshot "$udid" "artifacts/screen-note-bench-$name-after.png" || true
    xcrun simctl terminate "$udid" "$bundle" || true
  }
  bench plain lineNumbers=0
  bench line-numbers lineNumbers=1
fi

if want auth-rejected; then
  # The sign-in card, in its rejected state, over a screen with its own list content —
  # reproduces the shape of the bug report (the card drawn see-through over the
  # notification list beneath it) rather than only the ordinary session list, which has
  # no list content directly under the card to prove is or isn't bleeding through.
  screenshot auth-rejected -PaiFixtureRoute notifications -PaiFixtureAuthState rejected
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want fullscreen-image; then
  # `FilePreviewViewer` is a `.fullScreenCover(item:)`, reachable by no `Route` — the
  # session screen fetches the fixture attachment directly and presents it under this flag
  # (`SessionDetailView`'s own `.task`), rather than through a message row's attachment
  # chip, which the fixture corpus deliberately places outside the default tail window.
  screenshot fullscreen-image -PaiFixtureRoute session -PaiFixtureOpenImage
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want fullscreen-pdf; then
  # The same cover on a generated two-page PDF: `PDFPreviewView` and its scroll tracking
  # are drawn by nothing else.
  screenshot fullscreen-pdf -PaiFixtureRoute session -PaiFixtureOpenPdf
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want secret-prompt; then
  # The grant sheet a session pops up by itself when it needs a gated secret — the same
  # sheet the composer's plus menu opens manually, auto-presented on opening a session
  # that is carrying one. Nothing in fixture mode has a live conversation to raise a real
  # prompt, so `-PaiFixtureSecretPrompt` hands the session list one instead.
  screenshot secret-prompt -PaiFixtureRoute session -PaiFixtureSecretPrompt
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want compact-chip; then
  # A draft that starts with `/compact` gets its own chip in the composer's chip row.
  screenshot compact-chip -PaiFixtureRoute session -PaiFixtureDraftText "/compact keep the migration plan"
  fact_assert compact-chip composerDraft "/compact keep the migration plan"
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want session-filters; then
  # The session list with "Hide closed sessions" and the second machine set: the chips they leave
  # behind are the photographed state (a menu opens only on a tap). The rows must shrink against
  # the unfiltered list, and the facts name the filters the list reports.
  screenshot session-filters-none
  fact_assert session-filters-none sessionListFilters "manual hideClosed=false machine=-"
  rows_all=$(curl -sS --max-time 5 "http://127.0.0.1:8765/fixture" \
    | python3 -c "import json,sys; print(json.load(sys.stdin).get('sessionListRows',''))" 2>/dev/null || echo "")
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot session-filters-hide-closed -PaiFixtureSessionFilters hideClosed
  fact_assert session-filters-hide-closed sessionListFilters "manual hideClosed=true machine=-"
  rows_hidden=$(curl -sS --max-time 5 "http://127.0.0.1:8765/fixture" \
    | python3 -c "import json,sys; print(json.load(sys.stdin).get('sessionListRows',''))" 2>/dev/null || echo "")
  echo "session-filters: ${rows_all} rows unfiltered, ${rows_hidden} with closed hidden"
  if ! [ "${rows_all:-0}" -gt "${rows_hidden:-0}" ] || ! [ "${rows_hidden:-0}" -gt 0 ]; then
    echo "::error::session-filters: hiding closed sessions left ${rows_hidden} of ${rows_all} rows"
    fail=1
  fi
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot session-filters-both -PaiFixtureSessionFilters both
  fact_assert session-filters-both sessionListFilters "manual hideClosed=true machine=laptop"
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want sessions-waiting; then
  # The waiting chip off and on. The corpus holds four conversations waiting on the reader (a
  # fifth blocked row shows an error, not a wait), so the chip reads "4 waiting on you"; the
  # fact names the count the server's header carried, whether the filter is on, and how many rows
  # the filter's own list holds — the ordinary list underneath keeps its own rows either way.
  screenshot sessions-waiting-off
  fact_assert sessions-waiting-off sessionListWaiting "4 only=false rows=4"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot sessions-waiting-on -PaiFixtureSessionsWaiting
  fact_assert sessions-waiting-on sessionListWaiting "4 only=true rows=4"
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want todo-page; then
  # The todo's own page in its three states: every field set (at the largest text size, where
  # the labels must stay inside the block, and at the ordinary size), none set, and one
  # read-only. The facts name the block's one-source answer — the fields that hold a value, the
  # chips drawn for them, and whether the todo may be edited — so a field can never stand in
  # both rows or in neither. The read-only todo lives in a list the caller may only read.
  xcrun simctl spawn "$udid" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true || true
  xcrun simctl ui "$udid" content_size accessibility-extra-extra-extra-large
  screenshot todo-page-all-fields -PaiFixtureRoute todosList -PaiFixtureTodosOpenRef T-90
  fact_assert todo-page-all-fields todosSheet "T-90"
  fact_assert todo-page-all-fields todosSheetFields "set=deadline,desk,horizon,tags,when chips=7 canEdit=true"
  xcrun simctl terminate "$udid" "$bundle" || true
  xcrun simctl ui "$udid" content_size large
  screenshot todo-page-all-fields-ordinary -PaiFixtureRoute todosList -PaiFixtureTodosOpenRef T-90
  fact_assert todo-page-all-fields-ordinary todosSheet "T-90"
  fact_assert todo-page-all-fields-ordinary todosSheetFields "set=deadline,desk,horizon,tags,when chips=7 canEdit=true"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot todo-page-no-fields -PaiFixtureRoute todosList -PaiFixtureTodosOpenRef T-91
  fact_assert todo-page-no-fields todosSheet "T-91"
  fact_assert todo-page-no-fields todosSheetFields "set= chips=0 canEdit=true"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot todo-page-read-only -PaiFixtureRoute todosList -PaiFixtureTodosOpenRef T-92
  fact_assert todo-page-read-only todosSheet "T-92"
  fact_assert todo-page-read-only todosSheetFields "set=horizon chips=1 canEdit=false"
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want quick-actions; then
  # The standard grid (five rows of three), the More list behind its tile, the grid pushed past
  # fifteen tiles by three example shortcuts (top, then scrolled to its end), the Actions Library
  # opened by the fixture flag (top, then scrolled to Hidden), and the add-shortcut sheet over it.
  grid="selfReport,me,more,computer,home,ultrafast,homeCall,ultrafastCamera,findNote,newNote,ultrafastCall,notes,alarm,weather,todos"
  more="fastSession,fastCall,canteen,scheduler,decisions,usage,cameraImport,newTodo,searchTodos,todosSwitcher,todosDesk,pauseNotifications"
  screenshot quick-actions-grid -PaiFixtureRoute quickActions
  fact_assert quick-actions-grid quickActionsGrid "$grid"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot quick-actions-more -PaiFixtureRoute quickActions -PaiFixtureQuickMore
  fact_assert quick-actions-more quickMoreList "$more"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot quick-actions-overflow -PaiFixtureRoute quickActions -PaiFixtureQuickShortcuts
  fact_assert quick-actions-overflow quickActionsGrid "$grid,shortcut,shortcut,shortcut"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot quick-actions-overflow-scrolled -PaiFixtureRoute quickActions -PaiFixtureQuickShortcuts -PaiFixtureScrollTo quickGridEnd
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot quick-actions-library -PaiFixtureRoute quickActions -PaiFixtureQuickEdit library
  fact_assert quick-actions-library quickActionsLibrary "grid:$grid|more:$more|hidden:"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot quick-actions-library-end -PaiFixtureRoute quickActions -PaiFixtureQuickEdit library -PaiFixtureQuickShortcuts -PaiFixtureScrollTo quickLibraryEnd
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot quick-actions-add-shortcut -PaiFixtureRoute quickActions -PaiFixtureQuickEdit addShortcut
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want new-session-usage; then
  # The new-session screen shows the plan usage an open session shows, before anything is sent.
  screenshot new-session-usage -PaiFixtureRoute createSession
  fact_assert new-session-usage planUsageBadge shown
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want person-settings; then
  # The page that holds the person's mail switch, read from the registry.
  screenshot person-settings -PaiFixtureRoute settings -PaiFixtureSettingsCategory notifications
  fact_assert person-settings settingsCategory notifications
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want watch-keys; then
  # The watch keys list in Settings, below the fold.
  screenshot watch-keys -PaiFixtureRoute settings -PaiFixtureSettingsCategory devices -PaiFixtureScrollTo watchKeys
  xcrun simctl terminate "$udid" "$bundle" || true
fi

# The watch-key probes press what a finger would, through `-PaiFixtureWatchKeys`, and are read
# after the settle in `screenshot` (the probe acts two seconds after the screen is up).
if want watch-key-create; then
  # Creating a key: the one-time key sheet must still be showing after the list reload.
  screenshot watch-key-create -PaiFixtureRoute settings -PaiFixtureSettingsCategory devices -PaiFixtureScrollTo watchKeys -PaiFixtureWatchKeys create
  fact_assert watch-key-create watchKeyProbe create:done
  fact_assert watch-key-create watchKeySheet shown
  fact_assert watch-key-create watchKeyCount 3
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want watch-key-revoke-ask; then
  # Revoke swiped on the first key: the confirmation must be on screen (read the picture).
  screenshot watch-key-revoke-ask -PaiFixtureRoute settings -PaiFixtureSettingsCategory devices -PaiFixtureScrollTo watchKeys -PaiFixtureWatchKeys revoke-ask
  fact_assert watch-key-revoke-ask watchKeyProbe revoke-ask:done
  fact_assert watch-key-revoke-ask watchKeyRevokeAsked k1
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want watch-key-revoke; then
  # Revoke confirmed: the list is read again without the key.
  screenshot watch-key-revoke -PaiFixtureRoute settings -PaiFixtureSettingsCategory devices -PaiFixtureScrollTo watchKeys -PaiFixtureWatchKeys revoke
  fact_assert watch-key-revoke watchKeyProbe revoke:done
  fact_assert watch-key-revoke watchKeyCount 1
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want alarm-facts; then
  # The Alarm screen read the fixture list: two armed.
  screenshot alarm-facts -PaiFixtureRoute alarm
  fact_assert alarm-facts alarmArmed 2
  # The blank row's height is the room under the rows; it is printed, not asserted, because it
  # depends on the device.
  echo "alarm-facts: alarmBlank=$(curl -sS --max-time 5 http://127.0.0.1:8765/fixture \
    | python3 -c "import json,sys; print(json.load(sys.stdin).get('alarmBlank', ''))" 2>/dev/null)"
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want alarm-sheet; then
  # The new-alarm sheet in both entry modes (read both pictures: the wheels, the toggle in the
  # title bar, Save disabled at 0:00:00).
  screenshot alarm-sheet-time -PaiFixtureRoute alarm -PaiFixtureAlarmSheet time
  fact_assert alarm-sheet-time alarmSheetMode time
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot alarm-sheet-in -PaiFixtureRoute alarm -PaiFixtureAlarmSheet in
  fact_assert alarm-sheet-in alarmSheetMode relative
  xcrun simctl terminate "$udid" "$bundle" || true
fi

# The Trainer app: the session screen, for the session the server says the app shows.
if want trainer; then
  screenshot trainer -PaiFixtureRoute trainer
  fact_assert trainer trainerSession 305df4d3-1554-4fc3-be04-39a354a9e619
  fact_assert trainer composer drivable
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want weather-states; then
  # Every state the two rows can be in, each photographed and asserted on its verdicts.
  weather_state() {
    state=$1 now=$2 later=$3
    screenshot "weather-$state" -PaiFixtureRoute weather -PaiFixtureWeather "$state"
    fact_assert "weather-$state" weatherNowVerdict "$now"
    fact_assert "weather-$state" weatherLaterVerdict "$later"
    xcrun simctl terminate "$udid" "$bundle" || true
  }
  weather_state showersApproaching rain maybe
  weather_state rainingNow rain maybe
  weather_state dry dry dry
  weather_state noLocation unknown unknown
  weather_state sourceUnavailable unknown unknown
  weather_state forecastOnly unlikely rain
fi

if want me-screens; then
  # The three Me views, the composer over a seeded draft, and the states with less data. A Today
  # screenshot shows its top; `-PaiFixtureScrollTo` brings the tasks card, the plan and the diary
  # rows below the fold into view, and the day detail sits under the grid.
  me_screen() {
    name=$1 tab=$2 facts=$3
    shift 3
    screenshot "me-$name" -PaiFixtureRoute me -PaiFixtureMeTab "$tab" "$@"
    fact_assert "me-$name" meTab "$tab"
    for fact in $facts; do fact_assert "me-$name" "${fact%%=*}" "${fact#*=}"; done
    xcrun simctl terminate "$udid" "$bundle" || true
  }
  today_order=ribbon,body,write,review,tasks,plan,diary,pai,notes
  me_screen today today "meOverviewDays=14 meTodaySections=$today_order meTasksOpen=6"
  me_screen today-tasks today "meTasksOpen=6" -PaiFixtureScrollTo meTasks
  me_screen today-plan today "meTodaySections=$today_order" -PaiFixtureScrollTo mePlan
  me_screen today-diary today "meOverviewDays=14" -PaiFixtureScrollTo meDiary
  me_screen tasks-down today "meTasksOpen=6" -PaiFixtureMe tasksDown -PaiFixtureScrollTo meTasks
  me_screen days days "meOverviewDays=14"
  me_screen days-detail days "meOverviewDays=14" -PaiFixtureScrollTo meDayDetail
  me_screen days-past days "meOverviewDays=14" -PaiFixtureMeDay 2 -PaiFixtureScrollTo meDayDetail
  me_screen diary diary "meDiaryRows=7"
  me_screen no-garmin today "meOverviewDays=14 meTodaySections=$today_order" -PaiFixtureMe noGarmin
  me_screen no-garmin-days days "" -PaiFixtureMe noGarmin
  me_screen empty-diary diary "meDiaryRows=0" -PaiFixtureMe empty
  # Last: it leaves the seeded draft on the simulator, which the screens above must not show.
  me_screen composer today "" -PaiFixtureMeComposer
fi

if want camera-import-result; then
  # A whole run over the fixture camera folder and library, finished: three added, one imported
  # before, the video proxy skipped, one file the library refused.
  screenshot camera-import-result -PaiFixtureRoute cameraImport -PaiFixtureCameraImport
  fact_assert camera-import-result cameraImport "finished imported=3 already=1 ignored=1 failed=1"
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want location-settings; then
  # The Location section in Settings, below the fold.
  screenshot location-settings -PaiFixtureRoute settings -PaiFixtureSettingsCategory location -PaiFixtureScrollTo location
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want location-launch; then
  # A launch in the state a phone recording history relaunches in: Always access, significant
  # changes and place monitoring persisted on. The app must still answer well after launch; what
  # the bridge reports about the geofences is printed, not asserted, because the fixture's settings
  # decide whether this iPhone records at all. A simulator has no real geofencing, so this proves
  # the launch path runs to completion, not that a crossing arrives.
  xcrun simctl terminate "$udid" "$bundle" || true
  xcrun simctl privacy "$udid" grant location-always "$bundle" || true
  xcrun simctl location "$udid" set 37.3349,-122.0090 || true
  xcrun simctl spawn "$udid" defaults write "$bundle" locationMonitoring -bool YES
  xcrun simctl spawn "$udid" defaults write "$bundle" locationKeepsHistory -bool YES
  screenshot location-launch
  sleep 10
  if curl -sS --max-time 5 "http://127.0.0.1:8765/location" -o artifacts/location-launch.json; then
    cat artifacts/location-launch.json
    echo
  else
    echo "::error::location-launch: the app stopped answering after a launch with place monitoring on"
    fail=1
  fi
  curl -sS --max-time 5 "http://127.0.0.1:8765/crash" -o artifacts/location-launch-crash.json || true
  xcrun simctl terminate "$udid" "$bundle" || true
  xcrun simctl spawn "$udid" defaults delete "$bundle" locationKeepsHistory || true
  xcrun simctl spawn "$udid" defaults delete "$bundle" locationMonitoring || true
  xcrun simctl privacy "$udid" reset location "$bundle" || true
fi

if want playback; then
  # The player: the session's Listen chips (the plain session shot), the mini bar with playback on
  # and nothing playing, with a reply in hand, with a refusal, and the full view.
  screenshot playback-on -PaiFixtureRoute session -PaiFixturePlayback on
  fact_assert playback-on playbackBar idle
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot playback-paused -PaiFixtureRoute session -PaiFixturePlayback paused
  fact_assert playback-paused playbackBar paused
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot playback-error -PaiFixtureRoute session -PaiFixturePlayback error
  fact_assert playback-error playbackBar error
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot playback-sheet -PaiFixtureRoute session -PaiFixturePlayback sheet
  fact_assert playback-sheet playbackSheet "Both halves are done."
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want playback-voice; then
  # Settings' playback voices: the person's own voice picked from the account's list (the default
  # reads while they have picked none), the Try button and the speed row.
  screenshot playback-voice -PaiFixtureRoute settings -PaiFixtureSettingsCategory voices -PaiFixtureScrollTo playbackVoice
  fact_assert playback-voice playbackVoice "Default (Wavenet H (de-DE))"
  xcrun simctl terminate "$udid" "$bundle" || true
fi

# Asks the bridge about the two views of the transcript, and judges its answer.
views() {
  local name=$1 query=$2
  curl -sS --max-time 70 -X POST "http://127.0.0.1:8765/transcript/views?$query" -o "artifacts/views-$name.json" \
    || { echo "::error::transcript views: $name did not answer"; fail=1; }
}
views_assert() {
  local name=$1 what=$2 check=$3
  python3 - "artifacts/views-$name.json" "$check" <<'PY' || { echo "::error::transcript views: $name, $what"; fail=1; }
import json, sys
s = json.load(open(sys.argv[1]))
print(sys.argv[1], json.dumps(s)[:1500])
def moved(rows, key):
  return max(abs(r[key]) for r in rows if r.get(key) is not None)
sys.exit(0 if eval(sys.argv[2]) else 1)
PY
}

# The setting is the app's own and outlives the launch, so a section that switches it for real, or a test that
# stopped half way, would leave every later section in the other view. `defaults` cannot reach it: the app keeps
# it in its container.
back_to_the_full_view() {
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot full-view-again -PaiFixtureRoute session
  views full-view-again "do=setting&to=everything"
  views_assert full-view-again "the setting is off again" "s['view'] == 'everything'"
  xcrun simctl terminate "$udid" "$bundle" || true
}

if want transcript-views; then
  # The conversation view (the talk, with the work between folded into lines) and the full one, on a
  # session as long as a full working day: do lines and bubbles with a microphone draw as tall as
  # measured, does the message being read stay where it is across a change of view, and does nothing
  # freeze or move while history is read back and messages arrive.
  row_agreement() {
    curl -sS --max-time 60 "http://127.0.0.1:8765/transcript/row-agreement?limit=400" -o "artifacts/views-$1.json" || true
    views_assert "$1" "every row draws as tall as measured" "len(s) > 10 and $2"
  }
  view_logs() {
    curl -sS --max-time 10 "http://127.0.0.1:8765/logs?level=info&limit=400" -o "artifacts/logs-views-$1.json" || true
  }
  day="-PaiFixtureRoute session -PaiFixtureTranscript workday"
  cells_current="len(s) > 3 and any(c['kind'] == 'line' for c in s) and all(c['isCurrent'] and abs(c['fittedHeight'] - c['cellHeight']) <= 1.5 for c in s)"

  xcrun simctl spawn "$udid" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true || true
  xcrun simctl ui "$udid" appearance light || true
  screenshot transcript-day $day
  row_agreement full-rows "moved(s, 'delta') <= 1"
  views bubbles do=bubbles
  views_assert bubbles "bubbles draw as tall as measured" "all(b['disagreeing'] == 0 for b in s)"
  views full "do=there-and-back&count=8"
  views_assert full "the message read stays" "len(s) == 9 and moved(s[:-1], 'keptMoved') <= 1"
  views_assert full "there and back is the same place" "moved(s[:-1], 'backMoved') <= 1"
  views_assert full "the end stays the end" "s[-1]['there']['isFollowing'] and s[-1]['back']['isFollowing']"
  views full-receive-end "do=receive&count=40"
  views_assert full-receive-end "following holds" "s['end']['isFollowing'] and abs(s['distanceFromEnd']) <= 13"
  views full-receive-middle "do=receive&count=40&at=middle"
  views_assert full-receive-middle "nothing moves" "s['worstShift'] <= 1"
  view_logs full
  xcrun simctl terminate "$udid" "$bundle" || true

  screenshot conversation-day $day -PaiFixtureConversationOnly
  row_agreement conversation-rows "moved(s, 'delta') <= 1"
  views conversation "do=there-and-back&count=8"
  views_assert conversation "the message read stays" "moved(s[:-1], 'keptMoved') <= 1"
  views_assert conversation "the end stays the end" "s[-1]['there']['isFollowing'] and s[-1]['back']['isFollowing']"
  views_assert conversation "there and back is the same place" "moved(s[:-1], 'backMoved') <= 1"
  views conversation-receive-end "do=receive&count=40"
  views_assert conversation-receive-end "following holds" "s['end']['isFollowing'] and abs(s['distanceFromEnd']) <= 13"
  views conversation-receive-middle "do=receive&count=40&at=middle"
  views_assert conversation-receive-middle "nothing moves" "s['worstShift'] <= 1"
  views_assert conversation-receive-middle "no cell whose row stayed as it was is drawn again" "s['cost']['redrawnAsTheyWere'] == 0 and s['cost']['redrawn'] <= 3"
  views conversation-cells do=cells
  views_assert conversation-cells "every cell shows its row" "$cells_current"
  # With the running turn thousands of steps long.
  views grow "do=grow&count=3000"
  views long-run-receive "do=receive&count=40&run=1"
  views_assert long-run-receive "only the running line is drawn again" "s['cost']['redrawn'] <= s['count']"
  views read-back do=read-back
  views_assert read-back "history is read to its start and nothing moves" \
    "s['end']['loadedMessages'] > 10000 and s['worstShift'] <= 1"
  sim_screenshot "$udid" artifacts/screen-conversation-day-start.png || true
  # Read back, the reader stands at the top while pages join: the first line and the first message change.
  views read-back-cells do=cells
  views_assert read-back-cells "every cell shows its row" "$cells_current"
  # A whole day is loaded now: the full view must not lay all of it out.
  views whole-day "do=there-and-back&count=8"
  views_assert whole-day "the full view gets a stretch" "all(r['there']['loadedMessages'] <= 1000 for r in s)"
  views_assert whole-day "the message read stays" "moved(s[:-1], 'keptMoved') <= 1"
  views_assert whole-day "there and back is the same place" "moved(s[:-1], 'backMoved') <= 1"
  views whole-day-receive "do=receive&count=40&at=middle"
  view_logs conversation
  xcrun simctl terminate "$udid" "$bundle" || true

  # The line in dark, at a large text size, on the ordinary corpus, and with a search stepping through
  # dictated words.
  xcrun simctl ui "$udid" appearance dark || true
  screenshot conversation-day-dark $day -PaiFixtureConversationOnly
  xcrun simctl terminate "$udid" "$bundle" || true
  xcrun simctl ui "$udid" appearance light || true
  screenshot conversation-search $day -PaiFixtureConversationOnly -PaiFixtureSearchText "paint, which"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot conversation-corpus -PaiFixtureRoute session -PaiFixtureConversationOnly
  xcrun simctl terminate "$udid" "$bundle" || true
  xcrun simctl ui "$udid" content_size extra-extra-extra-large
  screenshot conversation-day-xxxl $day -PaiFixtureConversationOnly
  xcrun simctl terminate "$udid" "$bundle" || true
  xcrun simctl ui "$udid" content_size accessibility-large
  screenshot conversation-day-large $day -PaiFixtureConversationOnly
  row_agreement conversation-rows-large "moved(s, 'delta') <= 1"
  views bubbles-large do=bubbles
  views_assert bubbles-large "bubbles draw as tall as measured" "all(b['disagreeing'] == 0 for b in s)"
  views lines do=lines
  xcrun simctl terminate "$udid" "$bundle" || true
  xcrun simctl ui "$udid" content_size large
fi

if want transcript-switch; then
  # The view changed the way the screen changes it, by the setting and by a look from the steps. On a wide
  # iPad the list takes another width with the look: does the message read, the row at the top and the end stay.
  day="-PaiFixtureRoute session -PaiFixtureTranscript workday"
  # The answers leave out what is missing, so a message is asked for with `get`.
  keeps="any(r.get('keptMessage') for r in s) and all(abs(r['keptMoved']) <= 1 for r in s)"
  returns="len(s) > 5 and all(abs(r['backMoved']) <= 1 for r in s)"
  end_holds="s[-1]['from']['isFollowing'] and s[-1]['back']['isFollowing'] and abs(s[-1]['endDistanceBack']) <= 13"
  end_there="s[-1]['there']['isFollowing'] and abs(s[-1]['endDistanceThere']) <= 13"
  xcrun simctl ui "$udid" appearance light || true
  xcrun simctl ui "$udid" content_size large || true
  if [ "$SIM_FAMILY" = ipad ]; then
    sim_turn "$udid" landscape || fail=1
    xcrun simctl terminate "$udid" "$bundle" || true
  fi
  screenshot switch-full $day
  for round in 1 2; do
    views "switch-full-$round" "do=switch&count=8"
    views_assert "switch-full-$round" "the message read stays" "$keeps"
    views_assert "switch-full-$round" "there and back is the same place" "$returns"
    views_assert "switch-full-$round" "the end stays the end" "$end_holds and $end_there"
  done

  views switch-setting "do=setting&to=conversation"
  views_assert switch-setting "the setting shows the conversation" "s['view'] == 'conversation'"
  sim_screenshot "$udid" artifacts/screen-switch-conversation.png || true
  for round in 1 2; do
    views "switch-conversation-$round" "do=switch&count=8"
    views_assert "switch-conversation-$round" "the message read stays" "$keeps"
    views_assert "switch-conversation-$round" "there and back is the same place" "$returns"
    views_assert "switch-conversation-$round" "the end stays the end" "$end_holds and $end_there"
    views "look-$round" "do=switch&count=6&look=1&scroll=1"
    views_assert "look-$round" "the way back leads to the same place" "$returns"
    views_assert "look-$round" "the way back leads to the end" "$end_holds"
  done
  if [ "$SIM_FAMILY" = ipad ]; then
    views_assert look-1 "the list takes another width" "all(abs(r['width'] - r['widthThere']) > 50 for r in s)"
  fi
  curl -sS --max-time 10 "http://127.0.0.1:8765/logs?level=info&limit=600" -o artifacts/logs-views-switch.json || true
  xcrun simctl terminate "$udid" "$bundle" || true
  # The same with a finger, by the row in the menu.
  sim_uitest "$udid" WorkStepsTests/testTheSwitchAndALook 5 || fail=1
  back_to_the_full_view
fi

if want transcript-steps; then
  # The steps of a line, over the conversation on a phone and beside it on a wide iPad: do they open
  # without moving the conversation, draw as tall as measured, follow a running turn into the next one,
  # and stay where they are read; does a run of thousands open at once; do a search, a link and a look at
  # the full view lead there and back.
  steps() {
    local name=$1 query=$2
    curl -sS --max-time 70 -X POST "http://127.0.0.1:8765/transcript/steps?$query" -o "artifacts/steps-$name.json" \
      || { echo "::error::transcript-steps: $name did not answer"; fail=1; }
  }
  steps_assert() {
    local name=$1 what=$2 check=$3
    python3 - "artifacts/steps-$name.json" "$check" <<'PY' || { echo "::error::transcript-steps: $name, $what"; fail=1; }
import json, sys
s = json.load(open(sys.argv[1]))
print(sys.argv[1], json.dumps(s)[:1500])
def still(reading):
    # Absent at the end of a conversation that took another width, which stays at its end.
    if "conversationMoved" not in reading: return reading["conversation"]["isFollowing"]
    return abs(reading["conversationMoved"]) <= 0.5
sys.exit(0 if eval(sys.argv[2]) else 1)
PY
  }
  shoot() { sim_screenshot "$udid" "artifacts/screen-steps-$1.png" || fail=1; }
  stop() { xcrun simctl terminate "$udid" "$bundle" || true; }
  day="-PaiFixtureRoute session -PaiFixtureTranscript workday -PaiFixtureConversationOnly"

  xcrun simctl ui "$udid" appearance light || true
  if [ "$SIM_FAMILY" = ipad ]; then sim_turn "$udid" landscape || fail=1; stop; fi
  screenshot steps-none $day

  steps older "do=press&line=1"
  steps_assert older "opens on its work and moves nothing" "s['isOpen'] and not s['isOnward'] and still(s)"
  shoot older
  steps older-rows do=rows
  steps_assert older-rows "every row draws as tall as measured" "len(s) > 10 and all(abs(r['delta']) <= 1 for r in s)"
  steps older-receive "do=receive&count=10"
  steps_assert older-receive "older work stays as it is" "s['worstShift'] <= 0.5 and not s['steps']['isOnward']"
  steps second "do=press&line=3"
  steps_assert second "another line takes its place" "s['isOpen'] and s['list']['topOffset'] >= 0"
  steps again "do=press&line=3"
  steps_assert again "a second press closes" "not s['isOpen'] and still(s)"

  steps running "do=press&line=0"
  steps_assert running "follows from its end" "s['isOnward'] and s['list']['isFollowing'] and abs(s['list']['distanceFromEnd']) <= 1 and still(s)"
  steps running-receive "do=receive&count=60"
  steps_assert running-receive "stays at the end" "s['steps']['list']['isFollowing'] and abs(s['steps']['list']['distanceFromEnd']) <= 1"
  shoot running
  steps next-turn "do=next-turn&count=14"
  steps_assert next-turn "goes on with the next turn" "s['steps']['isOnward'] and not s['steps']['isEnded'] and len(s['steps']['lines']) == 1 and s['steps']['list']['isFollowing']"
  steps next-turn-again "do=next-turn&count=14"
  steps_assert next-turn-again "goes on with the one after it" "len(s['steps']['lines']) == 1 and s['steps']['list']['isFollowing']"
  steps up "do=scroll&to=0.3"
  steps_assert up "a scroll lets go of the end" "not s['list']['isFollowing']"
  steps up-receive "do=receive&count=30"
  steps_assert up-receive "nothing moves while it grows" "s['worstShift'] <= 0.5"
  steps up-ended "do=next-turn&count=4"
  steps_assert up-ended "a finished turn stays with a reader who scrolled up" "s['worstShift'] <= 0.5 and s['steps']['isEnded'] and s['steps']['latestLine']"
  # What arrived meanwhile is laid out as the reader nears it: the first scroll ends where that begins, the
  # second at the end.
  steps to-end-near "do=scroll&to=1"
  steps_assert to-end-near "what is not laid out yet is no end" "not s['list']['isFollowing'] and s['latestLine']"
  steps to-end "do=scroll&to=1"
  steps_assert to-end "the end leads on to the running turn" "s['isOnward'] and not s['isEnded'] and s['list']['isFollowing']"
  steps waiting "do=turn&to=blocked"
  shoot waiting
  steps finished "do=turn&to=done"
  shoot finished
  steps in-place do=in-place
  steps_assert in-place "is a look at the full view" "s['isLooking'] and s['conversation']['view'] == 'everything'"
  shoot in-place
  steps back do=back
  python3 - <<'PY' || { echo "::error::transcript-steps: back, the conversation is not where it was"; fail=1; }
import json, sys
before, after = (json.load(open(f"artifacts/steps-{name}.json"))["conversation"] for name in ("finished", "back"))
sys.exit(0 if before["row"] == after["row"] and abs(before["offset"] - after["offset"]) <= 0.5 else 1)
PY
  steps_assert back "comes back to the conversation and the steps" "not s['isLooking'] and s['isOpen'] and s['conversation']['view'] == 'conversation'"
  steps closed do=close
  steps_assert closed "nothing is left open" "not s['isOpen'] and still(s)"
  curl -sS --max-time 10 "http://127.0.0.1:8765/logs?level=info&limit=300" -o artifacts/logs-steps.json || true

  # The run of 2,400 calls, with the whole day loaded.
  curl -sS --max-time 70 -X POST "http://127.0.0.1:8765/transcript/views?do=read-back" -o artifacts/steps-day.json || true
  steps longest "do=press&line=longest"
  steps_assert longest "opens at once and lays out a part of it" "s['steps'] > 2400 and s['list']['laidOut'] < 400 and s['ms'] < 1500"
  steps longest-down "do=walk&count=40&to=down"
  steps_assert longest-down "reads on without a jump" "s['worstShift'] <= 0.5 and s['laidOut'] > 100"
  steps longest-up "do=walk&count=40&to=up"
  steps_assert longest-up "reads back without a jump" "s['worstShift'] <= 0.5"
  stop

  # A search and a link that end inside of folded work.
  screenshot steps-search $day -PaiFixtureSearchText "no such door"
  steps search do=state
  steps_assert search "the hit is in sight in the steps" "s['isOpen'] and 0 <= s['list']['heldAt'] <= s['list']['height'] * 0.6"
  stop
  screenshot steps-link $day -PaiFixtureJumpMessage 4000
  steps link do=state
  steps_assert link "the linked step is in view, and a part of the run laid out" "s['steps'] > 50 and 0 <= s['list']['heldAt'] <= s['list']['height'] * 0.6 and s['list']['laidOut'] < 400"
  steps link-up "do=walk&count=30&to=up"
  steps_assert link-up "reads back from the middle without a jump" "s['worstShift'] <= 0.5"
  stop

  xcrun simctl ui "$udid" appearance dark || true
  screenshot steps-dark-owner $day
  steps dark "do=press&line=0"
  steps dark-receive "do=receive&count=20"
  shoot dark
  stop
  screenshot steps-dark-guest $day -PaiFixtureRole guest
  steps dark-guest "do=press&line=1"
  steps_assert dark-guest "a guest reads them too" "s['isOpen'] and still(s)"
  shoot dark-guest
  stop
  xcrun simctl ui "$udid" appearance light || true
  screenshot steps-menu-on $day -PaiFixtureSessionActions
  stop

  # Large text: the head of the steps, and the session's own header inside of the screen.
  for size in accessibility-large accessibility-extra-extra-extra-large; do
    xcrun simctl ui "$udid" content_size "$size"
    screenshot "steps-none-$size" $day
    steps "press-$size" "do=press&line=1"
    steps_assert "press-$size" "moves nothing and leaves room to read" "s['isOpen'] and still(s) and s['list']['height'] > 150"
    shoot "$size"
    steps "rows-$size" do=rows
    steps_assert "rows-$size" "every row draws as tall as measured" "all(abs(r['delta']) <= 1 for r in s)"
    stop
  done
  xcrun simctl ui "$udid" content_size large
  if [ "$SIM_FAMILY" = ipad ]; then
    # Too narrow for both: over the conversation.
    sim_turn "$udid" portrait || fail=1
    stop
    screenshot steps-none-portrait $day
    steps portrait "do=press&line=1"
    steps_assert portrait "moves nothing" "s['isOpen'] and still(s)"
    shoot portrait
    stop
  fi
fi

if want steps-pressed; then
  # The same with a finger: pressed, pulled, flung, turned, typed over, and left for the home screen.
  xcrun simctl spawn "$udid" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true || true
  xcrun simctl ui "$udid" appearance light || true
  xcrun simctl terminate "$udid" "$bundle" || true
  sim_uitest "$udid" WorkStepsTests || fail=1
  back_to_the_full_view
fi

if want list-pressed; then
  # The session's own list with a finger on it while a turn goes on and ends.
  xcrun simctl spawn "$udid" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true || true
  xcrun simctl ui "$udid" appearance light || true
  xcrun simctl ui "$udid" content_size large || true
  xcrun simctl terminate "$udid" "$bundle" || true
  sim_uitest "$udid" SessionListTests || fail=1
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want today-pressed; then
  # The transcript as it is by default under a finger, step by step: what stands where. It judges little by
  # itself; `compare-today.py` holds the artifacts of two builds against each other, one of which may be
  # older than the names the test looks for.
  xcrun simctl spawn "$udid" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true || true
  xcrun simctl ui "$udid" appearance light || true
  xcrun simctl ui "$udid" content_size large || true
  xcrun simctl terminate "$udid" "$bundle" || true
  sim_uitest "$udid" TodayTests || fail=1
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want turning; then
  # The device turned and turned back, the keyboard and a growing composer, wherever the reader is.
  xcrun simctl spawn "$udid" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true || true
  xcrun simctl ui "$udid" appearance light || true
  xcrun simctl ui "$udid" content_size large || true
  xcrun simctl terminate "$udid" "$bundle" || true
  sim_uitest "$udid" TurningTests || fail=1
  python3 "$(dirname -- "${BASH_SOURCE[0]}")/check-turned.py" artifacts > artifacts/turned.txt \
    || { grep FAULT artifacts/turned.txt | sed 's/^FAULT/::error::turning:/'; fail=1; }
  cat artifacts/turned.txt
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want new-session-landing; then
  # The real "New Session" send button, pressed with no device interaction to tap it:
  # the outbox entry, the create response, the handover carrying the new id back to the
  # sheet, and the push racing that sheet's own dismissal. `/transcript/landing` is the
  # proof that matters here, not the screenshot — anything that breaks that chain leaves
  # the screen where it was and never mounts a transcript at all, so `topVisibleRowId`
  # stays null forever rather than merely answering late.
  screenshot new-session-landing -PaiFixtureRoute createSession -PaiFixtureAutoCreateSession
  opened=0
  for attempt in $(seq 1 10); do
    if curl -sS --max-time 3 "http://127.0.0.1:8765/transcript/landing" -o artifacts/new-session-landing.json; then
      top=$(python3 -c "import json; print(json.load(open('artifacts/new-session-landing.json')).get('topVisibleRowId'))")
      if [ "$top" != "None" ]; then opened=1; break; fi
    fi
    sleep 2
  done
  xcrun simctl terminate "$udid" "$bundle" || true
  if [ "$opened" -ne 1 ]; then
    echo "::error::new-session-landing: no transcript ever mounted after the push+dismiss race — see new-session-landing.json"
    fail=1
  fi
fi

if want notes-filtering; then
  # The note index, then with its filter field focused. Its chip row draws only if the list is the
  # scroll view the navigation bar treats as content: a thin scroll view in the row takes the bar's
  # edge effect, which can mask the chips while they stay tappable.
  screenshot notes-chrome -PaiFixtureRoute notes
  chrome_assert notes-chrome
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot notes-filtering -PaiFixtureRoute notes -PaiFixtureNotesFilterFocused
  chrome_assert notes-filtering
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want notifications-filter; then
  # The notification centre under its source filter. The fixture feed holds a quiet
  # scheduled row (stored read), a blocking one that pushed, and the ordinary rows; the
  # filtered screens must show only the rows each view keeps, task chip included.
  screenshot notifications-scheduled -PaiFixtureRoute notifications -PaiFixtureNotificationSource only
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot notifications-not-scheduled -PaiFixtureRoute notifications -PaiFixtureNotificationSource exclude
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want todos-screens; then
  # The Todos home with the desk in each of its three states, a view, a list, the checklist of a
  # shared list, a todo opened on its subtasks, the add sheet with the parser's chips and Today's
  # day, the same with "no date", the add sheet describing in plain words, Browse, a todo's
  # screen with its rendered description, its nudges with a default one, the sheet that adds a
  # subtask read with chips, the toast with Undo after a tick, the switcher with a typed name, Todos'
  # settings and its sections (Help among them, Calendar in each of its states and connect steps, and as
  # a guest) with the form for a new view, the add sheet holding thirty files, the
  # search that moves a todo under another, Upcoming, a list and Upcoming with todos selected and the
  # selection's bar (once with its tag picker open), the Logbook, search, and the desk being arranged,
  # each light and dark. The add sheet is also photographed with a picker where the keyboard
  # sits (when, horizon, tags, the nudges inside when), with a title long enough to be cut and
  # with its description being written, the todo's screen with a picker raised over it, and
  # search before anything is typed.
  # The fixture's desk has five cards under one section. The add sheets open with their words
  # typed and the keyboard down, so the words and their chips are what is photographed; the
  # keyboard's first-use tip is marked seen for any sheet that does raise it.
  xcrun simctl spawn "$udid" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true || true
  todos_screen() {
    # `screenshot` sets the global `name`; a name of this function's own keeps the dark shot's.
    local shot=$1 facts=$2
    shift 2
    for look in light dark; do
      xcrun simctl ui "$udid" appearance "$look"
      screenshot "todos-$shot-$look" "$@"
      for fact in $facts; do fact_assert "todos-$shot-$look" "${fact%%=*}" "${fact#*=}"; done
      xcrun simctl terminate "$udid" "$bundle" || true
    done
  }
  todos_screen home-split "todosPage=Today todosDeskMode=split todosDeskCards=5" -PaiFixtureRoute todos
  todos_screen home-bar "todosDeskMode=bar" -PaiFixtureRoute todos -PaiFixtureTodosDesk bar
  todos_screen home-desk "todosDeskMode=desk todosDeskAddHere=2" -PaiFixtureRoute todos -PaiFixtureTodosDesk desk
  todos_screen view "todosPage=Home todosDeskMode=bar" -PaiFixtureRoute todosView
  todos_screen list "todosPage=Personal todosDeskMode=bar" -PaiFixtureRoute todosList
  todos_screen groceries "todosPage=Groceries" -PaiFixtureRoute todosGroceries
  todos_screen checklist "todosPage=Personal" -PaiFixtureRoute todosList -PaiFixtureTodosExpand
  todos_screen add "todosPage=Today todosAddMode=line todosAddWords=5 todosAddDefaults=0 todosAddChips=3 todosAddMarks=3 todosAddHorizon=Next" -PaiFixtureRoute todos -PaiFixtureTodosAdd "Buy stamps tomorrow #errand p1"
  todos_screen add-description "todosAddMode=line todosAddDescription=open" -PaiFixtureRoute todos -PaiFixtureTodosAdd "Buy stamps" -PaiFixtureTodosDetails "Two books of ten, the ones with the lighthouse."
  todos_screen add-no-date "todosAddMode=line todosAddDefaults=0 todosAddChips=1" -PaiFixtureRoute todos -PaiFixtureTodosAdd "Read Dune no date"
  todos_screen describe "todosAddMode=describe todosAddWords=11" -PaiFixtureRoute todos -PaiFixtureTodosDescribe "Buy stamps tomorrow and then call the plumber about the boiler"
  todos_screen add-when "todosAddPicker=when todosPicker=when todosAddChips=3 todosAddDefaults=1" -PaiFixtureRoute todos -PaiFixtureTodosAdd "Buy stamps #errand p1" -PaiFixtureTodosPicker when
  todos_screen add-horizon "todosAddPicker=horizon todosPicker=horizon" -PaiFixtureRoute todos -PaiFixtureTodosAdd "Buy stamps" -PaiFixtureTodosPicker horizon
  todos_screen add-tags "todosAddPicker=tags todosPicker=tags" -PaiFixtureRoute todosView -PaiFixtureTodosAdd "Buy stamps" -PaiFixtureTodosPicker tags
  todos_screen add-nudge "todosAddPicker=when todosPicker=nudge" -PaiFixtureRoute todos -PaiFixtureTodosAdd "Buy stamps tomorrow" -PaiFixtureTodosPicker nudge
  todos_screen add-long "todosAddMode=line todosAddDimmed=1" -PaiFixtureRoute todos -PaiFixtureTodosAdd "$(printf 'Ask the landlord whether the bike cellar gets a second key %.0s' 1 2 3 4 5 6 7 8 9 10)"
  todos_screen sheet-nudges "todosSheet=T-9 todosPicker=nudge todosDefaultNudges=1" -PaiFixtureRoute todosList -PaiFixtureTodosOpen -PaiFixtureTodosWhen
  todos_screen sheet-when "todosSheet=T-9 todosPicker=when" -PaiFixtureRoute todosList -PaiFixtureTodosOpen -PaiFixtureTodosPicker when
  todos_screen browse "todosBrowse=6,1,3" -PaiFixtureRoute todosBrowse
  todos_screen sheet "todosSheet=T-9 todosDescriptionBlocks=3 todosSubtasks=4 todosFiles=2" -PaiFixtureRoute todosList -PaiFixtureTodosOpen
  todos_screen subtask-add "todosSheet=T-9 todosAddChips=2 todosAddHorizon=Next" -PaiFixtureRoute todosList -PaiFixtureTodosOpen -PaiFixtureTodosSubtask "Pack the charger p1 #travel"
  todos_screen switcher "todosSwitcherFirst=Groceries" -PaiFixtureRoute todos -PaiFixtureTodosSwitch Groc
  todos_screen settings "todosSettings=all" -PaiFixtureRoute todos -PaiFixtureTodosSettings all
  todos_screen settings-general "todosSettings=general todosSettingsZone=Europe/Berlin" -PaiFixtureRoute todos -PaiFixtureTodosSettings general
  todos_screen settings-nudges "todosSettings=nudges todosSettingsNudges=2" -PaiFixtureRoute todos -PaiFixtureTodosSettings nudges
  todos_screen settings-lists "todosSettings=lists todosSettingsLists=3" -PaiFixtureRoute todos -PaiFixtureTodosSettings lists
  todos_screen settings-tags "todosSettings=tags todosSettingsTags=8" -PaiFixtureRoute todos -PaiFixtureTodosSettings tags
  todos_screen settings-views "todosSettings=views todosSettingsViews=7" -PaiFixtureRoute todos -PaiFixtureTodosSettings views
  todos_screen settings-help "todosSettings=help todosHelpTopics=7" -PaiFixtureRoute todos -PaiFixtureTodosSettings help
  todos_screen settings-view-new "todosSettingsView=new" -PaiFixtureRoute todos -PaiFixtureTodosSettings view-new
  todos_screen settings-calendar-empty "todosSettings=calendar todosCalendar=overview" -PaiFixtureRoute todos -PaiFixtureTodosSettings calendar -PaiFixtureTodosCalendar empty
  todos_screen settings-calendar-connected "todosSettings=calendar todosCalendar=overview" -PaiFixtureRoute todos -PaiFixtureTodosSettings calendar -PaiFixtureTodosCalendar connected
  todos_screen settings-calendar-held "todosSettings=calendar todosCalendar=overview" -PaiFixtureRoute todos -PaiFixtureTodosSettings calendar -PaiFixtureTodosCalendar held
  todos_screen settings-calendar-refused "todosSettings=calendar todosCalendar=overview" -PaiFixtureRoute todos -PaiFixtureTodosSettings calendar -PaiFixtureTodosCalendar refused
  todos_screen settings-calendar-broken "todosSettings=calendar todosCalendar=overview" -PaiFixtureRoute todos -PaiFixtureTodosSettings calendar -PaiFixtureTodosCalendar broken
  todos_screen settings-calendar-unused "todosSettings=calendar todosCalendar=overview" -PaiFixtureRoute todos -PaiFixtureTodosSettings calendar -PaiFixtureTodosCalendar unused
  todos_screen settings-calendar-closing "todosSettings=calendar todosCalendar=overview" -PaiFixtureRoute todos -PaiFixtureTodosSettings calendar -PaiFixtureTodosCalendar closing
  todos_screen settings-calendar-connect-1 "todosSettings=calendar todosCalendar=connect-account" -PaiFixtureRoute todos -PaiFixtureTodosSettings calendar -PaiFixtureTodosCalendar connect-1
  todos_screen settings-calendar-connect-2 "todosSettings=calendar todosCalendar=connect-calendar" -PaiFixtureRoute todos -PaiFixtureTodosSettings calendar -PaiFixtureTodosCalendar connect-2
  todos_screen settings-calendar-connect-3 "todosSettings=calendar todosCalendar=connect-scope" -PaiFixtureRoute todos -PaiFixtureTodosSettings calendar -PaiFixtureTodosCalendar connect-3
  todos_screen settings-calendar-connect-4 "todosSettings=calendar todosCalendar=connect-preview" -PaiFixtureRoute todos -PaiFixtureTodosSettings calendar -PaiFixtureTodosCalendar connect-4
  todos_screen settings-calendar-guest "todosSettings=calendar todosCalendar=overview" -PaiFixtureRoute todos -PaiFixtureTodosSettings calendar -PaiFixtureTodosCalendar connected -PaiFixtureRole guest
  # What a tapped calendar notice opens: Settings with the Calendar section pushed on it.
  todos_screen settings-calendar-notice "todosSettings=calendar todosCalendar=overview" -PaiFixtureRoute todosCalendarSettings -PaiFixtureTodosCalendar connected
  # Calendar, below the first screen: `-PaiFixtureScrollTo` names an `.id` in the form (a link's
  # rows carry the last four characters of its id), `-PaiFixtureTodosCalendarOpen` unfolds every
  # folded group, and `crowded` is four links with long names and many events.
  calendar_screen() {
    local shot=$1 expect=$2
    shift 2
    todos_screen "settings-calendar-$shot" "todosSettings=calendar todosCalendar=$expect" \
      -PaiFixtureRoute todos -PaiFixtureTodosSettings calendar "$@"
  }
  calendar=-PaiFixtureTodosCalendar
  to=-PaiFixtureScrollTo
  open=-PaiFixtureTodosCalendarOpen
  calendar_screen undone overview $calendar undone $open
  calendar_screen connect-2-earlier connect-calendar $calendar connect-2-earlier
  calendar_screen connected-counts overview $calendar connected $open $to calCounts-cb01
  calendar_screen connected-activity overview $calendar connected $to calActivity-cb01
  calendar_screen connected-account overview $calendar connected $to calAccount-cb01
  calendar_screen stalled overview $calendar stalled
  calendar_screen stalled-quiet overview $calendar stalled-quiet
  calendar_screen held-open overview $calendar held $open
  calendar_screen held-resolve overview $calendar held $to calResolve
  calendar_screen crowded overview $calendar crowded
  calendar_screen crowded-counts overview $calendar crowded $open $to calCounts-cb01
  calendar_screen crowded-second overview $calendar crowded $to calCounts-cb02
  calendar_screen crowded-fourth overview $calendar crowded $to calAccount-cb03
  calendar_screen crowded-end overview $calendar crowded $to calAccount-cb04
  calendar_screen connect-1-refused connect-account $calendar connect-1-refused
  calendar_screen connect-2-continue connect-calendar $calendar connect-2 $to calContinue
  calendar_screen connect-3-options connect-scope $calendar connect-3 $to calOptions
  calendar_screen connect-3-guest connect-scope $calendar connect-3 -PaiFixtureRole guest
  calendar_screen connect-4-zone connect-preview $calendar connect-4 $to calZone
  calendar_screen connect-4-start connect-preview $calendar connect-4 $to calStart
  calendar_screen connect-4-stale connect-preview $calendar connect-4-stale
  calendar_screen connect-4-stale-start connect-preview $calendar connect-4-stale $to calStart
  todos_screen add-files "todosAddMode=line todosAddFiles=30" -PaiFixtureRoute todos -PaiFixtureTodosAdd "Send the scans" -PaiFixtureTodosFiles 30
  todos_screen sheet-move "todosSheet=T-9" -PaiFixtureRoute todosList -PaiFixtureTodosOpen -PaiFixtureTodosPicker parent -PaiFixtureTodosSearch plumber
  todos_screen tick-undo "todosUndoToast=shown" -PaiFixtureRoute todos -PaiFixtureTodosTick
  todos_screen upcoming "todosPage=Upcoming" -PaiFixtureRoute todosUpcoming
  todos_screen select "todosPage=Personal todosSelected=3" -PaiFixtureRoute todosList -PaiFixtureTodosSelect 3
  todos_screen select-tags "todosSelected=2 todosPicker=tags" -PaiFixtureRoute todosList -PaiFixtureTodosSelect 2 -PaiFixtureTodosPicker tags
  todos_screen select-upcoming "todosPage=Upcoming todosSelected=2" -PaiFixtureRoute todosUpcoming -PaiFixtureTodosSelect 2
  todos_screen logbook "todosPage=Logbook todosDayRows=7" -PaiFixtureRoute todosLogbook
  todos_screen search "todosSearchHits=1" -PaiFixtureRoute todosSearch -PaiFixtureTodosSearch plumber
  todos_screen search-empty "todosSearchRecents=3" -PaiFixtureRoute todosSearch
  todos_screen desk-arrange "todosDeskMode=desk" -PaiFixtureRoute todos -PaiFixtureTodosDesk desk -PaiFixtureTodosArrange
  # The tag row above the keyboard for a word at the line's end: narrowed with "New tag" last, a
  # tag typed in full with no "New tag", and a finished new tag marked "new" on its chip.
  todos_screen add-tag-row "todosAddTagRow=3 todosAddTagRowNew=1" -PaiFixtureRoute todos -PaiFixtureTodosAdd "Buy stamps #ho"
  todos_screen add-tag-exact "todosAddTagRow=2 todosAddTagRowNew=0" -PaiFixtureRoute todos -PaiFixtureTodosAdd "Buy stamps #home"
  todos_screen add-tag-new "todosAddTagRow=0 todosAddNewTags=1" -PaiFixtureRoute todos -PaiFixtureTodosAdd "Buy stamps #stamps "
  xcrun simctl ui "$udid" appearance dark
fi

if want usage-guest; then
  # A guest's Usage app (the guests' share with its explanation, the plan's windows underneath, the
  # warning for a nearly full plan) and the new-session screen's badge with the number and the sign.
  screenshot usage-guest -PaiFixtureRoute usage -PaiFixtureRole guest
  fact_assert usage-guest usageGuest "Claude: 62% used this week"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot usage-guest-badge -PaiFixtureRoute createSession -PaiFixtureRole guest
  fact_assert usage-guest-badge planUsageBadge shown
  xcrun simctl terminate "$udid" "$bundle" || true
fi

# What marks a session of a special kind and how budgets are said: the list with an ultra-fast row,
# its chat's header before and after the month's warning, the new-session screen with ultra-fast
# chosen and on the default, and the usage page. Each at the default and the largest text size, on
# either device family.
if want kinds; then
  kinds_screen() {
    local name=$1
    shift
    screenshot "$name" "$@"
  }
  kinds_done() { xcrun simctl terminate "$udid" "$bundle" || true; }

  for size in "" -xl; do
    [ -z "$size" ] || xcrun simctl ui "$udid" content_size accessibility-extra-extra-extra-large
    kinds_screen "kinds-list$size" -PaiFixtureRole guest -PaiFixtureUltrafastSession
    kinds_done
    kinds_screen "kinds-chat-mark$size" -PaiFixtureRole guest -PaiFixtureRoute session -PaiFixtureUltrafastSession \
      -PaiFixtureCreditFresh
    kinds_done
    kinds_screen "kinds-chat-warning$size" -PaiFixtureRole guest -PaiFixtureRoute session -PaiFixtureUltrafastSession
    kinds_done
    kinds_screen "kinds-chat-owner$size" -PaiFixtureRoute session -PaiFixtureUltrafastSession
    kinds_done
    kinds_screen "kinds-new-ultrafast$size" -PaiFixtureRole guest -PaiFixtureRoute createSession \
      -PaiFixtureNewSessionType ultrafast -PaiFixtureNewSessionEmpty -PaiFixtureCreditFresh
    fact_assert "kinds-new-ultrafast$size" newSessionType ultrafast
    fact_assert "kinds-new-ultrafast$size" kindStrip shown
    fact_assert "kinds-new-ultrafast$size" creditBadge "Ultra-fast: 3% used this month"
    kinds_done
    kinds_screen "kinds-new-default$size" -PaiFixtureRole guest -PaiFixtureRoute createSession -PaiFixtureNewSessionEmpty
    fact_assert "kinds-new-default$size" newSessionType ns-anna
    fact_assert "kinds-new-default$size" kindStrip ""
    kinds_done
    kinds_screen "kinds-usage-guest$size" -PaiFixtureRole guest -PaiFixtureRoute usage
    fact_assert "kinds-usage-guest$size" usageGuest "Claude: 62% used this week"
    kinds_done
    kinds_screen "kinds-usage-owner$size" -PaiFixtureRoute usage
    kinds_done
  done
  xcrun simctl ui "$udid" content_size large
fi

# A guest's ultra-fast and their quick actions: the new-session screen with its month and the space
# chooser, their own chat beside it, the ultra-fast chat's header, a refused send, the grid, More
# and the Library (and the grid with ultra-fast switched off), and the problem report in Settings.
if want guest-ultrafast; then
  guest_screen() {
    local name=$1
    shift
    screenshot "$name" -PaiFixtureRole guest "$@"
  }
  guest_done() { xcrun simctl terminate "$udid" "$bundle" || true; }

  guest_screen guest-new-ultrafast -PaiFixtureRoute createSession -PaiFixtureNewSessionType ultrafast
  fact_assert guest-new-ultrafast creditBadge "Ultra-fast: 83% used this month"
  fact_assert guest-new-ultrafast newSessionType ultrafast
  guest_done
  # The ultra-fast model picker with a Preview model on the Mistral API: its training note
  # stands once under the group, not under every row that carries it.
  guest_screen guest-ultrafast-picker -PaiFixtureRoute createSession -PaiFixtureNewSessionType ultrafast \
    -PaiFixtureModelPicker
  fact_assert guest-ultrafast-picker modelPreviewNotes \
    "On the Mistral API, Mistral may train on what is sent to a Preview model, whatever your privacy setting."
  guest_done
  guest_screen guest-new-chat -PaiFixtureRoute createSession -PaiFixtureNewSessionType ultrafast -PaiFixtureUltrafastOff
  fact_assert guest-new-chat newSessionType ns-anna
  guest_done
  guest_screen guest-ultrafast-chat -PaiFixtureRoute session -PaiFixtureUltrafastSession
  guest_done
  guest_screen guest-refused -PaiFixtureRoute createSession -PaiFixtureNewSessionType ultrafast \
    -PaiFixtureAutoCreateSession -PaiFixtureRefuseSend
  fact_assert guest-refused newChatRefusal \
    "Ultra-fast is paused until 1 September. Your other chats work as usual. Your message is back in the box."
  guest_done
  guest_screen guest-usage-credit -PaiFixtureRoute usage -PaiFixtureCreditPaused
  guest_done
  guest_screen guest-quick-grid -PaiFixtureRoute quickActions
  fact_assert guest-quick-grid quickActionsGrid "newChat,ultrafast,ultrafastCamera,todos,newTodo,weather,alarm,more"
  guest_done
  guest_screen guest-quick-more -PaiFixtureRoute quickActions -PaiFixtureQuickMore
  fact_assert guest-quick-more quickMoreList "decisions,usage,searchTodos,todosSwitcher,todosDesk,cameraImport,pauseNotifications"
  guest_done
  guest_screen guest-quick-library -PaiFixtureRoute quickActions -PaiFixtureQuickEdit library
  fact_assert guest-quick-library quickActionsLibrary "grid:newChat,ultrafast,ultrafastCamera,todos,newTodo,weather,alarm,more|more:decisions,usage,searchTodos,todosSwitcher,todosDesk,cameraImport,pauseNotifications|hidden:"
  guest_done
  guest_screen guest-quick-off -PaiFixtureRoute quickActions -PaiFixtureUltrafastOff
  fact_assert guest-quick-off quickActionsGrid "newChat,todos,newTodo,weather,alarm,more"
  guest_done
  guest_screen guest-settings -PaiFixtureRoute settings
  guest_done
  guest_screen guest-problem -PaiFixtureRoute settings -PaiFixtureReportProblem "The photo button did nothing"
  fact_assert guest-problem feedbackSheet guest
  guest_done
fi

if want reminders-feed; then
  # The feed with its reminder row (name chip, "open reminder") and its todo and report rows.
  screenshot reminders-feed -PaiFixtureRoute notifications
  fact_assert reminders-feed notificationKinds "agent,reminder,todo,report,agent,alert,agent,agent,alert"
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want reminders-scheduler; then
  # The Scheduler on its reminder list (five reminders: place, Home Assistant, two scripts, one
  # fired) and the detail of the polling script (state, limits, last result, script, history).
  screenshot reminders-list -PaiFixtureRoute schedulerList -PaiFixtureSchedulerSection reminders
  fact_assert reminders-list reminderRows "door-bins,office-library-book,page-date,status-page,parcel-pickup"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot reminder-detail -PaiFixtureRoute reminder
  fact_assert reminder-detail reminderDetail "page-date armed"
  xcrun simctl terminate "$udid" "$bundle" || true
fi

# Encryption: Settings with a key on the server but not on this phone and with it here (the page
# without any key is the settings sweep's), then the same encrypted corpus locked and opened: the
# personal list's encrypted todo, the diary's private entries (one sealed on the phone, one by the
# server as it arrived from the watch) and the rich note. Read the pictures for a lock in place of
# words where the key is missing, and the words with a lock beside them where it is here.
if want encryption; then
  for state in locked key; do
    screenshot "encryption-settings-$state" -PaiFixtureRoute settings -PaiFixtureSettingsCategory encryption \
      -PaiFixtureEncryption "$state"
    fact_assert "encryption-settings-$state" settingsCategory encryption
    xcrun simctl terminate "$udid" "$bundle" || true
    screenshot "encryption-todos-$state" -PaiFixtureRoute todosList -PaiFixtureEncryption "$state"
    xcrun simctl terminate "$udid" "$bundle" || true
    screenshot "encryption-diary-$state" -PaiFixtureRoute me -PaiFixtureMeTab diary -PaiFixtureMe encrypted \
      -PaiFixtureEncryption "$state"
    fact_assert "encryption-diary-$state" meTab diary
    xcrun simctl terminate "$udid" "$bundle" || true
    screenshot "encryption-note-$state" -PaiFixtureRoute note -PaiFixtureEncryption "$state"
    xcrun simctl terminate "$udid" "$bundle" || true
  done
fi

if want me-where; then
  # The day detail's Where line over invented places: four stays, no gaps.
  screenshot me-where -PaiFixtureRoute me -PaiFixtureMeTab days -PaiFixtureScrollTo meDayDetail
  fact_assert me-where meWhere "stays=4 gaps=false"
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want report-bar; then
  # A report that came from a session: the session's composer under the page, holding no answer
  # line yet (`bar,<answer lines in the draft>`).
  screenshot report-bar -PaiFixtureRoute report
  fact_assert report-bar reportBar "bar,0"
  xcrun simctl terminate "$udid" "$bundle" || true
  # The same report in no session, on the next new session's message, and in a closed session.
  for owner in none slot closed; do
    screenshot "report-bar-$owner" -PaiFixtureRoute report -PaiFixtureReportOwner "$owner"
    xcrun simctl terminate "$udid" "$bundle" || true
  done
fi

if want goes-along; then
  # New Session with nothing, one report, and two reports beside a question going along.
  for things in 0 1 3; do
    screenshot "goes-along-$things" -PaiFixtureRoute createSession -PaiFixtureGoesAlong "$things"
    xcrun simctl terminate "$udid" "$bundle" || true
  done
fi

if want scheduler-task-push; then
  # The task form's push setting, below the fold of the plain `schedulerTask` screenshot.
  screenshot scheduler-task-push -PaiFixtureRoute schedulerTask -PaiFixtureScrollTo taskNotifyPush
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want settings-notes-cache; then
  # The notes cache section, below the fold of the plain `settings` screenshot, holding
  # the seeded cache.
  screenshot settings-notes-cache -PaiFixtureRoute settings -PaiFixtureSettingsCategory thisPhone \
    -PaiFixtureNotesCacheSeeded -PaiFixtureScrollTo notesCache
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want note-uncached-online; then
  # A note opened online under an id the corpus holds besides the rich note: the router
  # answers each note under its own id, so this photographs the Wikilink note, never the
  # Engram one.
  screenshot note-uncached-online -PaiFixtureRoute noteUncached
  xcrun simctl terminate "$udid" "$bundle" || true
fi

while IFS= read -r name; do
  [ -n "$name" ] && want "$name" routes || continue
  screenshot "$name" -PaiFixtureRoute "$name"
  [ "$name" = "subagentSession" ] && fact_assert "$name" composer subagent-bar
  xcrun simctl terminate "$udid" "$bundle" || true
done <<< "$names"

if want notes-offline; then
  # The notes without a connection. `-PaiFixtureOffline` fails every request the way
  # URLSession does in flight mode; the seed flags put the fixture index, note, files and an
  # unsynced edit on disk as if opened before. `/notes/cache` answers what the store holds,
  # and `/notes/offline` + `/notes/sync` take the edit back online the way the network
  # returning does.
  notes_assert() {
    label="$1"; file="$2"; shift 2
    python3 - "$file" "$@" <<'PY' || { echo "::error::$label: see $file"; fail=1; }
import json, sys
state = json.load(open(sys.argv[1]))
for check in sys.argv[2:]:
    if not eval(check, {}, {"s": state}):
        print(f"failed: {check}")
        print(json.dumps(state, indent=2))
        sys.exit(1)
print("ok:", ", ".join(sys.argv[2:]))
PY
  }

  screenshot notes-offline -PaiFixtureRoute notes -PaiFixtureOffline -PaiFixtureNotesCacheSeeded
  curl -sS --max-time 5 "http://127.0.0.1:8765/notes/cache" -o artifacts/notes-cache-notes-offline.json || true
  notes_assert notes-offline artifacts/notes-cache-notes-offline.json "s['isOffline']" "s['indexCount'] == 3"
  xcrun simctl terminate "$udid" "$bundle" || true

  screenshot note-offline -PaiFixtureRoute note -PaiFixtureOffline -PaiFixtureNotesCacheSeeded \
    -PaiFixtureNotePendingEdit
  curl -sS --max-time 5 "http://127.0.0.1:8765/notes/cache" -o artifacts/notes-cache-note-offline.json || true
  notes_assert note-offline artifacts/notes-cache-note-offline.json \
    "s['isOffline']" "len([p for p in s['pending'] if p['kind'] == 'body']) == 1"
  curl -sS --max-time 5 -X POST "http://127.0.0.1:8765/notes/offline?on=false" || true
  curl -sS --max-time 70 -X POST "http://127.0.0.1:8765/notes/sync" -o artifacts/notes-sync-note-offline.json || true
  curl -sS --max-time 5 "http://127.0.0.1:8765/notes/cache" -o artifacts/notes-cache-note-offline-synced.json || true
  notes_assert note-offline-synced artifacts/notes-cache-note-offline-synced.json \
    "s['pending'] == []" "s['lastSyncReport']['replayed'] == 1"
  sleep 3
  sim_screenshot "$udid" artifacts/screen-note-offline-synced.png || true
  xcrun simctl terminate "$udid" "$bundle" || true

  # The conflict policy: the first save meets a 409 with a different body, and the edit is
  # written over it, marked source=offline, without asking.
  screenshot note-offline-conflict -PaiFixtureRoute note -PaiFixtureOffline -PaiFixtureNotesCacheSeeded \
    -PaiFixtureNotePendingEdit -PaiFixtureNoteConflict
  curl -sS --max-time 5 -X POST "http://127.0.0.1:8765/notes/offline?on=false" || true
  curl -sS --max-time 70 -X POST "http://127.0.0.1:8765/notes/sync" -o artifacts/notes-sync-note-offline-conflict.json || true
  notes_assert note-offline-conflict artifacts/notes-sync-note-offline-conflict.json \
    "s['conflictsResolved'] == 1" "s['stillPending'] == 0"
  curl -sS --max-time 3 "http://127.0.0.1:8765/logs?level=info&limit=200" \
    -o artifacts/logs-note-offline-conflict-synced.json || true
  grep -q 'source=offline' artifacts/logs-note-offline-conflict-synced.json \
    || { echo "::error::note-offline-conflict: no log line for the write carrying source=offline"; fail=1; }
  sleep 3
  sim_screenshot "$udid" artifacts/screen-note-offline-conflict-synced.png || true
  xcrun simctl terminate "$udid" "$bundle" || true

  # A note never opened on this phone, opened without a connection.
  screenshot note-offline-unavailable -PaiFixtureRoute noteUncached -PaiFixtureOffline
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want jump-landing; then
  # Where a jump into UNLOADED history actually lands — a screenshot alone shows the
  # result, not the row id the controller computed, so this is what proves the .replaced
  # window path (the fault that shipped) rather than only the ordinary .prepended one
  # (the path that always worked, and the one every other screenshot here happens to
  # exercise since nothing else jumps far from the loaded tail). `boundary` kind search
  # lands on the session's own first row and its one `system`/`compact` row — both several
  # hundred ids clear of the fixture corpus's own tail window by construction.
  screenshot jump-landing -PaiFixtureRoute session -PaiFixtureSearchKind boundary
  landed=0
  for attempt in $(seq 1 10); do
    if curl -sS --max-time 3 "http://127.0.0.1:8765/transcript/landing" -o artifacts/landing.json; then
      top=$(python3 -c "import json; print(json.load(open('artifacts/landing.json')).get('topVisibleRowId'))")
      if [ "$top" != "None" ]; then landed=1; break; fi
    fi
    sleep 2
  done
  xcrun simctl terminate "$udid" "$bundle" || true
  if [ "$landed" -ne 1 ]; then
    echo "::warning::jump-landing: /transcript/landing never reported a row — see landing.json"
    fail=1
  else
    # The two boundary hits in the fixture corpus (search-virtualization design's own
    # "the around page, and merge-or-replace") — landing anywhere else means the .replaced
    # path is still reading stale offsets.
    python3 -c "
import json, sys
top = json.load(open('artifacts/landing.json'))['topVisibleRowId']
ok = top in (9001, 9042) or 9001 <= top <= 9010 or 9033 <= top <= 9042
print(f'landed on row {top}')
sys.exit(0 if ok else 1)
" || { echo "::error::jump-landing: landed far from both boundary targets (9001, 9042) — see landing.json"; fail=1; }
  fi
fi

if want deep-link-landing; then
  # A tapped notification opening a session at a message far older than its tail — the
  # jump made inside the transcript's own first load, not on a settled screen the way the
  # search jump above is. 9020 is several hundred ids clear of the fixture tail, so this is
  # the `.replaced` landing. `deepLinkLandedMessageId` outlives the ring's fade, so polling
  # it cannot race the ring the way reading `highlightedMessageId` would.
  screenshot deep-link-landing -PaiFixtureRoute session -PaiFixtureJumpMessage 9020
  linked=0
  for attempt in $(seq 1 10); do
    if curl -sS --max-time 3 "http://127.0.0.1:8765/transcript/landing" -o artifacts/deep-link-landing.json; then
      got=$(python3 -c "import json; print(json.load(open('artifacts/deep-link-landing.json')).get('deepLinkLandedMessageId'))")
      if [ "$got" != "None" ]; then linked=1; break; fi
    fi
    sleep 2
  done
  if [ "$linked" -ne 1 ]; then
    echo "::error::deep-link-landing: no deep-link landing was reported — see deep-link-landing.json"
    fail=1
  else
    python3 -c "
import json, sys
s = json.load(open('artifacts/deep-link-landing.json'))
top = s['topVisibleRowId'] or 0
print('landed on', s['deepLinkLandedMessageId'], 'with top row', top)
sys.exit(0 if s['deepLinkLandedMessageId'] == 9020 and 9001 <= top <= 9020 else 1)
" || { echo "::error::deep-link-landing: did not land on 9020 — see deep-link-landing.json"; fail=1; }

    # The landing's own window is not at the tail (9020 is far short of the corpus's
    # 9900), so it pages itself forward on its own once the reader's position sits near
    # its loaded edge — legitimate, and not what this checks. What it checks is whether
    # the edge-follow latch wrongly treats the bottom of that still-incomplete window as
    # the live edge while the catch-up runs: it then chases every page `loadNewer()`
    # brings in with its own `scrollToBottom`, walking the reader toward the corpus's true
    # tail in several steps — the bug a notification jump into old history hit. A read
    # right after landing cannot see that drift; only a read after it has had time to
    # happen can.
    sleep 5
    sim_screenshot "$udid" artifacts/screen-deep-link-landing-settled.png || true
    curl -sS --max-time 3 "http://127.0.0.1:8765/transcript/landing" -o artifacts/deep-link-landing-settled.json || true
    python3 -c "
import json, sys
s = json.load(open('artifacts/deep-link-landing-settled.json'))
top = s['topVisibleRowId'] or 0
print('after settle: top row', top)
sys.exit(0 if 9001 <= top <= 9020 else 1)
" || { echo "::error::deep-link-landing: drifted away from row 9020 during the settle window — see deep-link-landing-settled.json"; fail=1; }
  fi
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want warm-jump; then
  # A notification tapped while its session is already open and following the live edge
  # — the path a phone takes coming back from the lock screen. 9850 is inside the fixture
  # tail, so the jump animates from the bottom rather than replacing the window. The
  # fixture stream ends after each pass and reconnects every couple of seconds, replaying
  # its `init`, and every replay asks the transcript to stick to the bottom if it is
  # following — so a jump that re-armed following on its way out is carried back down
  # within the settle window. Both the position and the follow state are read, since a
  # position that holds only because no event arrived in time proves nothing.
  screenshot warm-jump -PaiFixtureRoute session
  ready=0
  for attempt in $(seq 1 10); do
    if curl -sS --max-time 3 "http://127.0.0.1:8765/transcript/landing" -o artifacts/warm-jump-before.json; then
      top=$(python3 -c "import json; print(json.load(open('artifacts/warm-jump-before.json')).get('topVisibleRowId'))")
      if [ "$top" != "None" ]; then ready=1; break; fi
    fi
    sleep 2
  done
  if [ "$ready" -ne 1 ]; then
    echo "::error::warm-jump: the transcript never reported a row before the jump — see warm-jump-before.json"
    fail=1
  else
    curl -sS --max-time 3 -X POST "http://127.0.0.1:8765/transcript/jump?messageId=9850" || true
    sleep 10
    sim_screenshot "$udid" artifacts/screen-warm-jump-settled.png || true
    curl -sS --max-time 3 "http://127.0.0.1:8765/transcript/landing" -o artifacts/warm-jump-settled.json || true
    python3 -c "
import json, sys
before = json.load(open('artifacts/warm-jump-before.json'))
s = json.load(open('artifacts/warm-jump-settled.json'))
top = s['topVisibleRowId'] or 0
print('before jump: top row', before['topVisibleRowId'], 'following', before.get('isFollowingLiveEdge'))
print('after settle: landed', s['deepLinkLandedMessageId'], 'top row', top, 'following', s.get('isFollowingLiveEdge'))
ok = s['deepLinkLandedMessageId'] == 9850 and 9830 <= top <= 9850 and s.get('isFollowingLiveEdge') is False
sys.exit(0 if ok else 1)
" || { echo "::error::warm-jump: did not stay on row 9850 — see warm-jump-settled.json"; fail=1; }
  fi
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want clamped-landing; then
  # A cold landing on a target in the last screen is clamped onto the bottom, so the one
  # scroll sample it produces reads "at the edge". Nothing visibly moves in the fixture —
  # no new content arrives below — so the follow state is the only witness: the next
  # message to arrive on a real session would otherwise carry the reader off the target.
  screenshot clamped-landing -PaiFixtureRoute session -PaiFixtureJumpMessage 9899
  clamped=0
  for attempt in $(seq 1 10); do
    if curl -sS --max-time 3 "http://127.0.0.1:8765/transcript/landing" -o artifacts/clamped-landing.json; then
      got=$(python3 -c "import json; print(json.load(open('artifacts/clamped-landing.json')).get('deepLinkLandedMessageId'))")
      if [ "$got" != "None" ]; then clamped=1; break; fi
    fi
    sleep 2
  done
  if [ "$clamped" -ne 1 ]; then
    echo "::error::clamped-landing: no deep-link landing was reported — see clamped-landing.json"
    fail=1
  else
    sleep 5
    curl -sS --max-time 3 "http://127.0.0.1:8765/transcript/landing" -o artifacts/clamped-landing-settled.json || true
    python3 -c "
import json, sys
s = json.load(open('artifacts/clamped-landing-settled.json'))
print('clamped landing on', s['deepLinkLandedMessageId'], 'following', s.get('isFollowingLiveEdge'))
sys.exit(0 if s['deepLinkLandedMessageId'] == 9899 and s.get('isFollowingLiveEdge') is False else 1)
" || { echo "::error::clamped-landing: a landing clamped onto the bottom re-armed following — see clamped-landing-settled.json"; fail=1; }
  fi
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want note-refused; then
  # An edit the server refused (the note was deleted elsewhere), seeded in the outbox. It
  # stays on the simulator for every launch after it, and a note holds one edit, so these
  # screens come after every other note screenshot. The editor shows the failed-save
  # badge (its Try again / Copy / Discard menu opens only on a tap, so it stays
  # unphotographed); Settings lists the text under "Not saved".
  screenshot note-refused-edit -PaiFixtureRoute note -PaiFixtureNotesCacheSeeded -PaiFixtureNoteRefusedEdit
  curl -sS --max-time 5 "http://127.0.0.1:8765/notes/cache" -o artifacts/notes-cache-note-refused-edit.json || true
  notes_assert note-refused-edit artifacts/notes-cache-note-refused-edit.json \
    "len([p for p in s['pending'] if p['kind'] == 'body' and p['state'] == 'failed']) == 1"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot settings-not-saved -PaiFixtureRoute settings -PaiFixtureSettingsCategory thisPhone \
    -PaiFixtureNotesCacheSeeded -PaiFixtureNoteRefusedEdit -PaiFixtureScrollTo notSaved
  xcrun simctl terminate "$udid" "$bundle" || true
fi

# Settings, every page, for the owner and for a guest. The list is photographed first and its own
# report (the pages this role has) is what is asserted, so a page missing for one role fails here.
settings_pages() {
  local role=$1 pages=$2 flag=() page
  [ "$role" = guest ] && flag=(-PaiFixtureRole guest)
  screenshot "settings-$role-list" -PaiFixtureRoute settings "${flag[@]}"
  fact_assert "settings-$role-list" settingsCategories "$pages"
  xcrun simctl terminate "$udid" "$bundle" || true
  for page in $(echo "$pages" | tr ',' ' '); do
    screenshot "settings-$role-$page" -PaiFixtureRoute settings -PaiFixtureSettingsCategory "$page" "${flag[@]}"
    fact_assert "settings-$role-$page" settingsCategory "$page"
    xcrun simctl terminate "$udid" "$bundle" || true
  done
}

# The start screen with the apps in the fixture person's order (shown directly, then More), the
# same for a guest, the Apps list over the session list's place in the order, and the list that
# arranges them in settings.
if want apps; then
  screenshot apps-start -PaiFixtureRoute apps
  fact_assert apps-start appsPinned "sessions,notes,todos,me"
  fact_assert apps-start appsMore "quick-actions,arc,notifications,scheduler,alarm,weather,canteen,camera-import,usage,reports,browser,trainer"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot apps-start-guest -PaiFixtureRoute apps -PaiFixtureRole guest
  fact_assert apps-start-guest appsPinned "sessions,todos"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot app-order -PaiFixtureRoute settings -PaiFixtureSettingsCategory appearance -PaiFixtureAppOrder
  fact_assert app-order appOrder "sessions,notes,todos,me,---,quick-actions,arc,notifications,scheduler,alarm,weather,canteen,camera-import,usage,reports,browser,trainer"
  xcrun simctl terminate "$udid" "$bundle" || true
fi

# The start screen is the root: a launch with no route shows the session list on it, with Back
# leading there, and the start screen's own route shows it with nothing on top.
if want start-root; then
  screenshot sessions-on-start
  fact_assert sessions-on-start stackFirst sessions
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot start-is-root -PaiFixtureRoute apps
  fact_assert start-is-root stackFirst start
  xcrun simctl terminate "$udid" "$bundle" || true
fi

# The start screen's greeting, bar, bell and tiles for the owner and a guest, light, dark and at the
# largest text size; then the bar and its microphone really pressed, and a session started there
# left again. `$1` goes before every picture's name.
start_home() {
  local side=$1 role look size flag
  for role in owner guest; do
    flag=()
    [ "$role" = guest ] && flag=(-PaiFixtureRole guest)
    for look in light dark; do
      xcrun simctl ui "$udid" appearance "$look"
      screenshot "${side}start-$role-$look" -PaiFixtureRoute apps "${flag[@]}"
      curl -sS --max-time 5 "$BRIDGE/window" -o "artifacts/window-${side}start-$role-$look.json" || true
      xcrun simctl terminate "$udid" "$bundle" || true
    done
    for size in extra-extra-extra-large accessibility-extra-extra-extra-large; do
      xcrun simctl ui "$udid" content_size "$size"
      screenshot "${side}start-$role-$size" -PaiFixtureRoute apps "${flag[@]}"
      curl -sS --max-time 5 "$BRIDGE/window" -o "artifacts/window-${side}start-$role-$size.json" || true
      xcrun simctl terminate "$udid" "$bundle" || true
    done
    xcrun simctl ui "$udid" content_size large
  done
}
start_pressed() {
  sim_uitest "$udid" StartScreenTests || fail=1
  xcrun simctl terminate "$udid" "$bundle" || true
}
if want start-home; then
  start_home ""
  start_pressed
fi

# Which app the Apps list marks after arriving from outside: Todos opened from the start screen,
# the arrival banner tapped, a session opened from the notification centre, then the list, which
# must mark the Notifications (a screen pushed inside an app stays that app's); then the double tap's second tap, back to Todos. Owner and guest. Then a
# switch between the Sessions and Todos, timed through the Apps list's own call.
app_switch_steps() {
  local who=$1; shift
  screenshot "app-switch-$who-start" -PaiFixtureRoute apps "$@"
  for step in open:todos banner session apps; do
    # An artifact path may hold no colon, which `open:<app id>` has.
    curl -sS --max-time 5 -X POST "http://127.0.0.1:8765/apps/step?do=$step" \
      -o "artifacts/app-switch-$who-${step//:/-}.json" || true
  done
  sleep 2
  sim_screenshot "$udid" "artifacts/screen-app-switch-$who-marked.png" || true
  fact_assert "app-switch-$who-marked" appsSheetHere notifications
  curl -sS --max-time 5 -X POST "http://127.0.0.1:8765/apps/step?do=before" \
    -o "artifacts/app-switch-$who-before.json" || true
  python3 - "artifacts/app-switch-$who-before.json" <<'PY' || { echo "::error::app-switch-$who: the second tap did not land in Todos, see app-switch-$who-before.json"; fail=1; }
import json, sys
state = json.load(open(sys.argv[1]))
print(state)
sys.exit(0 if state["current"] == "todos" and state["appsShowing"] == "false" else 1)
PY
  sleep 2
  sim_screenshot "$udid" "artifacts/screen-app-switch-$who-before.png" || true
  xcrun simctl terminate "$udid" "$bundle" || true
}

if want app-switch; then
  app_switch_steps owner
  app_switch_steps guest -PaiFixtureRole guest
  # As the app switches, then with the stack's push animation for comparison.
  screenshot app-switch-bench
  curl -sS --max-time 90 -X POST "http://127.0.0.1:8765/apps/switch-bench?rounds=10&from=sessions&to=todos" \
    -o artifacts/app-switch-bench.json || true
  cat artifacts/app-switch-bench.json || true
  echo
  curl -sS --max-time 90 -X POST \
    "http://127.0.0.1:8765/apps/switch-bench?rounds=10&from=sessions&to=todos&animated=1" \
    -o artifacts/app-switch-bench-animated.json || true
  cat artifacts/app-switch-bench-animated.json || true
  echo
  python3 - artifacts/app-switch-bench.json <<'PY' || { echo "::error::app-switch-bench: no timing, see app-switch-bench.json"; fail=1; }
import json, sys
report = json.load(open(sys.argv[1]))
sys.exit(0 if report.get("there", {}).get("drawnMs", {}).get("count", 0) > 0 else 1)
PY
  xcrun simctl terminate "$udid" "$bundle" || true
fi

# A session's actions as its top bar opens them: Search this session and Terminal lead one list
# with Rename, Pin and the rest. Read the picture for the bar's order too: Apps, then the actions.
if want session-actions; then
  screenshot session-actions -PaiFixtureRoute session -PaiFixtureSessionActions
  fact_assert session-actions sessionActionsFirst search
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want feedback; then
  # The feedback sheet over a session, with a draft written, as the owner and as a guest: the
  # explanation is each one's own, the composer is the session's.
  screenshot feedback-owner -PaiFixtureRoute session -PaiFixtureFeedback "The answers were quick, but too long"
  fact_assert feedback-owner feedbackSheet owner
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot feedback-guest -PaiFixtureRoute session -PaiFixtureRole guest \
    -PaiFixtureFeedback "The answers were quick, but too long"
  fact_assert feedback-guest feedbackSheet guest
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if want settings-owner; then
  settings_pages owner "microphone,notifications,voices,appearance,location,devices,history,thisPhone,help,system,alerts,mail,providers,models,integrations,voiceSound,agents,people,diagnostics,encryption"
fi

if want settings-guest; then
  settings_pages guest "microphone,notifications,voices,appearance,location,devices,history,thisPhone,help,encryption"
fi

# The arrival banner stands under the navigation bar, never on it: over the session list (large
# title, search field), a session (inline title), Todos and Notes, and for a guest. The fact is
# the banner's top edge in points from the top of the safe area; a bar that was not found reads 6.
# Read the pictures for the pill clear of Back, the title and the bar's buttons.
if want arrival-banner; then
  for shot in "sessions:" "session:-PaiFixtureRoute session" "todos:-PaiFixtureRoute todos" \
    "notes:-PaiFixtureRoute notes" "guest-session:-PaiFixtureRoute session -PaiFixtureRole guest"; do
    name="arrival-banner-${shot%%:*}"
    # shellcheck disable=SC2086
    screenshot "$name" -PaiFixtureArrivalBanner ${shot#*:}
    sleep 1
    top=$(curl -sS --max-time 5 "http://127.0.0.1:8765/fixture" \
      | python3 -c "import json,sys; print(json.load(sys.stdin).get('arrivalBannerTop',''))" 2>/dev/null || echo "")
    if [ "${top:-0}" -gt 6 ] 2>/dev/null; then
      echo "$name: arrivalBannerTop=$top"
    else
      echo "::error::$name: the banner stands at '$top', not below a navigation bar"
      fail=1
    fi
    xcrun simctl terminate "$udid" "$bundle" || true
  done
fi

# Sleep mode: the screen that replaces the session list (the start screen's order without the
# apps put away), Quick Actions inside the window with its layout unchanged and the session
# actions put away, the start screen inside the window, the setup screen, and the PIN pad.
if want sleep-mode; then
  screenshot sleep-screen -PaiFixtureSleep on
  fact_assert sleep-screen sleepScreen on
  fact_assert sleep-screen sleepTiles "notes,todos,me,quick-actions,alarm,weather,canteen,camera-import"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot sleep-screen-guest -PaiFixtureSleep on -PaiFixtureRole guest
  fact_assert sleep-screen-guest sleepTiles "todos,quick-actions,alarm,weather,camera-import"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot sleep-quick-actions -PaiFixtureSleep on -PaiFixtureRoute quickActions
  fact_assert sleep-quick-actions quickActionsGrid "selfReport,me,more,computer,home,ultrafast,homeCall,ultrafastCamera,findNote,newNote,ultrafastCall,notes,alarm,weather,todos"
  fact_assert sleep-quick-actions quickActionsPutAway "computer,home,ultrafast,homeCall,ultrafastCamera,ultrafastCall,fastSession,fastCall,scheduler,decisions,usage"
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot sleep-apps -PaiFixtureSleep on -PaiFixtureRoute apps
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot sleep-settings -PaiFixtureSleep configured -PaiFixtureRoute settings -PaiFixtureSettingsCategory notifications -PaiFixtureSleepSettings
  fact_assert sleep-settings sleepModeEnabled on
  xcrun simctl terminate "$udid" "$bundle" || true
  screenshot sleep-awake -PaiFixtureSleep configured
  xcrun simctl terminate "$udid" "$bundle" || true
fi

if [ -z "$ONLY" ]; then
  # The same question one level out: does a whole ROW's laid-out height agree with what
  # it draws? The transcript places rows from analytic heights and never asks a cell its
  # size, so a register's chrome, a visual clamp or a trailer being off by a few points is
  # invisible everywhere else and shows up only as the reader being dragged around.
  python3 - <<'PY'
import json, pathlib, sys
reports = []
for path in sorted(pathlib.Path('artifacts').glob('rowagree-*.json')):
    if not path.stat().st_size:
        continue
    try:
        rows = json.loads(path.read_text())
    except json.JSONDecodeError:
        continue
    if rows:
        reports.append((path.name, rows))
if not reports:
    print('::error::row agreement: no screen answered with a single transcript row, so nothing was checked')
    sys.exit(1)
name, rows = max(reports, key=lambda r: len(r[1]))
worst = max(rows, key=lambda r: abs(r['delta']))
print(f"row agreement: {len(rows)} rows from {name}, worst delta {worst['delta']:.2f}pt on message {worst['messageId']}")
# A point of slack for fractional font metrics; anything past that is a real disagreement.
if abs(worst['delta']) > 1.0:
    print(f"::error::row {worst['messageId']} measures {worst['measured']:.2f} and draws {worst['rendered']:.2f}")
    sys.exit(1)
PY
fi

if [ "$SIM_FAMILY" = ipad ]; then
  # Every screen a guest has, at the widths an iPad gives it. `wideList` is the list column's screen
  # and `wideDetail` how many screens stand beside it; `none` is a window with one column.
  ipad_screen() {
    local name=$1 list=$2
    shift 2
    screenshot "$name" -PaiFixtureRole guest "$@"
    [ "$list" = any ] || fact_assert "$name" wideList "$list"
    curl -sS --max-time 5 "$BRIDGE/window" -o "artifacts/window-$name.json" || true
    xcrun simctl terminate "$udid" "$bundle" || true
  }

  # The orientation outlives the app, so one turn serves every screen after it. A section whose turn
  # failed takes no pictures: they would show the other orientation under this one's name.
  ipad_turn() {
    local turned=0
    sim_turn "$udid" "$1" || { turned=1; fail=1; }
    xcrun simctl terminate "$udid" "$bundle" || true
    return "$turned"
  }

  ipad_screens() {
    local side=$1
    ipad_screen "$side-start" none -PaiFixtureRoute apps
    ipad_screen "$side-sessions" sessions
    ipad_screen "$side-session" sessions -PaiFixtureRoute session
    ipad_screen "$side-todos" todosBrowse -PaiFixtureRoute todos
    ipad_screen "$side-reports" reports -PaiFixtureRoute reports
    ipad_screen "$side-report" reports -PaiFixtureRoute report
    ipad_screen "$side-notifications" notifications -PaiFixtureRoute notifications
    ipad_screen "$side-settings" settings -PaiFixtureRoute settings -PaiFixtureSettingsCategory notifications
    ipad_screen "$side-quick-actions" apps -PaiFixtureRoute quickActions
    ipad_screen "$side-weather" apps -PaiFixtureRoute weather
  }

  if want ipad-start; then
    if ipad_turn portrait; then start_home portrait-; fi
    if ipad_turn landscape; then
      start_home landscape-
      start_pressed
      for pressed in ask-typing ask-speaking session-opened; do
        cp artifacts/window-landscape-start-guest-light.json "artifacts/window-start-$pressed.json" || true
      done
    fi
  fi

  if want ipad-landscape && ipad_turn landscape; then
    ipad_screens landscape
    ipad_screen landscape-todos-list todosBrowse -PaiFixtureRoute todosGroceries
    ipad_screen landscape-todos-upcoming todosBrowse -PaiFixtureRoute todosUpcoming
    ipad_screen landscape-todos-search todosBrowse -PaiFixtureRoute todosSearch
    ipad_screen landscape-usage apps -PaiFixtureRoute usage
    ipad_screen landscape-alarm apps -PaiFixtureRoute alarm
    ipad_screen landscape-canteen apps -PaiFixtureRoute canteen
    ipad_screen landscape-camera-import apps -PaiFixtureRoute cameraImport
    ipad_screen landscape-subagents sessions -PaiFixtureRoute subagents
    ipad_screen landscape-todos-select todosBrowse -PaiFixtureRoute todosList -PaiFixtureTodosSelect 2
    # The list column's button, really pressed: away, and back.
    sim_uitest "$udid" ListButtonTests/testHideAndShowList || fail=1
    xcrun simctl terminate "$udid" "$bundle" || true
    ipad_screen landscape-arrival sessions -PaiFixtureRoute session -PaiFixtureArrivalBanner
    ipad_screen landscape-notification sessions -PaiFixtureRoute session -PaiFixtureJumpMessage 9020
    # Without fixture mode nobody is signed in: the first screen a person sees.
    xcrun simctl launch "$udid" "$bundle" > /dev/null
    sleep 6
    sim_screenshot "$udid" artifacts/screen-landscape-sign-in.png || fail=1
    curl -sS --max-time 5 "$BRIDGE/window" -o artifacts/window-landscape-sign-in.json || true
    xcrun simctl terminate "$udid" "$bundle" || true
  fi

  if want ipad-sheets && ipad_turn landscape; then
    ipad_screen sheet-new-session sessions -PaiFixtureRoute createSession
    ipad_screen sheet-todo todosBrowse -PaiFixtureRoute todosList -PaiFixtureTodosOpen
    ipad_screen sheet-todo-add todosBrowse -PaiFixtureRoute todos -PaiFixtureTodosAdd "Buy oat milk tomorrow"
    ipad_screen sheet-session-actions sessions -PaiFixtureRoute session -PaiFixtureSessionActions
    ipad_screen sheet-alarm apps -PaiFixtureRoute alarm -PaiFixtureAlarmSheet time
    ipad_screen sheet-image sessions -PaiFixtureRoute session -PaiFixtureOpenImage
    ipad_screen sheet-feedback sessions -PaiFixtureRoute session -PaiFixtureFeedback "The answers were quick, but too long"
    # The Apps list over a session, through the Apps button's own switch.
    screenshot sheet-apps -PaiFixtureRole guest -PaiFixtureRoute session
    curl -sS --max-time 5 "$BRIDGE/window" -o artifacts/window-sheet-apps.json || true
    curl -sS --max-time 5 -X POST "$BRIDGE/apps/step?do=apps" > /dev/null || true
    sleep 2
    sim_screenshot "$udid" artifacts/screen-sheet-apps.png
    # A way through the columns: another app and back keeps the session that was open beside its list.
    curl -sS --max-time 5 -X POST "$BRIDGE/apps/step?do=open:weather" > /dev/null || true
    sleep 2
    fact_assert sheet-apps wideList apps
    curl -sS --max-time 5 -X POST "$BRIDGE/apps/step?do=open:sessions" > /dev/null || true
    sleep 2
    fact_assert sheet-apps wideList sessions
    fact_assert sheet-apps wideDetail 1
    xcrun simctl terminate "$udid" "$bundle" || true
  fi

  if want ipad-portrait && ipad_turn portrait; then
    ipad_screens portrait
  fi

  if want ipad-narrow && ipad_turn landscape; then
    # The layout a window beside another app gets, drawn in a column of that width: simctl cannot
    # put two apps side by side, so the system's own split view is not what this shows.
    ipad_screen narrow-session none -PaiFixtureRoute session -PaiFixtureWindowWidth 507
    ipad_screen narrow-todos none -PaiFixtureRoute todos -PaiFixtureWindowWidth 507
    ipad_screen narrow-sessions none -PaiFixtureWindowWidth 375
  fi

  # A picture of a turned device comes back in the panel's own upright shape: turn it up the way
  # the window was. `ipad_screen` read the window's shape right after each picture.
  for facts in artifacts/window-*.json; do
    [ -f "$facts" ] || continue
    shot=artifacts/screen-$(basename "$facts" .json | sed 's/^window-//').png
    grep -q '"landscape" : true' "$facts" || continue
    width=$(sips -g pixelWidth "$shot" | awk '/pixelWidth/ {print $2}')
    height=$(sips -g pixelHeight "$shot" | awk '/pixelHeight/ {print $2}')
    [ "$width" -ge "$height" ] || sips -r 270 "$shot" > /dev/null
  done
fi

# A probe is a branch-local script run with everything above in scope, so a question nobody
# has a section for needs no change to the workflow.
if [ -n "${PROBE:-}" ]; then
  # shellcheck source=/dev/null
  . "$PROBE"
fi

echo "sweep took $((SECONDS / 60)) min $((SECONDS % 60)) s"
[ "$fail" -eq 0 ] || { echo 'one or more screens failed — see the warnings above'; exit 1; }
