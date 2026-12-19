import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static let repositoryURL = URL(string: "https://github.com/ndesplaines/StudioWatt")!
    static let layoutVersion = 3   // bump to re-stack widgets once after a layout change

    private var rates: RateEngine!
    private var ledger: EnergyLedger!
    private var power: PowerMonitor!
    private var utilization: UtilizationMonitor!
    private var ai: AIMonitor!
    private var models: ModelController!
    private var share: ShareController!
    private var aiMenu: NSMenu?
    private var lastSharePort = Prefs.sharePort
    private var lastAllowTailscale = Prefs.shareAllowTailscale
    private var powerWidget: GlassWidgetWindow!
    private var utilizationWidget: GlassWidgetWindow!
    private var aiWidget: GlassWidgetWindow!
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var activity: NSObjectProtocol?
    private var rateTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.register()
        AppPaths.ensure()

        rates = RateEngine()
        ledger = EnergyLedger()
        power = PowerMonitor(rates: rates, ledger: ledger)
        utilization = UtilizationMonitor()
        ai = AIMonitor(rates: rates, ledger: ledger)
        models = ModelController(ai: ai)
        share = ShareController(control: models)

        // Keep 1 Hz metering accurate: opt out of App Nap without blocking system sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                         reason: "Continuous power metering")

        let actions = widgetActions()
        powerWidget = GlassWidgetWindow(rootView: PowerWidgetView(monitor: power, rates: rates, actions: actions),
                                        autosaveName: "StudioWattPowerWidget")
        utilizationWidget = GlassWidgetWindow(rootView: UtilizationWidgetView(monitor: utilization, actions: actions),
                                              autosaveName: "StudioWattUtilizationWidget")
        aiWidget = GlassWidgetWindow(rootView: AIWidgetView(monitor: ai, power: power, control: models, share: share, actions: actions),
                                     autosaveName: "StudioWattAIWidget")

        // Default layout: one column (Power, Utilization, Local AI). Applied on first launch, whenever a
        // widget has no saved position, and once when upgrading from an older layout.
        let layoutKey = "widgetLayoutVersion"
        if UserDefaults.standard.integer(forKey: layoutKey) < Self.layoutVersion
            || [powerWidget, utilizationWidget, aiWidget].contains(where: { $0!.isNewlyPlaced }) {
            arrangeWidgets()
            UserDefaults.standard.set(Self.layoutVersion, forKey: layoutKey)
        }

        power.start()   // always meter, even if the power widget is hidden
        ai.start()      // always attribute AI energy for the records; API polling follows widget visibility
        applyPreferences()

        rates.refreshIfNeeded()
        rateTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            self?.rates.refresh()
        }

        power.$reading
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateStatusItem() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.applyPreferences() }
            .store(in: &cancellables)

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.power.suspend()
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.power.resume()
            self?.ai.resume()
            self?.rates.refreshIfNeeded()
            self?.share.refreshEnvironment()
            self?.reassertWidgets()
        }
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reassertWidgets()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reassertWidgets()
        }
        // Launched by launchd before the window server is fully settled: order the widgets in again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.reassertWidgets() }

        installSignalHandlers()

        if !Prefs.didOnboard {
            UserDefaults.standard.set(true, forKey: Prefs.Key.didOnboard)
            openSettings(welcome: true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        power?.suspend()
    }

    // MARK: - Preferences

    private func applyPreferences() {
        let floating = Prefs.floatOnTop
        apply(window: powerWidget, visible: Prefs.showPowerWidget, floating: floating)
        apply(window: utilizationWidget, visible: Prefs.showUtilizationWidget, floating: floating)
        apply(window: aiWidget, visible: Prefs.showAIWidget, floating: floating)
        ai?.enrichAPIs = Prefs.showAIWidget && Prefs.queryAIServers

        // Only sample utilization while its widget is on screen.
        if Prefs.showUtilizationWidget { utilization?.start() } else { utilization?.stop() }

        if Prefs.showMenuBarItem {
            if statusItem == nil { installStatusItem() }
            updateStatusItem()
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        rates?.refreshIfNeeded()

        share?.syncWithPrefs()
        if Prefs.sharePort != lastSharePort || Prefs.shareAllowTailscale != lastAllowTailscale {
            lastSharePort = Prefs.sharePort
            lastAllowTailscale = Prefs.shareAllowTailscale
            share?.refreshEnvironment()
            share?.restartIfSharing()
        }
    }

    /// Orders every enabled widget in again (cheap; fixes widgets left hidden after launch or a Space change).
    private func reassertWidgets() {
        for (window, visible) in [(powerWidget, Prefs.showPowerWidget), (utilizationWidget, Prefs.showUtilizationWidget),
                                  (aiWidget, Prefs.showAIWidget)] where visible {
            window?.orderFrontRegardless()
        }
    }

    private func apply(window: GlassWidgetWindow?, visible: Bool, floating: Bool) {
        guard let window else { return }
        window.applyFloating(floating)
        if visible {
            if !window.isVisible { window.orderFrontRegardless() }
        } else if window.isVisible {
            window.orderOut(nil)
        }
    }

    // MARK: - Menu bar

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "StudioWatt")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        }
        item.menu = buildMenu()
        statusItem = item
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        button.title = power.reading.map { " \(Fmt.watts($0.meteredW)) W" } ?? " —"
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ key: String = "") {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
        }
        add("Show / Hide Power Widget", #selector(togglePowerWidget))
        add("Show / Hide Utilization Widget", #selector(toggleUtilizationWidget))
        add("Show / Hide Local AI Widget", #selector(toggleAIWidget))
        add("Float Widgets Above Windows / Desktop Layer", #selector(toggleFloat))
        add("Arrange Widgets in a Column", #selector(arrangeWidgets))
        menu.addItem(.separator())
        let aiItem = NSMenuItem(title: "Local AI Models", action: nil, keyEquivalent: "")
        let sub = NSMenu(title: "Local AI Models")
        sub.delegate = self
        aiItem.submenu = sub
        aiMenu = sub
        menu.addItem(aiItem)
        menu.addItem(.separator())
        add("Export Tax Report – This Year…", #selector(exportYear))
        add("Export Tax Report – All Data…", #selector(exportAll))
        add("Open Data Folder", #selector(openDataFolder))
        menu.addItem(.separator())
        add("Refresh Utility Rate", #selector(refreshRate))
        add("Settings…", #selector(openSettingsAction), ",")
        add("About StudioWatt", #selector(about))
        add("StudioWatt on GitHub", #selector(openGitHub))
        menu.addItem(.separator())
        add("Quit StudioWatt", #selector(quit), "q")
        return menu
    }

    /// Rebuilds the Local AI submenu each time it opens (wake/sleep per model, sharing, copy env).
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === aiMenu else { return }
        menu.removeAllItems()
        let controllable = models.rows.filter(\.canControl)
        if controllable.isEmpty {
            let none = NSMenuItem(title: "No controllable models – add one in Settings", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for row in controllable {
            let busy: Bool = { if case .waking = row.state { return true }; if case .sleeping = row.state { return true }; return false }()
            let title = busy ? "\(row.title) – working…" : (row.isAwake ? "Sleep \(row.title)" : "Wake \(row.title)")
            let item = NSMenuItem(title: title, action: busy ? nil : #selector(toggleModel(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = row.id
            item.state = row.isAwake ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let shareItem = NSMenuItem(title: "Share Selected Model on Network", action: #selector(toggleSharing), keyEquivalent: "")
        shareItem.target = self
        shareItem.state = share.isSharing ? .on : .off
        menu.addItem(shareItem)
        let copyLocal = NSMenuItem(title: "Copy Local API Env", action: #selector(copyLocalEnv), keyEquivalent: "")
        copyLocal.target = self
        menu.addItem(copyLocal)
        let copyNet = NSMenuItem(title: "Copy Network API Env (for other devices)", action: share.isSharing ? #selector(copyNetworkEnv) : nil, keyEquivalent: "")
        copyNet.target = self
        menu.addItem(copyNet)
    }

    @objc private func toggleModel(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let row = models.rows.first(where: { $0.id == id }) else { return }
        models.toggle(row)
    }

    @objc private func toggleSharing() { share.setSharing(!share.isSharing) }

    @objc private func copyLocalEnv() {
        guard let access = models.selectedRow.flatMap(ModelControlLogic.access(for:)) else { return NSSound.beep() }
        Clipboard.copy(ModelControlLogic.envSnippet(access), secret: access.key != nil)
    }

    @objc private func copyNetworkEnv() {
        guard let access = models.selectedRow.flatMap(ModelControlLogic.access(for:)) else { return NSSound.beep() }
        Clipboard.copy(ModelControlLogic.envSnippet(access, keyOverride: share.networkKey,
                                                    baseOverride: share.primaryURL ?? share.hostnameURL), secret: true)
    }

    private func widgetActions() -> WidgetActions {
        WidgetActions(
            exportYear: { [weak self] in self?.exportYear() },
            exportAll: { [weak self] in self?.exportAll() },
            openDataFolder: { [weak self] in self?.openDataFolder() },
            refreshRate: { [weak self] in self?.refreshRate() },
            toggleFloat: { [weak self] in self?.toggleFloat() },
            togglePowerWidget: { [weak self] in self?.togglePowerWidget() },
            toggleUtilizationWidget: { [weak self] in self?.toggleUtilizationWidget() },
            toggleAIWidget: { [weak self] in self?.toggleAIWidget() },
            arrangeWidgets: { [weak self] in self?.arrangeWidgets() },
            openSettings: { [weak self] in self?.openSettings(welcome: false) },
            quit: { [weak self] in self?.quit() }
        )
    }

    // MARK: - Actions

    private func toggle(_ key: String) {
        let d = UserDefaults.standard
        d.set(!(d.object(forKey: key) as? Bool ?? true), forKey: key)
    }

    @objc private func togglePowerWidget() { toggle(Prefs.Key.showPowerWidget) }
    @objc private func toggleUtilizationWidget() { toggle(Prefs.Key.showUtilizationWidget) }
    @objc private func toggleAIWidget() { toggle(Prefs.Key.showAIWidget) }

    /// Stacks the visible widgets top-to-bottom (Power, Utilization, Local AI) on the Power widget's screen;
    /// hidden widgets continue the column so they land in place when shown.
    @objc private func arrangeWidgets() {
        let ordered: [(GlassWidgetWindow?, Bool)] = [(powerWidget, Prefs.showPowerWidget),
                                                    (utilizationWidget, Prefs.showUtilizationWidget),
                                                    (aiWidget, Prefs.showAIWidget)]
        let visible = ordered.filter { $0.1 }.compactMap(\.0)
        let hidden = ordered.filter { !$0.1 }.compactMap(\.0)
        GlassWidgetWindow.arrangeInColumn(visible + hidden, on: powerWidget?.screen ?? NSScreen.main)
    }
    @objc private func toggleFloat() { UserDefaults.standard.set(!Prefs.floatOnTop, forKey: Prefs.Key.floatOnTop) }

    @objc private func exportYear() {
        ReportExporter.export(ledger: ledger, year: Clock.calendar.component(.year, from: Date()))
    }

    @objc private func exportAll() { ReportExporter.export(ledger: ledger, year: nil) }

    @objc private func openDataFolder() {
        ledger.flush()
        NSWorkspace.shared.open(AppPaths.support)
    }

    @objc private func refreshRate() { rates.refresh() }

    @objc private func openSettingsAction() { openSettings(welcome: false) }

    private func openSettings(welcome: Bool) {
        if settingsWindow == nil || welcome {
            let host = NSHostingView(rootView: SettingsView(rates: rates, share: share, showWelcome: welcome))
            let w = settingsWindow ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 680),
                                               styleMask: [.titled, .closable, .miniaturizable],
                                               backing: .buffered, defer: false)
            w.title = "StudioWatt Settings"
            w.contentView = host
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func about() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "StudioWatt",
            .credits: NSAttributedString(string: "Live power, cost, hardware utilization and local AI widgets for your Mac.\n\(Self.repositoryURL.absoluteString)"),
        ])
    }

    @objc private func openGitHub() { NSWorkspace.shared.open(Self.repositoryURL) }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: - Termination via launchctl / kill

    private func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in
                self?.power.suspend()
                exit(0)
            }
            src.resume()
            signalSources.append(src)
        }
    }
}
