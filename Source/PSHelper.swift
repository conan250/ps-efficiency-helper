// PS 效率助手（PSHelper）
// 1) 在 Photoshop 中把「按住 Option(⌥) + 右键拖动」转换成「Control + Option + 左键拖动」，
//    复刻 Windows 版 Photoshop 里 Alt + 右键左右调画笔大小、上下调画笔硬度的操作。
// 2) 把 Windows 的 Alt+I+I（图像大小）转换成 Mac 的 ⌥⌘I。
//
// 仅在 Photoshop 位于前台时生效，其他应用不受影响。

import Cocoa
import ApplicationServices

// MARK: - 常量与状态

let PHOTOSHOP_BUNDLE_ID = "com.adobe.Photoshop"
let MARKER: Int64 = 0x50534252 // 'PSBR' 用于标记本程序合成的事件，避免被自己再次拦截
let CONTROL_KEY_CODE: CGKeyCode = 59 // 左 Control
let KEY_I: CGKeyCode = 34            // I 键（ANSI 键盘）
let OPTION_I_WINDOW: CFTimeInterval = 0.6 // 两次按 I 的最大间隔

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
        // 只在 Photoshop 前台、且没有带 Command / Control / Shift 时处理
        guard CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode)) == KEY_I,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == PHOTOSHOP_BUNDLE_ID,
              !event.flags.contains(.maskCommand),
              !event.flags.contains(.maskControl),
              !event.flags.contains(.maskShift),
              event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else {
            return Unmanaged.passUnretained(event)
        }

        let now = CACurrentMediaTime()

        // 第二次按 I：触发 ⌥⌘I（图像大小）
        if optionIPending, now - lastOptionITime <= OPTION_I_WINDOW {
            optionIPending = false
            sendImageSizeShortcut()
            log("触发 图像大小 ⌥⌘I（Option+I,I）")
            return nil
        }

        // 第一次按下时带着 Option：吞掉这个 ⌥I，等待第二下
        if event.flags.contains(.maskAlternate) {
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