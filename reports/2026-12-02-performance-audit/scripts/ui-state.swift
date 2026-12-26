import AppKit
import ApplicationServices
import Carbon

func fail(_ message: String) -> Never {
    fputs(message + "\n", stderr)
    exit(1)
}

func writeJSON(_ value: Any) throws {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
}

func attribute(_ element: AXUIElement, _ key: String) -> AnyObject? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else {
        return nil
    }
    return value
}

func elementAttribute(_ element: AXUIElement, _ key: String) -> AXUIElement? {
    guard let value = attribute(element, key), CFGetTypeID(value) == AXUIElementGetTypeID() else {
        return nil
    }
    return (value as! AXUIElement)
}

func reportWindows(_ pid: pid_t) throws {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    let windows = list.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid }
    let attributes = [kCGWindowNumber, kCGWindowLayer, kCGWindowBounds, kCGWindowName, kCGWindowAlpha]
        .map { $0 as String }
    try writeJSON(["epoch": Date().timeIntervalSince1970, "pid": pid,
                   "frontmost": NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                   "windows": windows.map { window in window.filter { attributes.contains($0.key) } }])
}

func waitForMenu(path: String, timeout: TimeInterval, launchArguments: [String]) throws {
    let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
    let start = ProcessInfo.processInfo.systemUptime
    let epoch = Date().timeIntervalSince1970
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    configuration.activates = false
    configuration.arguments = launchArguments
    if ProcessInfo.processInfo.environment["HAGIMI_AUDIT_MALLOC_STACK_LOGGING"] == "1" {
        configuration.environment = ["MallocStackLogging": "1"]
    }
    NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    var target: NSRunningApplication?
    var ready = false
    repeat {
        target = NSWorkspace.shared.runningApplications.first {
            $0.bundleURL?.standardizedFileURL.resolvingSymlinksInPath() == url
        }
        if let target {
            let app = AXUIElementCreateApplication(target.processIdentifier)
            AXUIElementSetMessagingTimeout(app, 0.1)
            if let menu = elementAttribute(app, "AXExtrasMenuBar"),
               let items = attribute(menu, kAXChildrenAttribute) as? [AXUIElement], !items.isEmpty {
                ready = true
                break
            }
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
    } while ProcessInfo.processInfo.systemUptime - start < timeout

    try writeJSON(["pid": target?.processIdentifier ?? 0, "menu_ready": ready,
                   "elapsed_s": ProcessInfo.processInfo.systemUptime - start,
                   "start_epoch": epoch, "observed_epoch": Date().timeIntervalSince1970, "app": url.path])
    if !ready { exit(2) }
}

func pressShortcut(key: CGKeyCode, carbonModifiers: Int) {
    let flags: CGEventFlags = [
        (Int(cmdKey), CGEventFlags.maskCommand), (Int(optionKey), .maskAlternate),
        (Int(shiftKey), .maskShift), (Int(controlKey), .maskControl)
    ].reduce([]) { flags, entry in
        carbonModifiers & entry.0 == 0 ? flags : flags.union(entry.1)
    }
    for keyDown in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: keyDown)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        usleep(50_000)
    }
}

let args = CommandLine.arguments
guard args.count > 1 else { fail("用法: ui-state ready 应用路径 秒数 | windows PID | quit PID | close PID | activate PID | shortcut 键码 Carbon修饰键") }

switch args[1] {
case "ready":
    guard args.count >= 4, let timeout = Double(args[3]), timeout > 0 else { fail("缺少应用路径或时限") }
    try waitForMenu(path: args[2], timeout: timeout, launchArguments: Array(args.dropFirst(4)))
case "shortcut":
    guard args.count == 4, let key = CGKeyCode(args[2]), let flags = Int(args[3]) else { fail("缺少有效键码和修饰键") }
    pressShortcut(key: key, carbonModifiers: flags)
case "windows", "quit", "close", "activate", "menu", "menu-activate":
    guard args.count == 3, let pid = pid_t(args[2]) else { fail("缺少有效 PID") }
    switch args[1] {
    case "windows":
        try reportWindows(pid)
    case "quit":
        guard NSRunningApplication(processIdentifier: pid)?.terminate() == true else {
            fail("无法请求退出 \(pid)")
        }
    case "activate":
        guard NSRunningApplication(processIdentifier: pid)?.activate() == true else {
            fail("无法激活 \(pid)")
        }
    case "menu", "menu-activate":
        let app = AXUIElementCreateApplication(pid)
        guard let menu = elementAttribute(app, "AXExtrasMenuBar"),
              let items = attribute(menu, kAXChildrenAttribute) as? [AXUIElement] else {
            fail("无法读取状态项")
        }
        if args[1] == "menu-activate" {
            guard let item = items.first else { fail("缺少状态项") }
            var actions: CFArray?
            AXUIElementCopyActionNames(item, &actions)
            let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
            try writeJSON(["actions": actions as? [String] ?? [], "accessibility": AXIsProcessTrusted(),
                           "can_post": CGPreflightPostEventAccess(), "result": result.rawValue])
            if result != .success { exit(3) }
            break
        }
        try writeJSON(items.map { item in
            [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXRoleAttribute].reduce(into: [String: String]()) {
                if let text = attribute(item, $1) as? String { $0[$1] = text }
            }
        })
    default:
        let app = AXUIElementCreateApplication(pid)
        guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else {
            fail("无法读取应用窗口")
        }
        for window in windows {
            if let button = elementAttribute(window, kAXCloseButtonAttribute) {
                guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
                    fail("窗口关闭失败")
                }
            }
        }
    }
default:
    fail("未知 UI 操作")
}
