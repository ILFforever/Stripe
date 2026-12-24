# Items: kinds, states and attributes

The rulebook for what each kind of item on the bar can be, which states it has,
and which preset keys (attributes) apply to it. Settings shows the same things:
the inspector only offers what applies to the selected item. The source of
truth is the code: `MTMR/ItemsParsing.swift` (keys), `MTMR/ItemStyle.swift`
(styling, on state, haptics), and the item classes in `MTMR/Widgets/`.

## The preset file

A bar is saved as a Stripe document: its own settings under `"bar"`, and its items under `"items"`.

```json
{ "stripe": 1,
  "bar": { "background": { "gradient": ["#5A1A73", "#0D3366"] }, "glassKeys": true },
  "items": [ … ] }
```

`"background"` is one of `{ "color": … }`, `{ "gradient": [left, right] }`, `{ "pattern": "stripes" | "grid" | "dots" | "carbon", "colors": [background, lines] }` or `{ "video": "name.mov", "pauseOnBattery": true }` (a file in Stripe's Backgrounds folder). `"styles"` holds named looks items share (see Linked styles below). `"glassKeys"` (Theme › Keys in Settings) draws every key as translucent glass so the background shows through; a key's own `"glass": true` or `false` (its Style tab's Background: Glass or Standard) overrides it. A plain list of items (MTMR's format) is still read, and is saved as a document from then on.

## Kinds

Every item is one of these. The kind decides which of the attribute groups
below apply.

| Kind | Types | What it is |
|---|---|---|
| **Button** | `staticButton`, `shellScriptTitledButton`, `appleScriptTitledButton`, `shortcut`; keys (`escape`, `delete`, `brightnessUp`/`Down`, `illuminationUp`/`Down`, `previous`, `next`, `volumeUp`/`Down`, `sleep`, `displaySleep`, `close`, `exitTouchbar`, `windowSnap`); readouts (`timeButton`, `cpu`, `gpu`, `performance` (CPU + GPU stacked), `disk`, `temperature`, `network`, `battery`, `weather`, `yandexWeather`, `currency`, `inputsource`, `music`, `claude`, `audioOutput`, `clipboard`, `bluetooth`) | A key you tap. Everything drawn as a single key is a button underneath, including the widgets. |
| **Toggle** | `dnd`, `nightShift`, `darkMode`, `mute`, `pomodoro`, `play`, `caffeinate`, `timer` | A button that knows its own on/off state. |
| **Popover** | `popover` | A button that expands into its `items` across the bar (e.g. a volume slider). Press and hold can slide its first slider without opening it. |
| **Slider** | `volume`, `brightness`, `keyboardBrightness` | A draggable level, with icons at the ends. |
| **Folder** | `group` | A key that opens its `items` as a sub-bar; a `close` item inside returns. |
| **Group** | `cluster` | Several items side by side on one shared background, always on the bar. |
| **Cards** | `cards` | A slot of `cards` (each a row of items) on one shared background; swiping slides to the next card, wrapping round. |
| **Strip** | `dock`, `upnext` | A scrolling row (apps, calendar events). Not a button. |
| **Gesture** | `swipe` | Not drawn; runs a command on a multi-finger swipe. |

## States

| State | Which kinds | When | Shown by |
|---|---|---|---|
| **Normal** | all | always | the item's own attributes |
| **Waiting** | shell script, AppleScript, and readouts that load (`cpu`, `currency`, `weather`, `inputsource`, `music`…) | before the first value arrives | hidden, then fades in (at most 2s) |
| **Pressed** | buttons, toggles, popovers | while a finger is on it | `pressedBackground`; haptic press buzz |
| **On** | toggles (built in); any button with an `activeWhen` rule | toggles: when their thing is on (see below); rule: while every part of the rule holds | the on-state attributes |
| **Hidden** | all | while the item's `when` rule doesn't hold | not on the bar (in a group: hidden in place; a group with nothing to show hides too) |
| **Empty** | group | no items yet | not on the bar; a drop target in Settings |

What "on" means for each toggle:

| Toggle | On while |
|---|---|
| `dnd` | Do Not Disturb is on |
| `nightShift` | Night Shift is on |
| `darkMode` | Dark Mode is on |
| `mute` | the sound is muted |
| `pomodoro` | a timer is running |
| `play` | something is playing |
| `caffeinate` | the Mac is kept awake |
| `timer` | the timer or stopwatch is running (or paused) |
| `shortcut` | its shortcut is running (a button that lights up) |

An `activeWhen` rule on a toggle replaces its built-in state.

`when` and `activeWhen` take the same keys, and each means "all of these hold":
`app` (names or bundle IDs, `|`-separated), `notApp`, `time` (`"09:00-18:00"`,
may wrap past midnight), `script` (holds while the command exits 0), `every`
(seconds between script checks, default 10). `when` decides whether the item
shows; `activeWhen` whether it's on.

## Attributes

✓ applies · — doesn't apply (ignored if set)

| Attribute group | Button | Toggle | Popover | Slider | Folder | Group | Cards | Strip | Gesture |
|---|---|---|---|---|---|---|---|---|---|
| Position and size | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | — |
| Visibility (`when`) | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Label (`title`, icon) | ✓ | ✓ | ✓ | knob only | ✓ | — | — | — | — |
| Key look | ✓ | ✓ | ✓ | — | — | ✓ (background and shape) | ✓ (background and shape) | — | — |
| Text styling | ✓ | ✓ | ✓ | — | — | — | — | — | — |
| Pressed color | ✓ | ✓ | ✓ | — | — | — | — | — | — |
| On state | with `activeWhen` | ✓ | with `activeWhen` | — | — | — | — | — | — |
| Haptics (press/release) | ✓ | ✓ | ✓ | — | — | per item inside | per item inside | — | — |
| Haptics (on/off feel) | with `activeWhen` | ✓ | with `activeWhen` | — | — | per item inside | per item inside | — | — |
| Haptics (detents) | — | — | — | ✓ | — | — | — | — | — |
| Actions | ✓ (see below) | ✓ (see below) | — | — | — | — | — | — | — |
| Contents (`items`) | — | — | ✓ | — | ✓ | ✓ | `cards`: a list of item lists | — | — |

Items inside a group, cards slot, folder or popover follow the same rules as on the bar,
except position (`align`), which only top-level items have.

### Position and size
- `align`: `left`, `center` (default) or `right`.
- `width`: points. Now Playing in the MTMR look is never narrower than 180.

### Label
- `title`: text. For script items, the script's output is the title.
- `symbol`: an SF Symbol name. `image`: `{ "filePath" | "base64": … }`. A symbol wins over an image.

### Key look
- `background`: a color (`"#RRGGBB"` or a system color name such as `green`). Unset: the standard gray key.
- `bordered: false`: no key at all (text or icon straight on the bar).
- `style: "pill"`, or `cornerRadius`: the key's shape (with a `background`).
- Groups also have `dividers`, `itemWidth` (a minimum per item), `spacing` and `padding`.

### Text styling
- `fontSize`, `fontWeight` (`ultralight` … `black`), `textColor`, `monospacedDigits`, and `iconColor` (the symbol's color).
- `textColor` only recolors the default white text. Colors a widget or script sets on purpose (e.g. ANSI colors) stay.

### Pressed color
- `pressedBackground`: the background while a finger is on the key.

### On state
Each applies only while the item is on. Anything left unset looks as it does when off.
- `activeWhen`: a rule that decides when it's on (see States). Built into toggles.
- `activeBackground`: the background.
- `activeSymbol`: a different SF Symbol, which replaces the item's own icon, including live ones like Mute's.
- `activeIconColor`: the icon's color. It also tints icons the item draws itself, e.g. Mute's speaker.
- `activeTextColor`: the text color.
- `activeTitle`: different text, e.g. `"Muted"`. It shows even when the key has no title while off.

### Haptics
All of these are subject to the Haptic Feedback switch in Stripe's menu-bar menu.
- `haptic`: when to buzz. `both` (default), `press`, `release` or `off`.
  - Default feel: a medium buzz on press and a soft tick on release.
  - A press held long enough to act (press-and-hold actions) always gives a strong buzz unless `off`.
- `hapticStrength`: `light`, `medium` (default) or `strong`, for the press. The release is always a soft tick.
- `hapticPattern`: `single`, `double` or `triple`.
- **On/off feel** (toggles, and items with `activeWhen`): the release buzz tells you what the tap did.
  - `hapticToggle: false` turns it off.
  - `hapticOnStrength` / `hapticOnPattern`: the buzz for turning on. Default: strong, single.
  - `hapticOffStrength` / `hapticOffPattern`: the buzz for turning off. Default: light, single.
  - It only plays when `haptic` includes release, and only if the state actually changes. It waits 1.5s for a toggle, or 4s for an `activeWhen` rule, since scripts can be slow.
- **Detents** (sliders): a tick at each mark while you drag, and a firm one at either end.
  - `hapticStep`: the spacing in percent, default 10.
  - `hapticStrength`: the tick's strength. Default: light.
  - `haptic: "off"`: no detents.
  - Only your own dragging and press-and-hold sliding tick; volume-key changes don't.
- **Hold to repeat** (brightness and volume up/down keys, and buttons whose tap sends those `hidKey`s): holding the key keeps stepping the level after 0.4s.
  - `holdStep`: each step in percent, default 5.
  - `holdRepeat: false`: a hold does nothing extra; only the tap steps.
  - Each step buzzes on a ramp: holding up goes light, medium, then strong; holding down goes strong, medium, then light; a new band every 4 steps. `haptic: "off"` silences it.
  - The system's brightness or volume overlay stays up while you hold. A key with a `longTap` action doesn't repeat.

### Actions
- `actions`: a list of `{ "trigger", "action", … }`.
  - Triggers: `singleTap`, `doubleTap`, `tripleTap`, `longTap`.
  - Actions: `shellScript`, `appleScript`, `openUrl`, `keyPress` (virtual key code), `hidKey` (media and system keys).
- **Keys with a fixed action ignore `actions`:** `escape`, `delete`, the brightness, keyboard-light, volume and media keys, `sleep`, `displaySleep`, `close`, `exitTouchbar`, and also `mute` and `play`.
- **Everything else adds your actions to its own:** plain buttons and scripts have none, so yours are all they do. On a widget or toggle (`dnd`, `nightShift`, `darkMode`, `battery`, `inputsource`…), a single tap runs its built-in action and yours.
- A double or triple tap makes single taps wait about 0.3s (0.4s with triple) to tell them apart.

### Type-specific
Each type's own keys (e.g. `refreshInterval`, `formatTemplate`, `showPercentage`, `pressAndHold`, `dividers`) are listed in its catalog entry in `MTMR/Editor/EditorModel.swift`, and shown first in its inspector.

**Designs.** Some types have built-in designs, picked on the Style tab: `"theme": "mtmr"` gives MTMR's classic look where it differs, and these take `"design"`:
- `performance`: `"chip"` (default), `"minimal"` or `"graph"`.
- `pomodoro`: `"icon"` (default), `"ready"`, `"stacked"` or `"pill"`.
- `music`: `"lines"` (default), `"progress"`, `"equalizer"`, `"player"` (previous, play/pause and next on the same key) or `"ring"`. Each shows "Not playing" when nothing is.

**Now Playing's controls.** `"tapOpens"` sets what a tap on `music` does: nothing extra (plays or pauses, the default), `"side"` (previous, play/pause and next slide out beside the key, and slide back after a few seconds or on another tap) or `"full"` (the controls open across the bar with the track's progress, and a back arrow at the item's end). A double tap and a press and hold are previous and next unless `"doubleTapDoes"` and `"holdDoes"` say otherwise: each is `"previous"`, `"next"`, `"playPause"`, `"side"`, `"full"` or `"nothing"` (a gesture set to nothing has no action, so a single tap doesn't wait for a possible double).

**Cards.** `{ "type": "cards", "cards": [[…], […]] }`. Drawn as a deck: the cards still to come sit behind the top one, each showing a thin edge on the right (up to two), and the last card dealt shows its edge on the left. Swipe left to deal the top card off the left side as the next one comes forward; swipe right to bring it back. The deck stops at its first and last card. Swipes are sideways only: the Touch Bar senses where a finger is along its length, not up or down. Options: `"direction": "up"` or `"down"` draws the cards behind below or above the top card instead of on the right (cards are a few points shorter to make room); it's still swiped sideways, the top card slides off to the left and the next one rises from below or above; `"loop": true` never runs out (the top card tucks behind to the back instead); `"remember"` (on by default) comes back to the card it was on after an app switch, a preset reload or a relaunch; `"rotate": 30` turns to the next card every 30 seconds, pausing after a touch; `"tick": false` the haptic when a card lands; `"dividers"`, `"itemWidth"`, `"spacing"` and `"padding"` lay out each card's row as in a group. The deck's look (`background`, `glass`, `glassTint`, `cornerRadius`, or `"bordered": false` for none, where the cards behind show only as hairline edges) applies to every card. A card is a list of items, or an object with settings of its own: `{ "items": […], "title": "Media", "when": {…}, "background": "#333333", "glass": true, "cornerRadius": 8 }`. Its title only names it in Settings; its `when` shows it only while that holds (the deck skips it otherwise); its look replaces the deck's for that card. Without `"width"` the slot is as wide as the card on top, and resizes as a swipe brings the next one forward; with a narrower one, a card starts at the left edge and is cut off on the right. A card whose items are all hidden is skipped, and the slot hides when none show. Items on a card sit on the card: a slider's gray row, a group's own key and a strip's black background are dropped unless the item sets a look of its own. A touch that starts on a slider or a scrolling strip (Dock, Up Next) moves that, not the deck. Swipe gestures and decks inside a card are left out. In Settings, Cards is under Containers in the library and starts empty: drop items on it on the bar canvas (into the front card; an empty deck makes its first card) or onto any card's picture in the inspector, which is how the cards behind get filled; drag a widget on the deck's front card on the bar canvas to take just that widget out (onto the bar, another container, or the library to remove it), or an item's row in the inspector for any card, select it to reorder, remove or add cards (each pictured as it shows on the bar), and open a card to edit its items. Selecting a card turns the deck on the bar to it. While a deck or a group is empty, its inspector offers a few starters (for a deck: media then toggles, system readouts, display keys; for a group: media, brightness, volume) that fill it in one click; nothing is added until you pick one.

**Pages.** Tapping `cpu`, `gpu` or `performance` opens its page (holding opens Activity Monitor) across the bar (the CPU page, the GPU page, or the unified one), like the battery's overview. `"panelTiles"` picks the tiles (`cpu`, `cores`, `graph`, `load`, `gpu`, `gpuDetail`, `gpuMemory`, `memory`, `apps`) and `"panelCloseSide"` which end the back button is at.

**Network page.** Holding `network` opens its page across the bar (`"holdOpens"`: `"details"` by default, `"settings"` for Network settings, or `"nothing"`). `"panelTiles"` picks the tiles (`signal`, `graph`, `speed`, `today` and `apps` by default; also `ping`, which asks the router and 1.1.1.1 every few seconds while the page is open, and `link`), `"panelGraphShows"` what the graph draws (`"speed"` or `"signal"`), `"panelGraphMinutes"` how far back it goes (1 to 60, 10 by default) and `"panelCloseSide"` which end the back button is at. The graph records while the item is on the bar. "Today" is everything the Mac's network ports carried since midnight, local traffic included; on the first day it counts from when Stripe first looked, unless the Mac was started that day. Top apps leaves out processes that aren't in an app, such as command line tools.

**Claude Code.** `claude` shows Claude Code's mascot, animated by what Claude is doing, with a short status (Ready, time working, Needs you, Done). Tapping it opens the Claude panel across the bar: Status (with ✓ Yes / ✕ No while Claude asks for permission, which press Return or Esc in the session), Commands (every slash command; a tap types it into the app running Claude) and Stats (plan usage, context, today's tokens). Holding jumps to the session's app. `"openWhenNeeded"` (default `true`) opens the panel by itself while Claude asks for permission; `"runCommands"` presses Return after typing a command; `"panelCloseSide"` as above. It needs Claude Code's hooks, which Settings installs (Claude Code Hooks › Connect); they're Claude Buddy's (MIT), shared with it. Apps that run Claude Code themselves (T3 Code, for one) work too: when they keep an account in a config folder of its own (`CLAUDE_CONFIG_DIR`, e.g. `~/.claude-work`), Settings lists that folder to connect as well, and Stats shows the account of the session the bar is about. Those apps answer permission prompts only with a click, so there the panel has Open, which brings the app forward, instead of Yes / No.

