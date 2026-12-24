# Developing Stripe

Stripe is a fork of [MTMR](https://github.com/Toxblh/MTMR) that builds with only the
Xcode Command Line Tools. This covers building, testing without touching the Touch
Bar, and the conventions the code follows.

## Build and install

```sh
build-support/make-signing-identity.sh   # once per Mac (see "Signing" below)
make            # build build/Stripe.app for this Mac
make run        # build, then relaunch from build/
make install    # build, copy to /Applications, relaunch (use this day to day)
make universal  # arm64 + x86_64
make test       # build and run the unit tests
make BUILD=build-x   # build in build-x/ instead, e.g. for a second checkout or agent
```

Builds are incremental and parallel: swiftc recompiles only the files that
changed (and what depends on them), across all cores (`JOBS=` to override).
A clean build takes about 12s; a rebuild after an edit, about 2s. Per-file
objects live in `build/obj/<arch>/swift/`; `make clean` starts over.

`make universal` needs x86_64 Swift support libraries (e.g.
`libswiftCompatibility56.a`), which some Command Line Tools installs only ship
for Apple silicon; the link then fails with "fat file missing arch 'x86_64'".

The Makefile is the only build. Upstream's `MTMR.xcodeproj` (and its xcodebuild
release scripts) was removed: it listed 40 of the 100 sources, still linked
Sparkle, and couldn't be updated or checked without Xcode. CI runs `make test` and
`make universal`.

### Releases

GitHub Actions tests and builds every push (`.github/workflows`). A push to master
replaces the "Latest build" pre-release. To publish a version, push a tag; it sets the
app's version number too:

```sh
git tag v0.2.0 && git push origin v0.2.0
```

`build-support/release-notes.md` is the install text on every release.

### Tests

`make test` compiles the app's sources (all but `main.swift`) with `MTMRTests/*.swift`
into `build/StripeTests` and runs it. The tests use swift-testing (`import Testing`,
`@Test`, `#expect`), which ships with the Command Line Tools; XCTest doesn't. They
cover the preset parser and pure logic: anything that doesn't need the Touch Bar,
a window or the user's files. Don't touch `TouchBarController.shared` from a test:
it builds the bar.

### Signing

macOS ties privacy permissions (Accessibility, needed for media keys and other
simulated keys) to an app's code signature. Ad-hoc signatures change with every
build, so macOS would treat each build as a new app and ask again. The Makefile
signs with the self-signed "Stripe Local Signing" certificate when it exists, which
keeps the permission across rebuilds. Without it, builds fall back to ad-hoc.

### Toolchain notes

- SwiftUI's `@State` is a macro whose plugin ships only with Xcode, so it doesn't
  compile here. Views use `State<Value>` properties directly or an
  `ObservableObject` (see the note in `Editor/EditorFields.swift`).
- Asset-catalog images are copied as loose files (no `actool`); `main.swift`
  restores their template flag. Icons come from `build-support/make-icons.swift`.

## Where things are

| Path | What |
|---|---|
| `~/Library/Application Support/Stripe/items.json` | The main preset |
| `.../Stripe/apps/<bundle-id>.json` | Per-app presets |
| `MTMR/TouchBarController.swift` | Builds and shows the bar |
| `MTMR/BarItemFactory.swift` | Item definitions → the items on the bar |
| `MTMR/ItemsParsing.swift` | Preset JSON → item definitions |
| `MTMR/ItemStyle.swift` | Per-item styling, on-state and haptic keys |
| `ITEMS.md` | Rulebook: each kind of item, its states, and which keys apply |
| `MTMR/Conditions.swift` | `"when"` visibility conditions |
| `MTMR/Widgets/` | Items (battery, popover, mute, network…) |
| `MTMR/Editor/` | The Settings window (SwiftUI) |
| `MTMR/Theme.swift` | Colors/sizes for built-in chrome (start of theming) |

## Testing without touching the bar

Screenshot the Touch Bar at any time:

```sh
screencapture -b -x touchbar.png
```

Launch with debug hooks to drive the bar and editor from the command line:

```sh
STRIPE_DEBUG=1 /Applications/Stripe.app/Contents/MacOS/Stripe
```

Then post a distributed notification named `com.ilfforever.stripe.debug` whose
object is a command:

