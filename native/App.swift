import SwiftUI
import Combine
import AppKit
import UserNotifications
import UniformTypeIdentifiers

struct Panel: View {
    @ObservedObject var m: Monitor
    @State var settings = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: m.status.appearance.1).font(.system(size: 38)).foregroundStyle(Color(nsColor: m.status.appearance.2))
                VStack(alignment: .leading) {
                    Text(m.status.appearance.0).font(.title2.bold())
                    Text(tr("Last successful check","上次成功检查") + "  " + (m.last?.formatted(date: .omitted,time: .standard) ?? "—")).foregroundStyle(.secondary)
                }
                Spacer()
                Button(m.status == .paused ? tr("Resume","继续") : tr("Pause","暂停")) { if m.status == .paused { m.reload() } else { m.pause() } }
                Button { settings = true } label: { Image(systemName: "gearshape") }.help(tr("Settings","设置"))
            }
            if m.status == .mismatch {
                let count = m.rows.filter { !$0.issues.isEmpty }.count
                Label(tr("Connections using an unexpected route: \(count)", "使用非预期路由的连接：\(count)"),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityAddTraits(.isHeader)
            }
            if !m.detail.isEmpty { Text(m.detail).foregroundStyle(.red).textSelection(.enabled) }
            if !m.switched {
                HStack { Text(tr("Preview · App alerts muted","预览中 · 应用通知已静音")); Spacer()
                    Button(tr("Switch to app monitoring","切换至应用监控")) { m.migrate() }.disabled(m.status != .healthy && m.status != .mismatch)
                }.padding(10).background(.quaternary,in: RoundedRectangle(cornerRadius: 8))
            }
            if !m.settingsError.isEmpty { Text(m.settingsError).foregroundStyle(.orange).textSelection(.enabled) }
            Text(tr("Watched connections","受监控连接")).font(.headline)
            List {
                if m.rows.isEmpty { Text(m.status == .healthy ? tr("No active watched connections","没有活跃的受监控连接") : tr("No current snapshot","暂无当前快照")).foregroundStyle(.secondary) }
                ForEach(m.rows) { r in
                    VStack(alignment: .leading,spacing: 4) {
                        Label(r.host,systemImage: r.issues.isEmpty ? "checkmark.circle" : "exclamationmark.triangle").font(.headline)
                        Text(r.chain.joined(separator: " → "))
                        if !r.issues.isEmpty { Text(tr("Expected","预期") + " · " + r.expected.joined(separator: " + ")).foregroundStyle(.orange) }
                    }.padding(.vertical,4)
                }
            }.listStyle(.inset)
            Text(tr("Recent events","近期事件")).font(.headline)
            List(selection: $m.selected) {
                if m.history.events.isEmpty { Text(tr("No route mismatches recorded","暂无分流异常记录")).foregroundStyle(.secondary) }
                ForEach(m.history.events) { e in
                    HStack { Text(e.issue.host); Spacer(); Text(outcome(e)).foregroundStyle(.secondary); Text(e.last,style: .time) }.tag(e.id)
                }
            }
            if let e = m.history.events.first(where: { $0.id == m.selected }) {
                VStack(alignment: .leading,spacing: 4) {
                    Text(e.issue.host + " · " + outcome(e)).bold()
                    Text(tr("Missing","缺少") + " · " + e.issue.missing.joined(separator: " + "))
                    Text(e.issue.chain.joined(separator: " → "))
                    Text(tr("First seen","首次发现") + " " + e.first.formatted() + "   " + tr("Last seen","最后发现") + " " + e.last.formatted())
                }.font(.callout).textSelection(.enabled)
            }
        }.padding(20).frame(minWidth: 570,minHeight: 460).sheet(isPresented: $settings) { settingsPanel }
    }
    private var settingsPanel: some View {
        VStack(alignment: .leading,spacing: 16) {
            Text(tr("Settings","设置")).font(.title2.bold())
            Toggle(tr("Launch at login","登录时启动"),isOn: Binding(get: { m.login },set: { m.setLogin($0) })).disabled(!m.switched)
            Toggle(tr("Repeat alerts after cooldown","冷却期后重复提醒"),isOn: $m.reminders)
            Toggle(tr("Play warning audio", "播放分流提示音"), isOn: $m.spokenWarnings)
            Text(m.customSoundName ?? tr("Spoken warning", "语音警告"))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack {
                Button(tr("Choose Sound…", "选择提示音…")) {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.audio]
                    if panel.runModal() == .OK, let url = panel.url { m.importWarningSound(from: url) }
                }
                Button(tr("Preview Sound", "试听提示音")) { m.previewWarningAudio() }
                if m.customSoundName != nil {
                    Button(tr("Use Spoken Warning", "使用语音警告")) { m.resetWarningSound() }
                }
            }
            if let notice = m.notificationNotice {
                Text(notice).foregroundStyle(.secondary)
            }
            Button(tr("Test notification", "测试通知")) { Task { await m.testWarning() } }
            Button(tr("Open Notification Settings", "打开通知设置")) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
            HStack {
                Button(tr("Open configuration","打开配置")) { NSWorkspace.shared.open(m.configURL) }
                Button(tr("Reload","重新加载")) { m.reload(); settings = false }
                Button(tr("Import…","导入…")) {
                    let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]
                    if panel.runModal() == .OK, let u = panel.url {
                        do { _ = try Config.read(u); try Data(contentsOf: u).write(to: m.configURL,options: .atomic); m.settingsError = ""; m.reload(); settings = false }
                        catch { m.settingsError = error.localizedDescription }
                    }
                }
            }
            if !m.settingsError.isEmpty { Text(m.settingsError) }
            Button(tr("Done","完成")) { settings = false }.keyboardShortcut(.defaultAction)
        }.padding(24)
            .task { await m.refreshNotificationSettings() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await m.refreshNotificationSettings() }
            }
    }
    func outcome(_ e: Event) -> String {
        switch e.outcome {
        case "expected": return tr("Expected route observed","已观察到预期路由")
        case "ended": return tr("Connection ended","连接已结束")
        case "changed": return tr("Route changed","路由已改变")
        default: return m.status == .healthy || m.status == .mismatch ? tr("Active","活跃") : tr("Last observed","上次观测")
        }
    }
}
@MainActor final class Delegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let model = Monitor()
    var window: NSWindow!
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var statusObservation: AnyCancellable?

    private func configureStatusMenu() {
        let menu = NSMenu()
        let summary = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        menu.addItem(summary)
        menu.addItem(.separator())
        let open = menu.addItem(withTitle: tr("Open Monitor", "打开监控窗口"), action: #selector(show), keyEquivalent: "")
        open.target = self
        let toggle = menu.addItem(withTitle: "", action: #selector(toggleMonitoring), keyEquivalent: "")
        toggle.target = self
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: tr("Quit Clash Route Watch", "退出 Clash Route Watch"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        quit.target = NSApp
        statusItem.menu = menu

        statusObservation = model.$status.removeDuplicates().sink { [weak self] status in
            guard let self else { return }
            let (label, symbol, color) = status.appearance
            let description = "Clash Route Watch · " + label
            let prominent = status == .mismatch || status == .error
            let sizing = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            let configuration = prominent ? sizing.applying(.init(paletteColors: [color])) : sizing
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)?
                .withSymbolConfiguration(configuration)
            image?.isTemplate = !prominent
            self.statusItem.button?.image = image
            self.statusItem.button?.toolTip = description
            self.statusItem.button?.setAccessibilityLabel(description)
            summary.title = label
            toggle.title = status == .paused ? tr("Resume Monitoring", "继续监控") : tr("Pause Monitoring", "暂停监控")
        }
    }

    @objc private func toggleMonitoring() {
        if model.status == .paused { model.reload() } else { model.pause() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        let menu = NSMenu(), item = NSMenuItem()
        menu.addItem(item); let appMenu = NSMenu()
        appMenu.addItem(withTitle: tr("Quit Clash Route Watch","退出 Clash Route Watch"),action: #selector(NSApplication.terminate(_:)),keyEquivalent: "q")
        item.submenu = appMenu; NSApp.mainMenu = menu
        window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 680,height: 590),styleMask: [.titled,.closable,.resizable,.miniaturizable],backing: .buffered,defer: false)
        window.isReleasedWhenClosed = false; window.title = "Clash Route Watch"
        window.contentView = NSHostingView(rootView: Panel(m: model)); window.center()
        window.setFrameAutosaveName("monitor-window")
        configureStatusMenu()
        if !model.switched { show() }
        NSWorkspace.shared.notificationCenter.addObserver(self,selector: #selector(wake),name: NSWorkspace.didWakeNotification,object: nil)
        model.start()
    }
    @objc func wake() { if model.status != .paused { model.reload() } }
    @objc func show() { NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil) }
    func applicationShouldHandleReopen(_ sender: NSApplication,hasVisibleWindows flag: Bool) -> Bool { show(); return true }
    func applicationWillTerminate(_ notification: Notification) { model.save() }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) { completionHandler([.banner, .list, .sound]) }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,didReceive response: UNNotificationResponse,withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = UUID(uuidString: response.notification.request.identifier)
        Task { @MainActor in self.model.selected = id; self.show(); completionHandler() }
    }
}
@main struct RouteWatchApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Delegate(); app.delegate = delegate; app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
