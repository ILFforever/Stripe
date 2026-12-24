//
//  BarItemFactory.swift
//  MTMR
//
//  Stripe: item definitions (from the preset) → the items on the bar, with the
//  preset's actions and look applied. TouchBarController decides which items to
//  build and shows them.
//

import Cocoa

extension ItemType {
    var identifierBase: String {
        switch self {
        case .staticButton(title: _):
            return "com.toxblh.mtmr.staticButton."
        case .appleScriptTitledButton(source: _):
            return "com.toxblh.mtmr.appleScriptButton."
        case .shellScriptTitledButton(source: _):
            return "com.toxblh.mtmr.shellScriptButton."
        case .timeButton(formatTemplate: _, timeZone: _, locale: _):
            return "com.toxblh.mtmr.timeButton."
        case .battery:
            return "com.toxblh.mtmr.battery."
        case .cpu:
            return "com.toxblh.mtmr.cpu."
        case .gpu:
            return "com.ilfforever.stripe.gpu."
        case .performance:
            return "com.ilfforever.stripe.performance."
        case .dock(autoResize: _, filter: _):
            return "com.toxblh.mtmr.dock"
        case .volume:
            return "com.toxblh.mtmr.volume"
        case .mute:
            return "com.ilfforever.stripe.mute."
        case .playPause:
            return "com.ilfforever.stripe.playPause."
        case .brightness(refreshInterval: _):
            return "com.toxblh.mtmr.brightness"
        case .keyboardBrightness(refreshInterval: _):
            return "com.toxblh.mtmr.keyboardBrightness"
        case .weather(interval: _, units: _, api_key: _, icon_type: _):
            return "com.toxblh.mtmr.weather"
        case .yandexWeather(interval: _):
            return "com.toxblh.mtmr.yandexWeather"
        case .currency(interval: _, from: _, to: _, full: _):
            return "com.toxblh.mtmr.currency"
        case .inputsource:
            return "com.toxblh.mtmr.inputsource."
        case .music:
            return "com.toxblh.mtmr.music."
        case .group(items: _):
            return "com.toxblh.mtmr.groupBar."
        case .popover:
            return "com.ilfforever.stripe.popover."
        case .cluster:
            return "com.ilfforever.stripe.cluster."
        case .cards:
            return "com.ilfforever.stripe.cards."
        case .nightShift:
            return "com.toxblh.mtmr.nightShift."
        case .dnd:
            return "com.toxblh.mtmr.dnd."
        case .pomodoro:
            return PomodoroBarItem.identifier
        case .network:
            return NetworkBarItem.identifier
        case .darkMode:
            return DarkModeBarItem.identifier
        case .swipe(direction: _, fingers: _, minOffset: _, sourceApple: _, sourceBash: _):
            return "com.toxblh.mtmr.swipe."
        case .upnext(from: _, to: _, maxToShow: _, autoResize: _):
            return "com.connorgmeehan.mtmrup.next."
        case .claude:
            return "com.ilfforever.stripe.claude."
        case .caffeinate:
            return "com.ilfforever.stripe.caffeinate."
        case .timer:
            return "com.ilfforever.stripe.timer."
        case .audioOutput:
            return "com.ilfforever.stripe.audioOutput."
        case .disk:
            return "com.ilfforever.stripe.disk."
        case .clipboard:
            return "com.ilfforever.stripe.clipboard."
        case .shortcut:
            return "com.ilfforever.stripe.shortcut."
        case .bluetooth:
            return "com.ilfforever.stripe.bluetooth."
        case .temperature:
            return "com.ilfforever.stripe.temperature."
        }
    }
}

struct BarItemFactory {
    /// The bar the items are for. Groups and cards build their own items through
    /// it, so without one (in tests) those two kinds aren't built.
    weak var bar: TouchBarController?

