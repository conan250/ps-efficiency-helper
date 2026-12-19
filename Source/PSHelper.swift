// PS 效率助手（PSHelper）
// 1) 在 Photoshop 中把「按住 Option(⌥) + 右键拖动」转换成「Control + Option + 左键拖动」，
//    复刻 Windows 版 Photoshop 里 Alt + 右键左右调画笔大小、上下调画笔硬度的操作。
// 2) 把 Windows 的 Alt+I+I（图像大小）转换成 Mac 的 ⌥⌘I。
// 3) 把 Windows 的 Alt+S → M → C/S/E（选择 > 修改 > 收缩/平滑/扩展）映射到 Photoshop 的同一菜单命令。
//
// 仅在 Photoshop 位于前台时生效，其他应用不受影响。

import Cocoa
import ApplicationServices

// MARK: - 常量与状态

let PHOTOSHOP_BUNDLE_ID = "com.adobe.Photoshop"
let MARKER: Int64 = 0x50534252 // 'PSBR' 用于标记本程序合成的事件，避免被自己再次拦截
let CONTROL_KEY_CODE: CGKeyCode = 59 // 左 Control
let KEY_I: CGKeyCode = 34            // I 键（ANSI 键盘）
let KEY_S: CGKeyCode = 1             // S 键
let KEY_M: CGKeyCode = 46            // M 键（Windows 菜单里的 修改(M)，可选）
let KEY_C: CGKeyCode = 8             // C 键（收缩 Contract）
let KEY_E: CGKeyCode = 14            // E 键（扩展 Expand）
let OPTION_I_WINDOW: CFTimeInterval = 0.6 // 两次按 I 的最大间隔
let MENU_SEQ_WINDOW: CFTimeInterval = 1.5 // Alt+S 之后等待菜单字母的最大间隔

let logURL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/PSHelper.log")

func log(_ message: String) {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    let line = "[\(formatter.string(from: Date()))] \(message)\n"
    if let data = line.data(using: .utf8) {
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL)
        }
    }
}

enum DragState {
    case idle
    case pending   // 已拦截 Option+右键按下，但还没开始拖动
    case dragging  // 已进入转换后的拖动
}

var state: DragState = .idle
var savedRightDown: CGEvent?
var controlKeyDown = false
var eventTap: CFMachPort?

// Alt+I+I → ⌥⌘I 的状态
var optionIPending = false
var lastOptionITime: CFTimeInterval = 0

// Alt+S → M? → C/S/E（选择 > 修改）的状态
enum ModifySequence {
    case idle
    case afterOptionS   // 已按下 ⌥S，等待 M / C / S / E
    case afterOptionSM  // 已按下 ⌥S 再按 M，等待 C / S / E
}
var modifySeq: ModifySequence = .idle
var modifySeqTime: CFTimeInterval = 0

// MARK: - 事件发送

func post(_ event: CGEvent) {
    event.setIntegerValueField(.eventSourceUserData, value: MARKER)
    event.post(tap: .cghidEventTap)
}

func postKey(_ keyCode: CGKeyCode, down: Bool, flags: CGEventFlags) {
    if let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down) {
        event.flags = flags
        post(event)
    }
}

func endDrag(at upEvent: CGEvent?) {
    if let originalUp = upEvent, let up = originalUp.copy() {
        up.type = .leftMouseUp
        up.flags = up.flags.union(.maskControl)
        post(up)
    }
    if controlKeyDown {
        postKey(CONTROL_KEY_CODE, down: false, flags: .maskAlternate)
        controlKeyDown = false
    }
    state = .idle
    savedRightDown = nil
}

// 发送 Mac 版「图像大小」快捷键 ⌥⌘I
func sendImageSizeShortcut() {
    for isDown in [true, false] {
        if let event = CGEvent(keyboardEventSource: nil, virtualKey: KEY_I, keyDown: isDown) {
            event.flags = [.maskCommand, .maskAlternate]
            post(event)
        }
    }
}

// MARK: - 选择 > 修改 菜单命令

func axAttribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let result = AXUIElementCopyAttributeValue(element, name as CFString, &value)
    return result == .success ? value : nil
}

func axChildren(_ element: AXUIElement) -> [AXUIElement] {
    return (axAttribute(element, kAXChildrenAttribute as String) as? [AXUIElement]) ?? []
}

func axTitle(_ element: AXUIElement) -> String {
    return (axAttribute(element, kAXTitleAttribute as String) as? String) ?? ""
}

