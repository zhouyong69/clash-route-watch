import SwiftUI
import AVFoundation
import ServiceManagement
import UserNotifications

enum Status {
    case checking, healthy, mismatch, error, paused
    var appearance: (String,String,NSColor) {
        switch self {
        case .checking: return (tr("Checking…","正在检查…"),"clock.fill",.systemGray)
        case .healthy: return (tr("Monitoring","监控中"),"checkmark.circle.fill",.systemGreen)
        case .mismatch: return (tr("Route mismatch","分流异常"),"exclamationmark.triangle.fill",.systemOrange)
        case .error: return (tr("Monitor error","监控错误"),"xmark.octagon.fill",.systemRed)
        case .paused: return (tr("Paused","已暂停"),"pause.circle.fill",.systemGray)
        }
    }
}
@MainActor final class Monitor: ObservableObject {
    @Published var status = Status.checking
    @Published var rows = [Row]()
    @Published var history = History()
    @Published var last: Date?
    @Published var detail = ""
    @Published var settingsError = ""
    @Published var notificationNotice: String?
    @Published var selected: UUID?
    @Published var switched = UserDefaults.standard.bool(forKey: "switched")
    @Published var login = SMAppService.mainApp.status == .enabled
    @Published var reminders = UserDefaults.standard.bool(forKey: "reminders") {
        didSet { UserDefaults.standard.set(reminders, forKey: "reminders") }
    }
    @Published var spokenWarnings = UserDefaults.standard.object(forKey: "spokenWarnings") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(spokenWarnings, forKey: "spokenWarnings")
            if !spokenWarnings { stopWarningAudio() }
        }
    }
    @Published private(set) var customSoundName = UserDefaults.standard.string(forKey: "customSoundName")
    private let speech = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var soundURL: URL { dir.appendingPathComponent("warning-audio") }

    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Clash Route Watch")
    var configURL: URL { dir.appendingPathComponent("config.json") }
    var eventsURL: URL { dir.appendingPathComponent("events.json") }
    private var polling: Task<Void,Never>?
    private var alerted = [UUID:Date]()
    private var savedAt = Date.distantPast
    private var config: Config?
    func start() {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: configURL.path) {
                let source = Bundle.main.infoDictionary?["InitialConfig"] as? String ?? ""
                guard FileManager.default.fileExists(atPath: source) else { throw Problem(tr("Import your monitor configuration in Settings.","请在设置中导入监控配置。")) }
                try FileManager.default.copyItem(at: URL(fileURLWithPath: source), to: configURL)
            }
            if let data = try? Data(contentsOf: eventsURL) { history.events = try JSONDecoder().decode([Event].self, from: data) }
        } catch { settingsError = error.localizedDescription }
        reload()
    }
    func save() {
        do { try JSONEncoder().encode(history.events).write(to: eventsURL, options: .atomic); savedAt = Date() }
        catch { settingsError = error.localizedDescription }
    }
    func pause() { polling?.cancel(); status = .paused; rows = []; save() }
    func reload() {
        polling?.cancel(); status = .checking; rows = []; detail = ""
        polling = Task {
            while !Task.isCancelled {
                var delay = 3.0
                do {
                    let c = try Config.read(configURL)
                    config = c; delay = c.interval_seconds ?? 3
                    let result = try await Task.detached { try inspect(fetch(c),c.checks) }.value
                    guard !Task.isCancelled else { return }
                    let now = Date(), previouslyActive = Set(history.events.filter { $0.outcome == nil }.map(\.id))
                    rows = result; last = now; detail = ""
                    let added = history.update(result, at: now)
                    let active = history.events.filter { $0.outcome == nil }
                    status = active.isEmpty ? .healthy : .mismatch
                    let ids = Set(active.map(\.id))
                    if ids != previouslyActive || (!ids.isEmpty && now.timeIntervalSince(savedAt) >= 30) { save() }
                    alerted = alerted.filter { ids.contains($0.key) }
                    if switched && c.notifications != false {
                        let fresh = Set(added.map(\.id))
                        for e in active {
                            if fresh.contains(e.id) || (reminders && now.timeIntervalSince(alerted[e.id] ?? e.first) >= (c.cooldown_seconds ?? 300)) {
                                send(e); alerted[e.id] = now
                            }
                        }
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    rows = []; status = .error; detail = error.localizedDescription
                }
                do { try await Task.sleep(nanoseconds: UInt64(min(delay,86400) * 1e9)) } catch { return }
            }
        }
    }
    func send(_ event: Event) {
        let title = tr("Route mismatch", "分流异常") + " · " + event.issue.host
        let body = tr("Missing: ", "缺少：") + event.issue.missing.joined(separator: ", ")
            + "\n" + tr("Actual route: ", "实际路由：") + event.issue.chain.joined(separator: " → ")
        let usesCustomSound = spokenWarnings && customSoundName != nil
        postWarning(title: title, body: body, id: event.id.uuidString, systemSound: !usesCustomSound)
        if spokenWarnings && !speech.isSpeaking && player?.isPlaying != true {
            playWarningAudio(preview: false)
        }
    }

    func importWarningSound(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            _ = try AVAudioPlayer(data: data)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: soundURL, options: .atomic)
            stopWarningAudio()
            customSoundName = url.lastPathComponent
            UserDefaults.standard.set(customSoundName, forKey: "customSoundName")
            settingsError = ""
        } catch {
            settingsError = tr("Could not import this audio file.", "无法导入此音频文件。")
        }
    }

    func resetWarningSound() {
        stopWarningAudio()
        customSoundName = nil
        UserDefaults.standard.removeObject(forKey: "customSoundName")
        try? FileManager.default.removeItem(at: soundURL)
        settingsError = ""
    }

    private func stopWarningAudio() {
        player?.stop()
        speech.stopSpeaking(at: .immediate)
    }

    func previewWarningAudio() {
        stopWarningAudio()
        settingsError = ""
        playWarningAudio(preview: true)
    }

    private func playWarningAudio(preview: Bool) {
        if customSoundName != nil {
            do {
                let audio = try AVAudioPlayer(data: Data(contentsOf: soundURL))
                guard audio.play() else { throw Problem("Audio playback failed") }
                player = audio
                return
            } catch {
                settingsError = tr("Could not play your custom sound. Choose it again or use the spoken warning.",
                                   "无法播放自定义提示音。请重新选择文件，或使用语音警告。")
            }
        }
        if preview {
            speak(tr("This is a Clash Route Watch voice test.", "这是一条 Clash 分流监控语音测试。"))
        } else {
            speak(tr("Clash route warning. An unexpected route was detected.",
                     "Clash 分流警告。检测到异常路由。"))
        }
    }

    private func speak(_ message: String) {
        let utterance = AVSpeechUtterance(string: message)
        utterance.voice = AVSpeechSynthesisVoice(language: tr("en-US", "zh-CN"))
        speech.speak(utterance)
    }

    func refreshNotificationSettings() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        if settings.authorizationStatus == .denied || settings.alertSetting == .disabled {
            notificationNotice = tr("Allow notifications and choose Banners or Alerts in System Settings.",
                                    "请在系统设置中允许通知，并选择横幅或提醒。")
        } else if settings.soundSetting == .disabled {
            notificationNotice = tr("Enable notification sounds in System Settings.",
                                    "请在系统设置中开启通知提示音。")
        } else {
            notificationNotice = nil
        }
    }

    func testWarning() async {
        let center = UNUserNotificationCenter.current()
        do {
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                _ = try await center.requestAuthorization(options: [.alert, .sound])
            }
            await refreshNotificationSettings()
            guard (await center.notificationSettings()).authorizationStatus != .denied else { return }
            postWarning(title: tr("Test route warning", "测试分流警告"),
                        body: tr("This is a test of the warning and sound.", "这是一条用于验证警告和提示音的测试通知。"),
                        id: "test-warning")
        } catch {
            await refreshNotificationSettings()
            if notificationNotice == nil { settingsError = error.localizedDescription }
        }
    }

    private func postWarning(title: String, body: String, id: String, systemSound: Bool = true) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if systemSound { content.sound = .default }
        UNUserNotificationCenter.current().add(.init(identifier: id, content: content, trigger: nil)) { [weak self] error in
            guard let error else { return }
            Task { @MainActor in
                await self?.refreshNotificationSettings()
                if self?.notificationNotice == nil { self?.settingsError = error.localizedDescription }
            }
        }
    }
    func setLogin(_ enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
                if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } else { try SMAppService.mainApp.unregister() }
            login = SMAppService.mainApp.status == .enabled
        } catch { settingsError = error.localizedDescription }
    }
    func migrate() {
        guard status == .healthy || status == .mismatch else { return }
        settingsError = ""; setLogin(true)
        guard SMAppService.mainApp.status == .enabled else {
            if settingsError.isEmpty { settingsError = tr("Approve the login item, then retry.","请批准登录项后重试。") }; return
        }
        let fm = FileManager.default
        let old = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/local.clash-route-watch.plist")
        do {
            if fm.fileExists(atPath: old.path) {
                let backup = dir.appendingPathComponent("legacy-" + UUID().uuidString + ".plist")
                try fm.moveItem(at: old,to: backup)
                do {
                    let target = "gui/\(getuid())/local.clash-route-watch"
                    func launchctl(_ args: [String]) throws -> Int32 {
                        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/launchctl"); p.arguments = args
                        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                        try p.run(); p.waitUntilExit(); return p.terminationStatus
                    }
                    if try launchctl(["print",target]) == 0, try launchctl(["bootout",target]) != 0 { throw Problem(tr("Could not stop the previous monitor.","无法停止旧监控服务。")) }
                } catch { try fm.moveItem(at: backup,to: old); throw error }
            }
            switched = true; UserDefaults.standard.set(true,forKey: "switched")
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert,.sound]) { _,_ in }
        } catch { settingsError = error.localizedDescription }
    }
}