| Command | Does |
|---|---|
| `popover` | Expand the first popover |
| `group` | Open the first group (`group TITLE`: the folder titled TITLE) |
| `preset PATH` | Show the preset at PATH, leaving `items.json` alone |
| `dismiss` | Return to the main bar |
| `tap NAME` | Tap the first item whose identifier contains NAME (e.g. `tap battery`) |
| `double NAME`, `hold NAME` | Run the first matching item's double tap or long tap actions |
| `settings`, `settings close` | Open or close the Settings window (Stripe has a Dock icon while it's open) |
| `select N` | Select the Nth top-level item in Settings (`select N.M`: the Mth item inside it) |
| `pane NAME` | Show the Settings sidebar's `library` or `outline` |
| `search TEXT` | Type TEXT into the Settings sidebar's search |
| `press NAME` | Hold down the first button whose identifier or title contains NAME (shows its pressed color) |
| `release` | Let go of every held button |
| `battery` | Open the battery panel (`battery left`: back chevron on the left) |
| `network` | Open the network page (`network all`: every tile; `network offline`, `weak`, `wired`: pretend; `network off`: close it) |
| `add TYPE` | Add an item to the end of the center, like a library double-click (`add saved:<id>` for My Items) |
| `tab NAME` | Show an inspector tab: `item`, `style`, `behavior` or `advanced` |
| `cards next`, `cards prev` | Move every cards slot to its next or previous card, as a swipe would |
| `cards swipe DX DY [S] [X]` | A finger moving DX across (points) over S seconds (0.2), starting X points into each deck (its middle), through the decks' real touch handling: the swipe threshold, its speed, sliders keeping their own touches. DY is ignored by decks: the Touch Bar reports no vertical movement (every touch has the same height) |
| `cards drag N`, `cards release` | Hold every cards slot mid-drag at N points (negative pulls toward the next card), then let go |
| `cards state` | Log each cards slot's current card and where every card sits |

`STRIPE_SUPPORT_DIR=/some/folder` (with `STRIPE_DEBUG=1`) makes a run read and write its preset and
history there instead of in Application Support, so testing Settings can't touch your own preset.

`build-support/stripe-debug` sends any of these from a shell (in about a tenth of a
second), screenshots the bar, and reads the debug log back, so scripts and agents can
drive the bar and check what happened:

```sh
build-support/stripe-debug preset ~/test.json
build-support/stripe-debug cards swipe -120 0     # swipe every deck left
build-support/stripe-debug cards state            # log where each deck is
build-support/stripe-debug log 3                  # debug lines from the last 3 seconds
build-support/stripe-debug shot bar.png           # screenshot the Touch Bar
```

Debug output goes to the system log under the `com.ilfforever.stripe` subsystem (and
to stderr), so `log` works however Stripe was launched.

## Conventions

- Items that run background work (timers, processes, audio listeners) conform to
  `TearDownable` and stop it in `tearDown()`; the bar calls it when replacing them.
- Closures an item keeps (its actions, timers, schedulers, observers) capture it
  `[weak self]`. A strong capture is a cycle: the item is never freed, and its
  work runs on after every rebuild.
- Repeating work for the bar uses `RepeatingTimer` (RepeatingTimer.swift): it has a
  tolerance, stops while the displays sleep and fires on waking, and can tick on
  the minute. Shared samplers (`PerformanceStats`) run only while something holds
  a `use()` token.
- What must happen at a set time whether or not the bar can be seen (a countdown's
  end) uses `DeadlineTimer`, in the same file.
- Draw with the shared pieces: `Accent` and `Theme` for colors, `StripeReadout` for
  meters, rings and two-line titles, `BarPanel`, `PanelRow` and `PanelTile` for panels,
  `SliderBarItem` for sliders.
- Give items a `spokenName` (and `spokenReading` if they draw a reading) for VoiceOver;
  custom-drawn controls need an accessibility label.
- Only set an item's `image` or `minimumTitleWidth` when it changed: each set
  redraws or relays out the key, and polling items did it every second.
- Only one system-modal bar shows at a time, and `NSPopoverTouchBarItem` can't open
  from one, so sub-bars (groups, popovers) take over the main bar via
  `TouchBarController.showSubBar` / `restoreMainBar`.
- Match Apple's own Touch Bar controls. Adjust horizontal padding only (keys are
  always 30pt tall), and don't add margins at the bar's ends.

## Gotchas

Things that cost time to find out:

- **Never do slow work on the main thread.** Apple Events (ScriptingBridge),
  process walks and per-frame redraws froze the bar for seconds, or cost 20% CPU.
  Measure with `sample <pid> 10` and `ps -o time= -p <pid>` over 30s, and
  wakeups with `top -l 2 -stats pid,command,cpu,idlew -pid <pid>`.
- **What's playing comes from MediaRemote, via the perl helper.** Since macOS
  15.4 it only answers Apple-signed processes (see NowPlaying.swift). Don't go
  back to asking apps and browser tabs.
- **Frame changes through `animator()` don't animate on the Touch Bar.** The bar shows
  the end state at once. Animate a layer (e.g. the cards' `transform` animations) and
  set the final value directly.
- **Animate with Core Animation, not timers.** The battery's charging sweep is a
  layer animation; redrawing an NSImage 20 times a second was 20% CPU.
- **The Touch Bar ignores `contentTintColor`.** Tint an icon by drawing a copy
  (`NSImage.tinted`). Colored SF Symbols use hierarchical rendering, so filled
  symbols keep their glyph.
- **Haptics go through the trackpad's actuator.** It's found at runtime by
  `ActuationSupported`; the old hard-coded device IDs only covered 2016–2020 Macs.
- **Editor items get new ids whenever the preset reloads** (reopening Settings,
  undo). Anything keyed by id, like the bar's hit-testing frames, has to drop
  ids the document no longer has.
- **On macOS, SwiftUI `Menu` ignores custom label backgrounds.** For a styled
  button that opens a menu, use a `Button` that pops up an `NSMenu`
  (`ClosureMenuItem`).
- **The toolchain has no `@State` macro.** Use `State(initialValue:)` stored
  properties with `wrappedValue` (see EditorFields.swift).
- **Simulated input has limits.** CGEvent clicks reach AppKit and SwiftUI
  buttons, but not SwiftUI double-tap gestures or drags. Test those paths with
  debug hooks (`add`, `select`, `tab`), and let a person try the real gesture.
