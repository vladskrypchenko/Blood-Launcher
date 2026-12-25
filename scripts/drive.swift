import AppKit
import IOKit.pwr_mgt

// drive PID KEYCODE show [text] [png]   opens the panel, types, captures it, hides it
// drive PID KEYCODE launch QUERY...       runs the first result of each query
// drive PID KEYCODE latency N           times hotkey-to-window-on-screen, N times
let args = CommandLine.arguments
let pid = pid_t(args[1])!, hotkey = CGKeyCode(args[2])!, mode = args[3]
let source = CGEventSource(stateID: .privateState)

func post(_ key: CGKeyCode, _ flags: CGEventFlags = [], text: String? = nil) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)!
        event.flags = flags
        if let text { event.keyboardSetUnicodeString(stringLength: text.utf16.count, unicodeString: Array(text.utf16)) }
        event.post(tap: .cghidEventTap)
    }
}
func window() -> CGWindowID? {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
    let own = list.first { $0[kCGWindowOwnerPID as String] as? pid_t == pid
        && (($0[kCGWindowBounds as String] as? [String: Double])?["Width"] ?? 0) > 600 }
    return own?[kCGWindowNumber as String] as? CGWindowID
}
func wait(_ wanted: Bool, _ limit: Double = 2) -> Double? {
    let start = DispatchTime.now().uptimeNanoseconds
    while true {
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        if (window() != nil) == wanted { return ms }
        if ms > limit * 1000 { return nil }
        usleep(300)
    }
}
func toggle() { post(hotkey, [.maskAlternate]) }
// Keys go to whatever has the keyboard, so nothing may be typed unless the panel is really there.
func open() -> Double {
    toggle()
    guard let ms = wait(true) else { print("panel did not open, nothing typed"); exit(4) }
    return ms
}
func type(_ text: String) {
    for c in text {
        guard window() != nil else { print("panel closed while typing, stopped"); exit(4) }
        post(0, text: String(c)); usleep(40_000)
    }
}
func press(_ key: CGKeyCode) {
    guard window() != nil else { print("panel closed before a key, stopped"); exit(4) }
    post(key)
}
func waitIdle() -> Bool {
    for _ in 0..<80 {
        if CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) > 4 { return true }
        usleep(500_000)
    }
    return false
}

guard AXIsProcessTrusted() else { print("no accessibility permission"); exit(3) }
guard waitIdle() else { print("user is typing, skipped"); exit(2) }
if mode == "show" {
    print("shown_ms", open())
    usleep(300_000)
    if args.count > 4 { type(args[4]) }
    usleep(400_000)
    if args.count > 5, let id = window() {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", String(id), args[5]]; try! p.run(); p.waitUntilExit()
    }
    press(53)
    print("hidden_ms", wait(false) ?? -1)
} else if mode == "launch" {
    // For each query: types it, goes down and back up, presses Return.
    // The assertion count is the app's own "do not sleep" requests a moment later.
    for query in args[4...] {
        _ = open(); usleep(200_000)
        type(query)
        usleep(150_000); press(125); usleep(80_000); press(126); usleep(80_000); press(36)
        let hidden = wait(false) ?? -1
        usleep(400_000)
        var all: Unmanaged<CFDictionary>?
        IOPMCopyAssertionsByProcess(&all)
        let own = (all?.takeRetainedValue() as? [Int: [[String: Any]]])?[Int(pid)] ?? []
        print(query, "hidden_ms", hidden, "assertions", own.count)
    }
} else {
    let began = DispatchTime.now().uptimeNanoseconds
    var times: [Double] = [], hides: [Double] = [], misses = 0
    for _ in 0..<Int(args[4])! {
        if window() != nil { misses += 1; toggle(); _ = wait(false); usleep(200_000) }
        toggle(); guard let ms = wait(true) else { misses += 1; continue }
        times.append(ms); usleep(250_000)
        toggle(); if let ms = wait(false) { hides.append(ms) } else { misses += 1 }
        usleep(200_000)
    }
    for (name, list) in [("show", times.sorted()), ("hide", hides.sorted())] where !list.isEmpty {
        print(String(format: "%@ n=%d min=%.1f median=%.1f max=%.1f", name, list.count, list[0], list[list.count / 2], list.last!))
    }
    let click = [CGEventType.leftMouseDown, .rightMouseDown].map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min()!
    let ran = Double(DispatchTime.now().uptimeNanoseconds - began) / 1e9
    print("misses", misses, click < ran ? "(user clicked during the run)" : "")
}