**Caffeinate.** `caffeinate` keeps the Mac awake while on, like the `caffeinate` command, and is lit while on. `"display"` (default `true`) keeps the screen on too; `false` only stops the Mac sleeping. `"minutes"` turns it off by itself after that long. `"design"` picks the look: `"today"` (default; a cup, and while on the key fills brown with a full cup), `"timeLeft"` (on with an auto-off, the time left sits beside the cup, "37m" or "1:05" from an hour, and the brown drains across the key as it runs out) or `"choose"` (a tap opens lengths across the bar: 30 min, 1 h, 2 h, Until off and While charging, which turns off when the Mac goes on battery; a hold switches on with no limit. On, the key is a brown pill with "Awake" and the time left, and a tap opens the time left, +30 min and Turn off; `"minutes"` isn't used). It stays on while the bar is rebuilt (app switches, preset reloads) and turns off when Stripe quits.

**Timer.** `timer` is a countdown and stopwatch, simpler than the Pomodoro. Tapping it while idle opens its lengths across the bar (`"presets"`, in minutes: `[5, 10, 15, 25, 45]` by default; Settings takes them as text, "5, 10, 15") with the last one used marked, and a Stopwatch (unless `"stopwatch": false`); picking one starts it. While running it shows a ring emptying and the time left (or the stopwatch's time). A tap while running or paused opens its controls: the time left, Pause or Resume, +1 min and Stop; a hold stops it. A countdown chimes when it ends and shows Done until tapped. `"design": "quiet"` drops the key and the ring: just the time while it runs, and its panels are plain strips. There's one timer: every timer key shows it, and it keeps going across app switches and preset reloads.

**Sound output.** `audioOutput` shows the current output device's icon (speakers, AirPods, headphones, a display…) and name. A tap lists every output across the bar, the current one lit, and picking one switches to it (alerts and sound effects follow); `"tap": "next"` steps to the next output instead. A hold does whichever the tap doesn't. `"showName": false` shows only the icon. `"design"` picks the key's and panel's look: `"today"` (default; icon and name, tiles captioned with the kind of output and IN USE), `"icon"` (just the icon; tiles of icon and name with the output in use first and lit blue, virtual and aggregate devices last after a divider, faded) or `"volume"` (the icon and a small meter of the volume; the panel's tiles end in a draggable volume slider for the output in use). Pairs with the volume slider.

**Disk space.** `disk` shows the startup disk's free space (`"show": "used"` for used), sitting on the bar like the CPU; it turns orange under 10% free and red under 5%. `"design"` picks the key's look: `"bar"` (default), the figure ("148 GB free", the unit smaller and gray) over a thin bar of how full the disk is, or `"ring"`, a small ring that fills as the disk fills beside the figure ("148 GB"). A tap opens a panel with a tile per mounted volume (its name, "148 GB free of 494" and a meter), an Eject tile for each removable or ejectable volume, and a Storage tile that opens Storage settings. `"path"` measures the disk holding that folder instead (e.g. `"/Volumes/Backup"`), and `"refreshInterval"` is in seconds (60 by default). Sizes count as Finder does, and free space includes what macOS can clear when it needs room.

**Clipboard history.** `clipboard` is a key that shows the last things copied as a strip across the bar (newest first; it scrolls when they don't fit). Tapping one pastes it into the app in front, by putting it back on the clipboard and pressing ⌘V (which needs the Accessibility permission); `"paste": false` only copies it. Each copy is drawn for what it holds: a link shows its site, a color (#0A84FF) its swatch, code or a command in mono, other text its first words; the caption says how long ago it was copied. Hold a copy to pin it: pinned copies come first, before a divider, and are saved between launches (the rest stays in memory only). Hold a pinned one to unpin it. Clear, at the end, empties the history. `"count"`: how many to show, 8 by default (up to 20). `"hand"`: `"left"` or `"right"`, the end of the bar the strip opens from, with its ✕ (for left- or right-handed use); by default it follows the key's position, left for keys on the left, right otherwise. Only text is kept, only in memory (never written to disk), and copies apps mark as passwords or temporary are skipped. The clipboard is checked a little more than once a second by its change count, which costs next to nothing.

**Window snapping.** `windowSnap` moves the front window: `"to": "left"` (default) or `"right"` fills that half of its screen, `"leftThird"`, `"centerThird"` or `"rightThird"` a third, `"topLeft"`, `"topRight"`, `"bottomLeft"` or `"bottomRight"` a quarter, `"center"` the middle (60% of the width, 70% of the height), `"full"` fills the screen (without full-screen mode, like the Window menu's Fill), and `"nextDisplay"` sends it to the next display to the right (wrapping round), keeping its place and share of the screen. `"to": "choose"` makes one layout key that opens a panel of every layout, each drawn as a tiny screen with its part filled (halves, thirds, quarters, fill, center, then next display); tapping one moves the window there. The panel opens from the key's end of the bar (`"align"`). Screens' usable areas leave out the menu bar and Dock. It needs the Accessibility permission, and asks for it when tapped without. The library's Window Snapping adds left, right, full and next display in a group; Window Layouts adds the layout key.

**Shortcuts.** `shortcut` runs the Apple Shortcut named in `"name"` (as `shortcuts run` does), lit while it runs. The key shows the shortcut's name unless it has a `"title"` (or an icon and an empty title). If the shortcut can't be found or fails, it beeps and shows a warning sign for a moment. `"design": "color"` fills the key with the shortcut's color (`"color"`, a hex color or a name; default the system purple #5E5CE6) and shows a glyph (`"symbol"`, an SF Symbol; default `bolt.fill`) beside the name in semibold, on a standard key rather than a pill. While it runs, the glyph turns into a spinner instead of the key lighting up; if it fails, the key goes gray with a red warning sign for three seconds.

**Screenshot.** `screenshot`'s tap opens macOS's Screenshot toolbar and its hold captures an area, unless `"tap"` and `"hold"` say otherwise: `"toolbar"`, `"area"`, `"window"` or `"screen"`. `"saveTo"` (`"clipboard"`, `"file"` or `"preview"`), `"delay"` (seconds) and `"sound"` apply to area, window and screen captures. With `"nativeBar"` (on by default) Stripe steps aside while a screenshot is being taken, so macOS's own screenshot controls show on the Touch Bar.

**Bluetooth batteries.** `bluetooth` shows the battery level of the connected Bluetooth device lowest on charge, with its icon (AirPods, mouse, keyboard…); a tap lists every connected device's level across the bar (AirPods as left, right and case). Levels turn orange at 20% and red at 10%. `"showLowest": false` shows only a headphones icon on the key. `"design"` picks the look: `"today"` (default); `"rings"`, like the Batteries widget on iPhone: the key is the lowest device's icon in a ring filled to its level (green, orange at 20%, red at 10%), with the % beside it only when low, and the panel has a ring tile per battery (Left, Right, Case, Mouse…); `"row"`: every device as a small icon over a dot in its level's color, and a tile per device (AirPods as "80 · 85 · case 40%"); `"bars"`: each battery as a short vertical level bar, plus the lowest's % when low, and panel tiles that lead with a bar; `"charging"`: like today, but a charging battery (the AirPods case, a Magic Mouse on its cable) takes the key with a green bolt, unless another is at 10% or below, and its tile reads "· CHARGING". Charging shows only where macOS reports it. Levels come from System Information, and for Apple's mice, keyboards and trackpads also from the I/O Registry, every `"refreshInterval"` seconds (300 by default) and on each tap. Devices that don't report a battery to macOS aren't listed.

**Temperature and fan.** `"design"` picks the key's and panel's look: `"today"` (default; thermometer, temperature, fan), `"thermal"` (the thermal state macOS reports, Normal to Critical, on a pill with the degrees beside it; the panel leads with it), `"gauge"` (an arc that fills and turns orange and red; panel tiles carry meters), `"history"` (a line of the last ten minutes; the panel adds a graph tile of CPU and SSD) or `"quiet"` (just the number, the fan only while it spins; the panel is one plain strip). `temperature` shows the CPU's temperature (`"show": "fan"` the fan's speed, `"both"` both), sitting on the bar like the CPU; it turns orange from 80 °C and red from 95 °C. A tap lists every reading across the bar: CPU, SSD, battery and each fan. `"units"`: `"celsius"` or `"fahrenheit"` (the system's choice by default); `"refreshInterval"` in seconds (5 by default). Readings come from private interfaces, read-only and without administrator rights: temperatures from the sensors macOS publishes as HID services (on Apple silicon the hottest CPU die sensor), fan speeds from the SMC. A reading a Mac doesn't offer shows "—"; a stopped fan (Apple silicon's often are) shows "Off".

## Linked styles
A look several items share, edited in one place. The preset names styles under `"styles"`, and an item uses one with `"useStyle"`:

```json
{ "stripe": 1,
  "styles": { "Accent": { "background": "#0A84FF", "cornerRadius": 15, "fontWeight": "semibold" } },
  "items": [ { "type": "staticButton", "title": "Deploy", "useStyle": "Accent" },
             { "type": "dnd", "useStyle": "Accent", "background": "#333333" } ] }
```

- Changing a style changes every item that uses it, inside groups, folders, popovers and cards too.
- Anything an item sets itself wins over its style (above, Do Not Disturb keeps its own background).
- A style holds looks: any of the item's attributes except what it is, holds, does and where it sits (`type`, `items`, `cards`, `actions`, `align`, `when`, `activeWhen`), which a style can't set.
- Each preset has its own styles; a per-app preset doesn't see the main preset's.
- In Settings, the Style tab's Linked Style box picks the item's style, makes a new one from the item's look (its look moves into the style), and renames or deletes it (items that used a deleted style keep only their own settings). Edit the style turns on the style's own Look and While on boxes below; changes there apply to every item using it.

## Precedence
1. **The preset beats defaults.** Anything set on an item wins over the built-in look (and, once themes land, over the theme).
2. **The item beats its linked style**: a style only fills in what the item leaves unset.
3. **On state beats normal**, only while on, and only for the attributes that are set.
4. **Pressed beats on**, while the finger is down: `pressedBackground` over `activeBackground`.
5. **`activeWhen` beats built-in state** on toggles.
6. **Global beats per-item** for haptics: the menu-bar switch turns everything off.

## Known gaps
- **Fixed-action keys** (e.g. `mute`, `play`) show an Actions section in Settings, but a preset action on them is ignored.
- **Dock and Up Next** are strips, not buttons, but the inspector still offers button styling for them. It does nothing there.
- **Folders** take a label and icon, but no key look, pressed color or haptics of their own. The items inside have their own.
