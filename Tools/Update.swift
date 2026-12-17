import AppKit
import Security

let files = FileManager.default
let target = URL(fileURLWithPath: "/Applications/TouchBarPin.app", isDirectory: true)
let payload = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/TouchBarPin.app")
let identifier = "local.touchbarpin"

struct Failure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func metadata(_ url: URL) throws -> NSDictionary {
    guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
          info["CFBundleIdentifier"] as? String == identifier,
          info["CFBundleExecutable"] as? String == "TouchBarPin",
          try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
        throw Failure("目标位置已有其他应用或链接，未覆盖。请从下载目录打开安装包。")
    }
    return info
}

func verify(_ url: URL) throws {
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
          let code, SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess else {
        throw Failure("应用签名校验失败，请重新获取安装包。")
    }
}

func instances() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
}

func waitUntil(_ seconds: Double, _ done: () -> Bool) -> Bool {
    let deadline = ProcessInfo.processInfo.systemUptime + seconds
    while !done() {
        if ProcessInfo.processInfo.systemUptime >= deadline { return false }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    }
    return true
}

func quitGuard() throws {
    for app in instances() {
        guard app.executableURL?.lastPathComponent == "TouchBarPin", app.terminate() else {
            throw Failure("无法正常退出旧版，请退出 TouchBar Pin 后重新打开安装包。")
        }
    }
    guard waitUntil(8, { instances().isEmpty }) else {
        throw Failure("等待守护退出超时，请稍后重试。")
    }
}

func launch(check build: String? = nil) throws {
    let config = NSWorkspace.OpenConfiguration()
    let token = UUID().uuidString
    let receipt = files.temporaryDirectory.appendingPathComponent(token)
    defer { try? files.removeItem(at: receipt) }
    if build != nil { config.environment = ["TOUCHBARPIN_RECEIPT": token] }
    var result: NSRunningApplication?
    var failure: Error?
    NSWorkspace.shared.openApplication(at: target, configuration: config) { app, error in
        result = app
        failure = error
    }
    guard waitUntil(10, { result != nil || failure != nil }), let app = result else {
        throw failure ?? Failure("启动应用超时。")
    }
    guard let build else { return }
    let expected = Data("\(app.processIdentifier) \(build)".utf8)
    guard waitUntil(15, { app.isTerminated || (try? Data(contentsOf: receipt)) == expected }),
          !app.isTerminated, app.bundleURL?.standardizedFileURL.path == target.path,
          instances().map({ $0.processIdentifier }) == [app.processIdentifier] else {
        throw Failure("无法确认新版守护已就绪。")
    }
}

func exchange(_ staged: URL) throws {
    guard renamex_np(staged.path, target.path, UInt32(RENAME_SWAP)) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

func install() throws {
    let info = try metadata(payload)
    try verify(payload)
    guard let build = info["TouchBarPinBuild"] as? String, let time = info["BuildTime"] as? Int else {
        throw Failure("安装包缺少构建信息。")
    }
    let existing = files.fileExists(atPath: target.path)
    if existing {
        let old = try metadata(target)
        if (old["BuildTime"] as? Int ?? 0) > time || old["TouchBarPinBuild"] as? String == build {
            try verify(target)
            try launch()
            return
        }
    }

    let dir = target.deletingLastPathComponent().appendingPathComponent(".TouchBarPin-" + UUID().uuidString)
    try files.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    var preserve = false
    defer { if !preserve { try? files.removeItem(at: dir) } }
    let staged = dir.appendingPathComponent("TouchBarPin.app")
    try files.copyItem(at: payload, to: staged)
    try verify(staged)
    try quitGuard()
    do {
        if existing { try exchange(staged) }
        else { try files.moveItem(at: staged, to: target) }
    } catch {
        if existing { try? launch() }
        throw error
    }
    do {
        try launch(check: build)
    } catch {
        guard existing else { throw error }
        preserve = true
        do {
            try quitGuard()
            try exchange(staged)
            preserve = false
        } catch {
            throw Failure("无法自动恢复，旧版保存在 \(staged.path)。")
        }
        try launch()
        throw Failure("\(error.localizedDescription) 已恢复旧版。")
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Timer.scheduledTimer(withTimeInterval: 0.01, repeats: false) { _ in
    do { try install() }
    catch {
        app.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "TouchBar Pin 安装或更新未完成"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
    app.terminate(nil)
}
app.run()