// 通过辅助功能接口直接按菜单项（与手动点菜单等效），兼容中文/英文界面
func pressSelectModifyMenuItem(_ command: String) -> Bool {
    guard let photoshop = NSRunningApplication.runningApplications(withBundleIdentifier: PHOTOSHOP_BUNDLE_ID).first else {
        log("未找到正在运行的 Photoshop")
        return false
    }

    let appElement = AXUIElementCreateApplication(photoshop.processIdentifier)
    guard let barRef = axAttribute(appElement, kAXMenuBarAttribute as String) else {
        log("读取 Photoshop 菜单栏失败")
        return false
    }
    let menuBar = unsafeBitCast(barRef, to: AXUIElement.self)

    for barItem in axChildren(menuBar) {
        let barTitle = axTitle(barItem)
        guard barTitle.hasPrefix("选择") || barTitle.hasPrefix("Select") else { continue }

        for menu in axChildren(barItem) {
            for modifyItem in axChildren(menu) {
                let modifyTitle = axTitle(modifyItem)
                guard modifyTitle.contains("修改") || modifyTitle.contains("Modify") else { continue }

                for submenu in axChildren(modifyItem) {
                    for item in axChildren(submenu) {
                        let title = axTitle(item)
                        let lowered = title.lowercased()
                        let matched: Bool
                        switch command {
                        case "contract": matched = title.hasPrefix("收缩") || lowered.contains("contract")
                        case "smooth":   matched = title.hasPrefix("平滑") || lowered.contains("smooth")
                        case "expand":   matched = title.hasPrefix("扩展") || lowered.contains("expand")
                        default:         matched = false
                        }
                        if matched {
                            let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
                            if result == .success {
                                log("触发菜单：\(title)")
                                return true
                            }
                            log("按菜单项失败：\(title) err=\(result.rawValue)")
                            return false
                        }
                    }
                }
            }
        }
    }
    log("未找到 Photoshop 的菜单项：\(command)")
    return false
}

func sendModifyMenuCommand(_ command: String) {
    if pressSelectModifyMenuItem(command) { return }

    // 兜底：用 Photoshop 自带的快捷键（收缩 Shift+F2、平滑 Shift+F3、扩展 Shift+F4）
    let functionKey: CGKeyCode
    switch command {
    case "contract": functionKey = 120 // F2
    case "smooth":   functionKey = 99  // F3
    case "expand":   functionKey = 118 // F4
    default: return
    }
    for isDown in [true, false] {
        if let event = CGEvent(keyboardEventSource: nil, virtualKey: functionKey, keyDown: isDown) {
            event.flags = [.maskShift, .maskSecondaryFn]
            post(event)
        }
    }
    log("已改用快捷键触发菜单命令：\(command)")
}

// MARK: - 事件回调

