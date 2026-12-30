import DriftCore
import SwiftUI

struct AppsScreen: View {
    @EnvironmentObject var model: Model
    @State private var search = ""

    var body: some View {
        let apps = model.recentApps.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        Form {
            Section {
                ForEach(apps) { a in
                    Toggle(isOn: Binding(get: { a.drifting }, set: { model.setDistracting(a.name, $0) })) {
                        Text(a.name)
                        Text("\(duration(a.millis)) in the last 30 days")
                    }
                }
                if apps.isEmpty { Text(search.isEmpty ? "Apps and sites appear here once you use them." : "No matches.").foregroundStyle(.secondary) }
            } header: {
                Text("Distracting Apps and Sites")
            } footer: {
                Text("Drift reminds you about apps that are turned on. Your choices apply to all your devices.")
            }
        }
        .formStyle(.grouped)
        .searchable(text: $search, prompt: "Search Apps")
        .navigationTitle("Apps")
    }
}

struct DevicesScreen: View {
    @EnvironmentObject var model: Model
    @State private var confirming = false

    var body: some View {
        Form {
            Section("Your Devices") {
                ForEach(model.devices) { d in
                    LabeledContent {
                        Text(status(d))
                    } label: { Label(d.name, systemImage: d.kind == "mac" ? "laptopcomputer" : "smartphone") }
                }
            }
            Section {
                LabeledContent("Pairing Code") {
                    Text(Pairing.pretty(model.code)).font(.title2.monospaced()).textSelection(.enabled)
                }
                LabeledContent("Mac Address", value: addresses.isEmpty ? "Not connected to a network" : addresses.joined(separator: ", "))
                if let e = model.serverError { Label("Phones can't connect: \(e)", systemImage: "exclamationmark.triangle") }
                Button("New Pairing Code…") { confirming = true }
            } header: { Text("Add an Android Device") } footer: {
                Text("Install Drift on the phone, open Devices, and enter this code while both are on the same Wi-Fi. The address is only needed if the phone can't find this Mac.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Devices")
        .confirmationDialog("Create a new pairing code?", isPresented: $confirming) {
            Button("Create New Code") { model.newCode() }
        } message: { Text("Your phones stop syncing until you enter the new code on each one.") }
    }

    private func status(_ d: Device) -> String {
        if d.id == model.deviceId { return "This Mac" }
        guard let s = d.seen else { return "Never synced" }
        return "Synced " + Date(timeIntervalSince1970: Double(s) / 1000).formatted(.relative(presentation: .named))
    }

    /// Reads the interfaces directly. Host.current() can block for many seconds on DNS.
    private var addresses: [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        return sequence(first: list, next: { $0?.pointee.ifa_next }).compactMap { p in
            guard let i = p?.pointee, let a = i.ifa_addr, a.pointee.sa_family == UInt8(AF_INET),
                  String(cString: i.ifa_name).hasPrefix("en") else { return nil }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
            let s = String(cString: host)
            return s.hasPrefix("169.254.") ? nil : s
        }
    }
}

struct SettingsScreen: View {
    @EnvironmentObject var model: Model
    @State private var browsers: [(id: String, name: String, status: OSStatus)] = []

    var body: some View {
        Form {
            Section {
                Picker("First reminder after", selection: bind(\.first)) { minutes([1, 3, 5, 10, 15, 20, 30], model.settings.first) }
                Picker("Then remind every", selection: bind(\.repeat)) { minutes([1, 2, 3, 5, 10, 15], model.settings.repeat) }
                Picker("Cover the screen", selection: bind(\.pauseAfter)) {
                    Text("From the first reminder").tag(1)
                    Text("From the second reminder").tag(2)
                    Text("From the third reminder").tag(3)
                    Text("From the fifth reminder").tag(5)
                    Text("Never").tag(0)
                }
                if model.notificationsAllowed == false {
                    LabeledContent("Notifications are off for Drift") {
                        Button("Open System Settings") { open("x-apple.systempreferences:com.apple.Notifications-Settings.extension") }
                    }
                }
            } header: { Text("Reminders") } footer: { Text("The count starts again after a five-minute break. These settings apply to all your devices.") }

            Section {
                ForEach(browsers, id: \.id) { b in
                    LabeledContent(b.name) {
                        switch b.status {
                        case noErr: Text("Allowed")
                        case OSStatus(errAEEventNotPermitted): Button("Open System Settings") { open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") }
                        case OSStatus(procNotFound): Text("Open \(b.name) to allow")
                        default: Button("Allow…") { ask(b.id) }
                        }
                    }
                }
            } header: { Text("Websites") } footer: {
                Text("Lets Drift tell YouTube from work inside a browser. It keeps only the site name, such as youtube.com, and skips private windows in Chrome, Brave, and Edge.")
            }

            Section { Toggle("Open Drift at login", isOn: Binding(get: { model.opensAtLogin }, set: { model.opensAtLogin = $0 })) }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 520)
        .onAppear { refresh(); model.refreshPermission() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh(); model.refreshPermission() }
    }

    private func bind(_ k: WritableKeyPath<ReminderSettings, Int>) -> Binding<Int> {
        Binding(get: { model.settings[keyPath: k] }, set: { v in model.change { $0[keyPath: k] = v } })
    }
    private func minutes(_ list: [Int], _ now: Int) -> some View {
        ForEach(Array(Set(list + [now])).sorted(), id: \.self) { Text($0 == 1 ? "1 minute" : "\($0) minutes").tag($0) }
    }
    private func open(_ s: String) { NSWorkspace.shared.open(URL(string: s)!) }
    private func refresh() {
        browsers = Tracker.browsers.keys.sorted().compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map {
                (id, $0.deletingPathExtension().lastPathComponent, Tracker.permission(for: id, ask: false))
            }
        }
    }
    private func ask(_ id: String) {
        DispatchQueue.global().async {
            _ = Tracker.permission(for: id, ask: true)
            DispatchQueue.main.async { refresh() }
        }
    }
}