    func createItem(forIdentifier identifier: NSTouchBarItem.Identifier, definition item: BarItemDefinition) -> NSTouchBarItem? {
        // The item's own look (MTMR or Stripe), for everything it builds now; items
        // built inside another (a group's) take their parent's unless they set one.
        let outer = Theme.building
        if case let .theme(name)? = item.additionalParameters[.theme] { Theme.building = Theme.named(name) }
        defer { Theme.building = outer }
        var barItem: NSTouchBarItem!
        switch item.type {
        case let .staticButton(title: title):
            barItem = CustomButtonTouchBarItem(identifier: identifier, title: title)
        case let .appleScriptTitledButton(source: source, refreshInterval: interval, alternativeImages: alternativeImages):
            barItem = AppleScriptTouchBarItem(identifier: identifier, source: source, interval: interval, alternativeImages: alternativeImages)
        case let .shellScriptTitledButton(source: source, refreshInterval: interval):
            barItem = ShellScriptTouchBarItem(identifier: identifier, source: source, interval: interval)
        case let .timeButton(formatTemplate: template, timeZone: timeZone, locale: locale):
            barItem = TimeTouchBarItem(identifier: identifier, formatTemplate: template, timeZone: timeZone, locale: locale)
        case var .battery(options):
            // The panel's back chevron defaults to the battery item's side of the bar.
            if options.panel.closeSide == nil { options.panel.closeSide = item.align == .left ? .left : .right }
            barItem = BatteryBarItem(identifier: identifier, options: options)
        case let .cpu(refreshInterval: refreshInterval, panel: panel):
            barItem = CPUBarItem(identifier: identifier, refreshInterval: refreshInterval, panel: panel.onSide(of: item))
        case let .gpu(refreshInterval: refreshInterval, panel: panel):
            barItem = GPUBarItem(identifier: identifier, refreshInterval: refreshInterval, panel: panel.onSide(of: item))
        case let .performance(design: design, panel: panel):
            barItem = PerformanceBarItem(identifier: identifier, design: design, panel: panel.onSide(of: item))
        case let .dock(autoResize: autoResize, filter: regexString):
            if let regexString = regexString {
                guard let regex = try? NSRegularExpression(pattern: regexString, options: []) else {
                    barItem = CustomButtonTouchBarItem(identifier: identifier, title: "Bad regex")
                    break
                }
                barItem = AppScrubberTouchBarItem(identifier: identifier, autoResize: autoResize, filter: regex)
            } else {
                barItem = AppScrubberTouchBarItem(identifier: identifier, autoResize: autoResize)
            }
        case .mute:
            barItem = MuteBarItem(identifier: identifier)
        case let .playPause(litWhilePlaying, player):
            if let player = player { MusicPlayer.preferred = player }
            barItem = PlayPauseBarItem(identifier: identifier, litWhilePlaying: litWhilePlaying)
        case .volume:
            if case let .image(source)? = item.additionalParameters[.image] {
                barItem = VolumeViewController(identifier: identifier, image: source.image)
            } else {
                barItem = VolumeViewController(identifier: identifier)
            }
        case let .brightness(refreshInterval: interval):
            if case let .image(source)? = item.additionalParameters[.image] {
                barItem = BrightnessViewController(identifier: identifier, refreshInterval: interval, image: source.image)
            } else {
                barItem = BrightnessViewController(identifier: identifier, refreshInterval: interval)
            }
        case let .keyboardBrightness(refreshInterval: interval):
            if case let .image(source)? = item.additionalParameters[.image] {
                barItem = KeyboardLightSlider(identifier: identifier, refreshInterval: interval, image: source.image)
            } else {
                barItem = KeyboardLightSlider(identifier: identifier, refreshInterval: interval)
            }
        case let .weather(interval: interval, units: units, api_key: api_key, icon_type: icon_type):
            barItem = WeatherBarItem(identifier: identifier, interval: interval, units: units, api_key: api_key, icon_type: icon_type)
        case let .yandexWeather(interval: interval):
            barItem = YandexWeatherBarItem(identifier: identifier, interval: interval)
        case let .currency(interval: interval, from: from, to: to, full: full):
            barItem = CurrencyBarItem(identifier: identifier, interval: interval, from: from, to: to, full: full)
        case .inputsource:
            barItem = InputSourceBarItem(identifier: identifier)
        case let .music(interval: interval, disableMarquee: disableMarquee, design: design, tapOpens: tapOpens, gestures: gestures,
                        player: player):
            if let player = player { MusicPlayer.preferred = player }
            // The controls panel's back chevron sits at the item's end of the bar.
            let closeSide: Align = item.align == .left ? .left : .right
            if design == .player, Theme.current.stripeWidgets {
                barItem = MiniPlayerBarItem(identifier: identifier, tapOpens: tapOpens, closeSide: closeSide)
            } else {
                barItem = MusicBarItem(identifier: identifier, interval: interval, disableMarquee: disableMarquee,
                                       design: design, tapOpens: tapOpens, gestures: gestures, closeSide: closeSide)
            }
        case let .group(items: items):
            barItem = GroupBarItem(identifier: identifier, items: items)
        case let .popover(items: items, pressAndHold: pressAndHold, autoClose: autoClose, liveIcon: liveIcon):
            barItem = PopoverBarItem(identifier: identifier, items: items, pressAndHold: pressAndHold, autoClose: autoClose,
                                     align: item.align, liveIcon: liveIcon)
        case let .cluster(items: items, options: options):
            guard let bar = bar else { return nil }
            barItem = ClusterBarItem(identifier: identifier, items: items, options: options, definition: item, bar: bar)
        case let .cards(cards: cards, options: options):
            guard let bar = bar else { return nil }
            barItem = CardsBarItem(identifier: identifier, cards: cards, options: options, definition: item, bar: bar)
        case .nightShift:
            barItem = NightShiftBarItem(identifier: identifier)
        case .dnd:
            barItem = DnDBarItem(identifier: identifier)
        case let .caffeinate(display, minutes, design):
            barItem = CaffeinateBarItem(identifier: identifier, display: display, minutes: minutes, design: design,
                                        closeSide: item.align == .left ? .left : .right)
        case let .timer(presets, stopwatch, design):
            // The lengths open across the bar with the back chevron at the item's end.
            barItem = TimerBarItem(identifier: identifier, presets: presets, stopwatch: stopwatch, design: design,
                                   closeSide: item.align == .left ? .left : .right)
        case let .audioOutput(tap, showName, design):
            barItem = AudioOutputBarItem(identifier: identifier, tap: tap, showName: showName, design: design,
                                         closeSide: item.align == .left ? .left : .right)
        case let .disk(path, show, design, refreshInterval):
            barItem = DiskBarItem(identifier: identifier, path: path, show: show, design: design, refreshInterval: refreshInterval,
                                  closeSide: item.align == .left ? .left : .right)
        case let .clipboard(count, paste, hand):
            barItem = ClipboardBarItem(identifier: identifier, count: count, paste: paste,
                                       closeSide: hand ?? (item.align == .left ? .left : .right))
        case let .shortcut(name, design, color):
            barItem = ShortcutBarItem(identifier: identifier, name: name, design: design, color: color)
        case let .bluetooth(showLowest, design, refreshInterval):
            barItem = BluetoothBarItem(identifier: identifier, showLowest: showLowest, design: design, refreshInterval: refreshInterval,
                                       closeSide: item.align == .left ? .left : .right)
        case let .temperature(show, design, fahrenheit, refreshInterval):
            barItem = TemperatureBarItem(identifier: identifier, show: show, design: design, fahrenheit: fahrenheit,
                                         refreshInterval: refreshInterval, closeSide: item.align == .left ? .left : .right)
        case var .claude(options):
            // The panel's back chevron defaults to the item's side of the bar.
            if options.closeSide == nil { options.closeSide = item.align == .left ? .left : .right }
            barItem = ClaudeBarItem(identifier: identifier, options: options)
        case let .pomodoro(workTime: workTime, restTime: restTime, design: design):
            barItem = PomodoroBarItem(identifier: identifier, workTime: workTime, restTime: restTime, design: design)
        case var .network(options):
            // The page's back chevron defaults to the item's side of the bar.
            if options.panel.closeSide == nil { options.panel.closeSide = item.align == .left ? .left : .right }
            barItem = NetworkBarItem(identifier: identifier, options: options)
        case .darkMode:
            barItem = DarkModeBarItem(identifier: identifier)
        case let .swipe(direction: direction, fingers: fingers, minOffset: minOffset, sourceApple: sourceApple, sourceBash: sourceBash):
            barItem = SwipeItem(identifier: identifier, direction: direction, fingers: fingers, minOffset: minOffset, sourceApple: sourceApple, sourceBash: sourceBash)
        case let .upnext(from: from, to: to, maxToShow: maxToShow, autoResize: autoResize):
            barItem = UpNextScrubberTouchBarItem(identifier: identifier, interval: 60, from: from, to: to, maxToShow: maxToShow, autoResize: autoResize)
        }

        // The preset's actions replace the item's own for the same trigger (e.g. a
        // single-tap action on the battery replaces switching to time remaining).
        if let button = barItem as? CustomButtonTouchBarItem {
            var triggers = Set(item.actions.map { $0.trigger })
            if case .none = item.legacyAction {} else { triggers.insert(.singleTap) }
            if case .none = item.legacyLongAction {} else { triggers.insert(.longTap) }
            button.actions.removeAll { triggers.contains($0.trigger) }
        }
        if let action = self.action(forItem: item), let item = barItem as? CustomButtonTouchBarItem {
            item.actions.append(ItemAction(trigger: .singleTap, action))
        }
        if let longAction = self.longAction(forItem: item), let item = barItem as? CustomButtonTouchBarItem {
            item.actions.append(ItemAction(trigger: .longTap, longAction))
        }
        
        if let touchBarItem = barItem as? CustomButtonTouchBarItem {
            for action in item.actions {
                touchBarItem.actions.append(ItemAction(trigger: action.trigger, self.closure(for: action)))
            }
            // Brightness and volume keys keep stepping while held.
            for action in item.actions where action.trigger == .singleTap {
                if case let .hidKey(keycode) = action.value { touchBarItem.holdRepeat = HoldRepeat(hidKey: keycode) }
            }
        }
        if case let .bordered(bordered)? = item.additionalParameters[.bordered], let item = barItem as? CustomButtonTouchBarItem {
            item.isBordered = bordered
        }
        if case let .background(color)? = item.additionalParameters[.background], let item = barItem as? CustomButtonTouchBarItem {
            item.backgroundColor = color
        }
        if case let .glass(glass)? = item.additionalParameters[.glass], let item = barItem as? CustomButtonTouchBarItem {
            item.glass = glass
        }
        if case let .glassTint(tint)? = item.additionalParameters[.glassTint], let item = barItem as? CustomButtonTouchBarItem {
            item.glassTint = tint
        }
        // The Mini player isn't a button, but takes the same key look.
        if let mini = barItem as? MiniPlayerBarItem {
            if case let .bordered(bordered)? = item.additionalParameters[.bordered] { mini.setKeyLook(bordered: bordered) }
            if case let .background(color)? = item.additionalParameters[.background] { mini.setKeyLook(background: color) }
            if case let .glass(glass)? = item.additionalParameters[.glass] { mini.setKeyLook(glass: glass) }
            if case let .glassTint(tint)? = item.additionalParameters[.glassTint] { mini.setKeyLook(glassTint: tint) }
        }
        if case var .width(value)? = item.additionalParameters[.width], let widthBarItem = barItem as? CanSetWidth {
            if barItem is MusicBarItem { value = max(value, MusicBarItem.minimumWidth) }
            widthBarItem.setWidth(value: value)
        }
        if case let .image(source)? = item.additionalParameters[.image], let item = barItem as? CustomButtonTouchBarItem {
            item.image = source.image
        }
        if case let .style(style)? = item.additionalParameters[.style] {
            (barItem as? HasSliderDetents)?.detents.style = style.haptic
            if let item = barItem as? CustomButtonTouchBarItem {
                item.style = style
            } else if let item = barItem as? NSPopoverTouchBarItem, let symbolImage = style.symbolImage {
                item.collapsedRepresentationImage = symbolImage
            }
        }
        if let button = barItem as? CustomButtonTouchBarItem {
            StripeKeys.nameKey(button, definition: item)
            if Theme.current.restyledKeys { StripeKeys.apply(to: button, definition: item) }
        }
        if case let .image(source)? = item.additionalParameters[.image], let item = barItem as? NSPopoverTouchBarItem {
            item.collapsedRepresentationImage = source.image
        }
        if case let .title(value)? = item.additionalParameters[.title] {
            if let item = barItem as? NSPopoverTouchBarItem {
                item.collapsedRepresentationLabel = value
            } else if let item = barItem as? CustomButtonTouchBarItem {
                item.title = value
            }
        }
        return barItem
    }