let callback: CGEventTapCallBack = { _, type, event, _ in

    // 事件监听被系统暂时停用（超时等）时重新启用
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: true)
            log("事件监听被系统暂停，已重新启用")
        }
        return Unmanaged.passUnretained(event)
    }

    // 自己合成的事件直接放行
    if event.getIntegerValueField(.eventSourceUserData) == MARKER {
        return Unmanaged.passUnretained(event)
    }

    switch type {

    case .keyDown:
        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let now = CACurrentMediaTime()
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        // 以下快捷键只在 Photoshop 前台时处理
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == PHOTOSHOP_BUNDLE_ID else {
            modifySeq = .idle
            optionIPending = false
            return Unmanaged.passUnretained(event)
        }

        // ---- 选择 > 修改：⌥S →（可选 M）→ C / S / E ----
        if modifySeq != .idle {
            if now - modifySeqTime <= MENU_SEQ_WINDOW, !isRepeat,
               !flags.contains(.maskCommand), !flags.contains(.maskControl), !flags.contains(.maskShift) {
                // Windows 菜单里的「修改(M)」可以按也可以跳过
                if modifySeq == .afterOptionS && keyCode == KEY_M {
                    modifySeq = .afterOptionSM
                    modifySeqTime = now
                    return nil
                }

                let command: String?
                switch keyCode {
                case KEY_C: command = "contract"
                case KEY_S: command = "smooth"
                case KEY_E: command = "expand"
                default: command = nil
                }
                if let command = command {
                    modifySeq = .idle
                    // 菜单接口调用可能稍耗时，放到下一轮主循环，避免卡住事件回调
                    DispatchQueue.main.async {
                        sendModifyMenuCommand(command)
                    }
                    return nil
                }
            }
            modifySeq = .idle
        }

        // 第一次按下 ⌥S：先吞掉，等待后续的菜单字母
        if keyCode == KEY_S, flags.contains(.maskAlternate), !isRepeat,
           !flags.contains(.maskCommand), !flags.contains(.maskControl), !flags.contains(.maskShift) {
            modifySeq = .afterOptionS
            modifySeqTime = now
            return nil
        }

        // ---- 图像大小：⌥I 再按一下 I → ⌥⌘I ----
        guard keyCode == KEY_I,
              !flags.contains(.maskCommand),
              !flags.contains(.maskControl),
              !flags.contains(.maskShift),
              !isRepeat else {
            return Unmanaged.passUnretained(event)
        }

        // 第二次按 I：触发 ⌥⌘I（图像大小）
        if optionIPending, now - lastOptionITime <= OPTION_I_WINDOW {
            optionIPending = false
            sendImageSizeShortcut()
            log("触发 图像大小 ⌥⌘I（Option+I,I）")
            return nil
        }

        // 第一次按下时带着 Option：吞掉这个 ⌥I，等待第二下
        if flags.contains(.maskAlternate) {
            optionIPending = true
            lastOptionITime = now
            return nil
        }

        return Unmanaged.passUnretained(event)

    case .rightMouseDown:
        // 只在 Photoshop 前台且按着 Option 时拦截
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard state == .idle,
              frontmost == PHOTOSHOP_BUNDLE_ID,
              event.flags.contains(.maskAlternate) else {
            return Unmanaged.passUnretained(event)
        }
        savedRightDown = event.copy()
        state = .pending
        return nil // 吞掉原右键事件，阻止弹出画笔预设菜单

    case .rightMouseDragged:
        guard state == .pending || state == .dragging else {
            return Unmanaged.passUnretained(event)
        }

        if state == .pending {
            // 第一次拖动：开始转换
            state = .dragging

            // 让系统层面也处于 Control 按下的状态
            postKey(CONTROL_KEY_CODE, down: true, flags: [.maskControl, .maskAlternate])
            controlKeyDown = true

            // 补发一个 Control+Option+左键按下
            if let down = savedRightDown?.copy() {
                down.type = .leftMouseDown
                down.flags = down.flags.union(.maskControl)
                post(down)
            }
            log("开始拖动：Option+右键 → Control+Option+左键")
        }

        // 把右键拖动事件改写成左键拖动事件
        if let dragged = event.copy() {
            dragged.type = .leftMouseDragged
            dragged.flags = dragged.flags.union(.maskControl)
            post(dragged)
        }
        return nil

    case .rightMouseUp:
        switch state {
        case .dragging:
            endDrag(at: event)
            log("结束拖动")
            return nil

        case .pending:
            // 按下后没有拖动就松开了：还原成一次普通的右键单击（照常弹出画笔预设菜单）
            if let down = savedRightDown {
                post(down)
            }
            if let up = event.copy() {
                post(up)
            }
            state = .idle
            savedRightDown = nil
            return nil

        default:
            return Unmanaged.passUnretained(event)
        }

    default:
        return Unmanaged.passUnretained(event)
    }
}

// MARK: - 启动与权限

func startEventTap() -> Bool {
    let mask: CGEventMask =
        (1 << CGEventType.rightMouseDown.rawValue) |
        (1 << CGEventType.rightMouseDragged.rawValue) |
        (1 << CGEventType.rightMouseUp.rawValue) |
        (1 << CGEventType.keyDown.rawValue)

    guard let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .defaultTap,
        eventsOfInterest: mask,
        callback: callback,
        userInfo: nil
    ) else {
        return false
    }

    eventTap = tap
    let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    return true
}

func isTrusted(prompt: Bool) -> Bool {
    let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    let options = [key: prompt] as CFDictionary
    return AXIsProcessTrustedWithOptions(options)
}

// MARK: - 主程序

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

log("=== PS 效率助手 启动 ===")

var prompted = false
var tapReady = false

func checkPermissionAndStartTap() {
    if tapReady { return }

    let trusted = isTrusted(prompt: false)
    if trusted {
        if startEventTap() {
            tapReady = true
            log("事件监听已启用")
        } else {
            log("事件监听创建失败（权限可能刚开启，稍后重试）")
        }
    } else if !prompted {
        prompted = true
        // 弹出系统的辅助功能授权引导
        _ = isTrusted(prompt: true)
        log("等待辅助功能授权")
    }
}

// 每 2 秒检查一次权限，授权后无需重启自动生效
checkPermissionAndStartTap()
Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { _ in
    checkPermissionAndStartTap()
}

app.run()