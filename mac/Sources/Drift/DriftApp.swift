import DriftCore
import SwiftUI

enum Screen: String, CaseIterable, Identifiable {
    case dashboard = "Dashboard", apps = "Apps", devices = "Devices"
    var id: Self { self }
    var icon: String { switch self { case .dashboard: "chart.bar.xaxis"; case .apps: "square.grid.2x2"; case .devices: "laptopcomputer.and.iphone" } }
}

struct MainView: View {
    @State var screen: Screen? = .dashboard
    var body: some View {
        NavigationSplitView {
            List(Screen.allCases, selection: $screen) { Label($0.rawValue, systemImage: $0.icon) }
                .navigationSplitViewColumnWidth(min: 160, ideal: 190)
        } detail: {
            switch screen ?? .dashboard {
            case .dashboard: Dashboard()
            case .apps: AppsScreen()
            case .devices: DevicesScreen()
            }
        }
        .frame(minWidth: 820, minHeight: 560)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        if let path = ProcessInfo.processInfo.environment["DRIFT_SNAPSHOT"] { return Snapshot.run(to: path) }
        Model.shared.start()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
}

@main
struct DriftApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = Model.shared

    var body: some Scene {
        Window("Drift", id: "main") { MainView().environmentObject(model) }
            .defaultSize(width: 1040, height: 760)
            .commands {
                CommandGroup(before: .toolbar) {
                    Button("Previous Day") { model.move(-1) }.keyboardShortcut("[")
                    Button("Next Day") { model.move(1) }.keyboardShortcut("]").disabled(model.isToday)
                    Button("Go to Today") { model.goToday() }.keyboardShortcut("t").disabled(model.isToday)
                    Divider()
                }
                CommandMenu("Reminders") { SnoozeButton(model: model) }
            }
        Settings { SettingsScreen().environmentObject(model) }
        MenuBarExtra("Drift", systemImage: model.snoozedUntil == nil ? "water.waves" : "pause.circle") { MenuItems(model: model) }
    }
}

struct SnoozeButton: View {
    @ObservedObject var model: Model
    var body: some View {
        if let t = model.snoozedUntil {
            Button("Resume Reminders (Paused Until \(t.formatted(date: .omitted, time: .shortened)))") { model.snooze(false) }
        } else { Button("Pause Reminders for 1 Hour") { model.snooze(true) } }
    }
}

struct MenuItems: View {
    @ObservedObject var model: Model
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Text("\(duration(model.today.drift)) drifting today")
        SnoozeButton(model: model)
        Divider()
        Button("Open Dashboard") { openWindow(id: "main"); NSApp.activate() }
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit Drift") { NSApp.terminate(nil) }
    }
}

/// Development aid: DRIFT_SNAPSHOT=<dir> writes each screen as a PNG and quits.
@MainActor
enum Snapshot {
    static func run(to dir: String) {
        Task {
            for (dark, look) in [(false, NSAppearance.Name.aqua), (true, .darkAqua)] {
                NSApp.appearance = NSAppearance(named: look)
                for s in Screen.allCases { await shoot(MainView(screen: s), 1040, 860, "\(dir)/\(s.rawValue)-\(dark ? "dark" : "light").png") }
                await shoot(SettingsScreen(), 520, 520, "\(dir)/Settings-\(dark ? "dark" : "light").png")
                await shoot(PauseView(content: .init(title: "15 min on YouTube", detail: "That makes 1 hr 12 min of drifting today across your devices.", leave: "Hide Brave Browser"), leave: {}, stay: {}), 1200, 750, "\(dir)/Pause-\(dark ? "dark" : "light").png")
            }
            NSApp.terminate(nil)
        }
    }
    private static func shoot(_ v: some View, _ w: CGFloat, _ h: CGFloat, _ path: String) async {
        let win = NSWindow(contentRect: .init(x: 0, y: 0, width: w, height: h), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = NSHostingView(rootView: v.environmentObject(Model.shared))
        win.setContentSize(.init(width: w, height: h))
        win.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(1))
        if let view = win.contentView?.superview, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        win.close()
    }
}