    func closure(for action: Action) -> (() -> Void)? {
        if case let .shellScript(_, parameters) = action.value,
           parameters.last?.trimmingCharacters(in: .whitespaces).isEmpty ?? true {
            return nil // e.g. an action just added in Settings, before a command is typed
        }
        return closure(for: action.value)
    }

    func action(forItem item: BarItemDefinition) -> (() -> Void)? {
        closure(for: item.legacyAction.value)
    }

    func longAction(forItem item: BarItemDefinition) -> (() -> Void)? {
        closure(for: item.legacyLongAction.value)
    }

    /// What tapping (or holding) does, for an action from the preset. Slow work
    /// (AppleScript) runs off the main thread, so the bar doesn't freeze.
    func closure(for value: Action.Value) -> (() -> Void)? {
        switch value {
        case let .hidKey(keycode: keycode):
            if keycode == NX_KEYTYPE_PLAY { return { MusicPlayer.playPause() } }
            return { AccessibilityPermission.requestIfNeeded(); HIDPostAuxKey(keycode) }
        case let .keyPress(keycode: keycode):
            return { AccessibilityPermission.requestIfNeeded(); GenericKeyPress(keyCode: CGKeyCode(keycode)).send() }
        case let .appleScript(source: source):
            guard let appleScript = source.appleScript else {
                print("cannot create apple script for \(value)")
                return {}
            }
            return {
                DispatchQueue.appleScriptQueue.async {
                    var error: NSDictionary?
                    appleScript.executeAndReturnError(&error)
                    if let error = error {
                        print("error \(error) when running \(value)")
                    }
                }
            }
        case let .shellScript(executable: executable, parameters: parameters):
            return {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: executable)
                task.arguments = parameters
                // (launch() raised an Objective-C exception, which quit the app,
                // when the executable didn't exist.)
                do { try task.run() } catch { NSLog("Stripe: couldn't run \(executable): \(error)") }
            }
        case let .openUrl(url: url):
            return {
                if let url = URL(string: url), NSWorkspace.shared.open(url) {
                    #if DEBUG
                        print("URL was successfully opened")
                    #endif
                } else {
                    print("error", url)
                }
            }
        case let .custom(closure: closure):
            return closure
        case .none:
            return nil
        }
    }
}

/// The legacy "action" / "longAction" keys as the same actions "actions" holds.
extension LegacyActionType {
    var value: Action.Value {
        switch self {
        case .none: return .none
        case let .hidKey(keycode): return .hidKey(keycode: keycode)
        case let .keyPress(keycode): return .keyPress(keycode: keycode)
        case let .appleScript(source): return .appleScript(source: source)
        case let .shellScript(executable, parameters): return .shellScript(executable: executable, parameters: parameters)
        case let .custom(closure): return .custom(closure: closure)
        case let .openUrl(url): return .openUrl(url: url)
        }
    }
}

extension LegacyLongActionType {
    var value: Action.Value {
        switch self {
        case .none: return .none
        case let .hidKey(keycode): return .hidKey(keycode: keycode)
        case let .keyPress(keycode): return .keyPress(keycode: keycode)
        case let .appleScript(source): return .appleScript(source: source)
        case let .shellScript(executable, parameters): return .shellScript(executable: executable, parameters: parameters)
        case let .custom(closure): return .custom(closure: closure)
        case let .openUrl(url): return .openUrl(url: url)
        }
    }
}
