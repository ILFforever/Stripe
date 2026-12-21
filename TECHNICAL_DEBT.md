## Known issues

* **Settings bar: dragging sometimes lags.** Reordering on the editor bar
  (e.g. dragging uptime back and forth past the IP or network-speed items)
  occasionally stutters. Ordering itself works. Already ruled out or fixed:
  the swap-back loop between items of different widths (positions now come
  from pointer vs. item midpoints, per section: `ZoneDropDelegate`), redundant
  `@Published` writes (`EditorSession.set`), the inspector and library
  redrawing on every reorder, saves/bar reloads mid-drag (`holdsSaves`), and
  the 0.5s snapshot refresh (paused while dragging). Next suspects: the
  animated relayout of the horizontal `ScrollView` zones, and the
  `GeometryReader` preference pass on every chip during that animation.

  Not reproduced or profiled yet (2026-12-22): simulated drags don't reach
  SwiftUI's drop delegates, and the live app wasn't sampled. What the code
  shows, as experiments to try in this order (all in `BarCanvas.swift`):
  1. Each swap is `withAnimation(.easeInOut(duration: 0.15)) { document.place }`
     in `ZoneDropDelegate.reposition`, and `place` publishes `document.items`,
     which every view observing the document recomputes. A drag across several
     items starts a new 0.15 s animation per swap, each restarting the last.
     Try the swap without `withAnimation` first: if the stutter goes, the cost
     is the animated relayout, not the model.
  2. The left and right zones are `ScrollView(.horizontal)` with
     `.fixedSize(horizontal: true)`: a scroll view sized to its content never
     scrolls, but still measures its content twice on every layout. A plain
     `HStack` there (keeping `.coordinateSpace(name: align)`) removes a nested
     scroll view from each relayout during the animation.
  3. Every chip has its own `GeometryReader` background reporting
     `ChipFramesKey`, merged into one dictionary per layout pass, and
     `onPreferenceChange` rewrites both frame dictionaries for every chip.
     `anchorPreference(key:value: .bounds)` per chip, resolved once in an
     `overlayPreferenceValue`, is lighter; or skip unchanged frames.
  4. Instruments' SwiftUI template (needs Xcode) would settle it: look for
     body recomputations of `SettingsView`/`BarCanvas` per pointer move.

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
  animation and session polling, netstat, the Screenshot toolbar check.
* Crashes fixed: AppleScript returning an empty list, shell actions with a
  missing executable, weather/currency replies that aren't the expected
  JSON, CPU tick counters wrapping. Now Playing spun a thread when its helper
  exited. The items.json watcher stopped working after an atomic save.
* `make test` (swift-testing): 46 tests for the parser, conditions, the clock
  format check and `RepeatingTimer`. `MTMR.xcodeproj` removed; `make` is the
  only build.

Left:

* **Extract item creation from `TouchBarController`** into its own type
  (`BarItemFactory`: `createItem`, `identifierBase`, the action closures), with
  tests that build each item type from JSON and check its class and keys. Not
  done yet because new item types were being added to that switch at the same
  time; do it when no one else is editing `TouchBarController.swift`. Items
  that start work in `init` (timers, `PerformanceStats.use()`, processes) will
  need that work started lazily (or a test mode) before tests can build them.
* Timers not yet on `RepeatingTimer` (they keep running while the displays
  sleep): Disk (5 s), Clipboard history (0.75 s), Timer/Pomodoro ticks while
  running, cards auto-rotation, the battery and performance panels while open,
  battery history (60 s, by design).
* A sub-bar (folder, popover, panel) gets its own `BarBackgroundView`; with a
  video background the main bar's player keeps decoding underneath it, so two
  videos play. Pause the main bar's video in `showSubBar` and resume it in
  `restoreMainBar`.
* Settings' CPU page preview (`PerformancePanelPreviewModel.shared`) keeps its
  `PerformancePanelContent` after Settings closes, and with it a
  `PerformanceStats.use()`; it should drop `content` in `stop()`.
* `ShellScriptTouchBarItem`s share one serial queue: one slow script delays
  every other script item. The network item reads `en0` only.
* Weather keeps continuous location updates while on the bar; significant-change
  updates would do.

## TODOs

* try view controllers on `NSCustomTouchBarItem` instead of subclassing item itself
* try move away from enums when parse preset – enums are hard to extend
* find better way to hide bar items
* extract bar items creating from TouchBarController to separate class, cover with tests (plan above)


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
