//
//  ShellScriptTouchBarItem.swift
//  MTMR
//
//  Created by bobr on 08/08/2019.
//  Copyright © 2019 Anton Palgunov. All rights reserved.
//
import Foundation

class ShellScriptTouchBarItem: CustomButtonTouchBarItem, TearDownable {
    private let interval: TimeInterval
    /// Set when the bar replaces this item (or its folder closes); stops the refresh loop.
    private var stopped = false
    private let source: String
    /// Runs this script's refreshes one at a time, without waiting for other items' scripts.
    private let queue: DispatchQueue
    private var forceHideConstraint: NSLayoutConstraint!
    
    struct ScriptResult: Decodable {
        var title: String?
        var image: Source?
    }

    init?(identifier: NSTouchBarItem.Identifier, source: SourceProtocol, interval: TimeInterval) {
        self.interval = interval
        self.source = source.string ?? "echo No \"source\""
        queue = ScriptQueues.queue(for: self.source)
        super.init(identifier: identifier, title: "")
        hideUntilFirstTitle()
        
        forceHideConstraint = view.widthAnchor.constraint(equalToConstant: 0)
        
        queue.async {
            self.refreshAndSchedule()
        }
    }
    
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func tearDown() {
        stopped = true
    }

    func refreshAndSchedule() {
        guard !stopped else { return }
        // Execute script and get result
        let scriptResult = execute(source)
        var rawTitle: String, image: NSImage?
        var json: Bool

        do {
            let decoder = JSONDecoder()
            let result = try decoder.decode(ScriptResult.self, from: scriptResult.data(using: .utf8)!)
            json = true
            rawTitle = result.title ?? ""
            image = result.image?.image
        } catch {
            json = false
            rawTitle = scriptResult
        }

        // Apply returned text attributes (if they were returned) to our result string
        let helper = AMR_ANSIEscapeHelper.init()
        helper.defaultStringColor = NSColor.white
        helper.font = "1".defaultTouchbarAttributedString.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        let title = NSMutableAttributedString.init(attributedString: helper.attributedString(withANSIEscapedString: rawTitle) ?? NSAttributedString(string: ""))
        title.addAttributes([.baselineOffset: 1], range: NSRange(location: 0, length: title.length))
        let newBackgoundColor: NSColor? = title.length != 0 ? title.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? NSColor : nil
        
        // Update UI
        DispatchQueue.main.async { [weak self, newBackgoundColor] in
            if (newBackgoundColor != self?.backgroundColor) { // performance optimization because of reinstallButton
                self?.backgroundColor = newBackgoundColor
            }
            self?.attributedTitle = title
            if json {
                self?.image = image
            }
            self?.forceHideConstraint.isActive = scriptResult == ""
        }
        
        // Schedule next update
        queue.asyncAfter(deadline: .now() + interval) { [weak self] in
            guard let self = self, !self.stopped else { return }
            self.refreshAndSchedule()
        }
    }
    
    func execute(_ command: String) -> String {
        let task = Process()
        if let shell = getenv("SHELL") {
            task.launchPath = String.init(cString: shell)
        } else {
            task.launchPath = "/bin/bash"
        }
        task.arguments = ["-c", command]
        
        let pipe = Pipe()
        task.standardOutput = pipe
        
        // kill process if it is over update interval
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) { [weak task] in
            task?.terminate()
        }
        
        task.launch()
        
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        var output: String = NSString(data: data, encoding: String.Encoding.utf8.rawValue) as String? ?? ""
        
        //always wait until task end or you can catch "task still running" error while accessing task.terminationStatus variable
        task.waitUntilExit()
        if (output == "" && task.terminationStatus != 0) {
            output = "error"
        }
        
        return output.replacingOccurrences(of: "\\n+$", with: "", options: .regularExpression)
    }
}

/// A serial queue per script, so a slow one only delays itself. Queues go by the
/// script's text rather than by item: when the bar is rebuilt while a script runs,
/// the new item's first run waits for the old one instead of overlapping it.
enum ScriptQueues {
    private static let lock = NSLock()
    /// Weakly held: a queue goes away with the last item using it.
    private static let queues = NSMapTable<NSString, DispatchQueue>.strongToWeakObjects()

    static func queue(for source: String) -> DispatchQueue {
        lock.lock()
        defer { lock.unlock() }
        if let queue = queues.object(forKey: source as NSString) { return queue }
        let queue = DispatchQueue(label: "mtmr.shellscript.item")
        queues.setObject(queue, forKey: source as NSString)
        return queue
    }
}

extension DispatchQueue {
    /// Scripts run by gestures (SwipeItem).
    static let shellScriptQueue = DispatchQueue(label: "mtmr.shellscript")
}
