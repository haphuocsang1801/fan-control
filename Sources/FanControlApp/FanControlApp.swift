import SwiftUI
import AppKit
import Combine
import FanControlCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let engine = FanControllerEngine()
    let updater = AppUpdater()
    let launchAtLogin = LaunchAtLoginManager()
    private var menuBarController: MenuBarController?
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var sleepObserver: Any?
    private var wakeObserver: Any?
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyDockVisibility(hideDockIcon: engine.settings.hideDockIcon, keepWindowsVisible: false)

        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }

        engine.$settings
            .map(\.hideDockIcon)
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] hide in
                self?.applyDockVisibility(hideDockIcon: hide, keepWindowsVisible: true)
            }
            .store(in: &cancellables)

        menuBarController = MenuBarController(
            engine: engine,
            updater: updater,
            launchAtLogin: launchAtLogin,
            onShowMainWindow: { [weak self] in
                self?.showMainWindow()
            },
            onOpenSettings: { [weak self] in
                self?.showSettingsWindow()
            }
        )

        setupMainMenu()
        showMainWindow()
        updater.startAutoCheckIfEnabled(engine.settings.autoCheckForUpdates)

        let nc = NSWorkspace.shared.notificationCenter
        sleepObserver = nc.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.engine.handleWillSleep()
            }
        }
        wakeObserver = nc.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.engine.handleDidWake()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the menu bar
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Always restore fans to macOS System Automatic on exit for safety
        engine.handleAppTermination()
    }

    private func applyDockVisibility(hideDockIcon: Bool, keepWindowsVisible: Bool) {
        let wasMainVisible = mainWindow?.isVisible ?? false
        let wasSettingsVisible = settingsWindow?.isVisible ?? false

        NSApp.setActivationPolicy(hideDockIcon ? .accessory : .regular)

        if !hideDockIcon,
           let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }

        if keepWindowsVisible {
            NSApp.activate(ignoringOtherApps: true)
            if wasMainVisible { mainWindow?.orderFrontRegardless() }
            if wasSettingsVisible { settingsWindow?.makeKeyAndOrderFront(nil) }
        }
    }

    func showMainWindow() {
        if mainWindow == nil {
            let contentView = ContentView(engine: engine, updater: updater, launchAtLogin: launchAtLogin)
            let hosting = NSHostingController(rootView: contentView)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 470, height: 610),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "FanControl"
            window.minSize = NSSize(width: 430, height: 520)
            window.contentViewController = hosting
            window.setContentSize(NSSize(width: 470, height: 610))
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("FanControlMinimalWindow")
            window.delegate = self
            self.mainWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    func showSettingsWindow() {
        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsView(engine: engine, updater: updater, launchAtLogin: launchAtLogin))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 580),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "FanControl Preferences"
            window.contentViewController = hosting
            window.isReleasedWhenClosed = false
            window.center()
            self.settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "FanControl")
        appMenu.addItem(withTitle: "About FanControl", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let prefsItem = NSMenuItem(title: "Preferences...", action: #selector(openPreferencesMenu), keyEquivalent: ",")
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        let checkUpdateItem = NSMenuItem(title: "Check for Updates...", action: #selector(checkForUpdatesMenu), keyEquivalent: "u")
        checkUpdateItem.target = self
        appMenu.addItem(checkUpdateItem)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit FanControl (Reset to Auto)", action: #selector(quitFromMenu), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Fan Control menu
        let fanMenuItem = NSMenuItem()
        let fanMenu = NSMenu(title: "Fan Control")
        let resetItem = NSMenuItem(title: "Reset All Fans to Automatic", action: #selector(resetAllAutoMenu), keyEquivalent: "r")
        resetItem.keyEquivalentModifierMask = [.command, .shift]
        resetItem.target = self
        fanMenu.addItem(resetItem)
        let showItem = NSMenuItem(title: "Show Main Window", action: #selector(showMainWindowMenu), keyEquivalent: "0")
        showItem.target = self
        fanMenu.addItem(showItem)
        fanMenuItem.submenu = fanMenu
        mainMenu.addItem(fanMenuItem)

        // Window menu
        let winMenuItem = NSMenuItem()
        let winMenu = NSMenu(title: "Window")
        winMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenuItem.submenu = winMenu
        mainMenu.addItem(winMenuItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func openPreferencesMenu() { showSettingsWindow() }
    @objc private func checkForUpdatesMenu() {
        showMainWindow()
        Task { await updater.checkForUpdates(userInitiated: true) }
    }
    @objc private func showMainWindowMenu() { showMainWindow() }
    @objc private func resetAllAutoMenu() { engine.resetAllToAuto() }
    @objc private func quitFromMenu() {
        engine.handleAppTermination()
        NSApp.terminate(nil)
    }
}

@main
struct FanControlMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
