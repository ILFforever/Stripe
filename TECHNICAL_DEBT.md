## Known issues

* **Settings bar: dragging sometimes lagged; to confirm by hand.** Profiled
  2026-12-22 by sending fake `NSDraggingInfo` moves to the AppKit views SwiftUI
  makes for drop targets, which does run the real drop delegates. Most of a swap's
  cost was the inspector and the library's tiles being rebuilt each time; they are
  now left alone during a drag (`ItemInspector.==`, `LibraryTiles`). Work per swap
  fell 32% (right section) and 51% (center), and stalls over a frame nearly went.
  Not the cause: the zones' `ScrollView`s (0-2%) and the chip frame preferences
  (once per swap). What's left is mostly the 0.15 s swap animation: if a real drag
  still stutters, try `ZoneDropDelegate.reposition` without `withAnimation`.

## Energy and correctness pass (2026-12-22)

Done (see the commits for evidence and details):

* `RepeatingTimer` / `BarActivity` (RepeatingTimer.swift): readout timers have
  tolerance, stop while the displays sleep or the session is switched out, and
  fire on waking. The clock ticks on the minute unless it shows seconds.
* Items that were never freed after a rebuild, so their work ran on forever:
  CPU (strong self in its hold action), weather, Yandex weather, currency and
  Up Next (strong self in `NSBackgroundActivityScheduler` blocks; weather also
  kept location updates on), Up Next's calendar observer, a network observer.
* `PerformanceStats` sampled CPU/GPU/memory every 2 s for the app's life after
  any CPU item appeared; it now runs only while something holds a `use()`.
* Polling items redrew every tick: DnD, Night Shift, Dark Mode, the CPU icon,
  the brightness slider. They now redraw on change. Dark Mode follows the
  system's appearance notification.
* Paused while the displays sleep: video background, Claude's 12–30 fps
  animation and session polling, netstat, the Screenshot toolbar check. The
  main bar's video also pauses while a folder, popover or panel (which plays
  its own copy) covers it.
* Crashes fixed: AppleScript returning an empty list, shell actions with a
  missing executable, weather/currency replies that aren't the expected
  JSON, CPU tick counters wrapping. Now Playing spun a thread when its helper
  exited. The items.json watcher stopped working after an atomic save.
* `make test` (swift-testing): 46 tests for the parser, conditions, the clock
  format check and `RepeatingTimer`. `MTMR.xcodeproj` removed; `make` is the
  only build.

Also done: item creation moved to `BarItemFactory`, with tests; countdowns end on
time with the displays asleep (`DeadlineTimer`); the remaining timers pause; Settings'
previews stop when its window can't be seen (`WindowVisibility`); each shell script has
its own queue; the network item follows the primary interface; weather asks for a
location only when it refreshes; widgets share their drawing, panels and accessibility.

Left:

* Items that start work in `init` (timers, `PerformanceStats.use()`, processes, audio
  listeners) aren't built in tests; they need that work started lazily, or a test mode.
  Clusters and cards take a `TouchBarController`, so they aren't either.
* Battery history keeps sampling (60 s) while the displays sleep, by design.

## TODOs

* try view controllers on `NSCustomTouchBarItem` instead of subclassing item itself
* try move away from enums when parse preset – enums are hard to extend
* find better way to hide bar items


### Roadmap

- [x] Create the first prototype with TouchBar in Storyboard
- [x] Put in stripe menu on startup the application
- [x] Find how to simulate real buttons like brightness, volume, night shift and etc.
- [x] Time in touchbar!
- [x] First the weather plugin
- [x] Find how to open full-screen TouchBar without the cross and stripe menu
- [x] Find how to add haptic feedback
- [x] Add icon and menu in StatusBar
- [x] Hide from Dock
- [x] Status menu: "preferences", "quit"
- [x] JSON or another approch for save preset, maybe in `~/Library/Application Support/MTMR/`
- [x] Custom buttons size, actions by click
- [x] Layout: [always left, NSSliderView for center, always right]
- [x] System for autoupdate (https://sparkle-project.org/)
- [ ] Overwrite default values from item types (e.g. title for brightness)
- [ ] Custom settings for paddings and margins for buttons
- [ ] XPC Service for scripts
- [ ] UI for settings
- [ ] Import config from BTT

Settings:

- [ ] Interface for plugins and export like presets
- [x] Startup at login
- [ ] Show on/off in Dock
- [ ] Show on/off in StatusBar
- [x] On/off Haptic Feedback

Maybe:

- [ ] Refactoring the application into packages (AppleScript, JavaScript? and Swift?)
