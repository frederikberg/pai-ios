# Every screen that draws a sign, light and dark. Sourced by sweep.sh; for this branch only, not to
# be merged. Dispatch: -f only=none -f script=Tooling/probes/signs.sh, once with -f device=iphone
# and once with -f device=ipad.
# The proof that every SF Symbol name of the table exists; a dispatch with `script` skips the
# Mac-only tests, so it runs here.
if [ "$SIM_FAMILY" != ipad ]; then
  swift test --package-path PAIKit --filter SignsTests || { echo "::error::SignsTests failed"; fail=1; }
fi

signs_shot() {
  local shot=$1 look
  shift
  for look in light dark; do
    xcrun simctl ui "$udid" appearance "$look"
    screenshot "signs-$SIM_FAMILY-$shot-$look" "$@"
    xcrun simctl terminate "$udid" "$bundle" || true
  done
}

# No route: the session list on the start screen, whose fixture rows cover every state.
signs_shot sessions-states
signs_shot new-session -PaiFixtureRoute createSession
signs_shot new-session-guest -PaiFixtureRoute createSession -PaiFixtureRole guest
signs_shot composer-menu -PaiFixtureRoute session -PaiFixtureComposerMenu
signs_shot composer-menu-new -PaiFixtureRoute createSession -PaiFixtureComposerMenu
signs_shot session-menu -PaiFixtureRoute session -PaiFixtureSessionActions
signs_shot quick-actions -PaiFixtureRoute quickActions
signs_shot quick-actions-more -PaiFixtureRoute quickActions -PaiFixtureQuickMore
signs_shot quick-actions-guest -PaiFixtureRoute quickActions -PaiFixtureRole guest
signs_shot quick-actions-editor -PaiFixtureRoute quickActions -PaiFixtureQuickEdit library -PaiFixtureQuickShortcuts
signs_shot quick-actions-add-link -PaiFixtureRoute quickActions -PaiFixtureQuickEdit addShortcut
signs_shot apps -PaiFixtureRoute apps
signs_shot apps-guest -PaiFixtureRoute apps -PaiFixtureRole guest
signs_shot help -PaiFixtureRoute settings -PaiFixtureSettingsCategory help
signs_shot settings -PaiFixtureRoute settings
signs_shot notifications -PaiFixtureRoute notifications
signs_shot reports -PaiFixtureRoute reports
# The Apps switcher over a session, through the Apps button's own path.
for look in light dark; do
  xcrun simctl ui "$udid" appearance "$look"
  screenshot "signs-$SIM_FAMILY-under-switcher-$look" -PaiFixtureRoute session
  curl -sS --max-time 5 -X POST "http://127.0.0.1:8765/apps/step?do=apps" > /dev/null || true
  sleep 3
  sim_screenshot "$udid" "artifacts/screen-signs-$SIM_FAMILY-switcher-$look.png"
  xcrun simctl terminate "$udid" "$bundle" || true
done
xcrun simctl ui "$udid" appearance dark
