import AppKit
import SwiftUI

enum MenuBarIcon {
    static let image: NSImage = {
        if let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            return image
        }
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        let fallback = NSImage(systemSymbolName: "wifi", accessibilityDescription: "WiFiSwitch")?
            .withSymbolConfiguration(configuration) ?? NSImage()
        fallback.isTemplate = true
        return fallback
    }()
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = AppModel()
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureMainMenu()
        configureStatusItem()
        configurePopover()
        model.startPolling()

        // Show the popover immediately after launch so the app does not feel like it did
        // nothing, and so a fresh install lands directly on the onboarding screen.
        DispatchQueue.main.async { [weak self] in
            self?.showPopover()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stopPolling()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func configureMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "隐藏 WiFiSwitch", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))

        let hideOthers = NSMenuItem(
            title: "隐藏其他",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)

        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "退出 WiFiSwitch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }

    private func configureStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = item.button else { return }
        button.image = MenuBarIcon.image
        button.imagePosition = .imageOnly
        button.toolTip = "WiFiSwitch — Wi‑Fi 规则助手"
        button.target = self
        button.action = #selector(togglePopover(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
    }

    private func configurePopover() {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentSize = NSSize(width: 420, height: 640)

        let root = ContentView().environmentObject(model)
        let controller = NSHostingController(rootView: AnyView(root))
        controller.sizingOptions = []
        popover.contentViewController = controller
        self.popover = popover
    }

    private func showPopover() {
        guard let popover, let button = statusItem?.button, !popover.isShown else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
        model.refreshInBackground()
    }

    @objc private func togglePopover(_ sender: Any?) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showStatusMenu()
            return
        }
        guard let popover else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover()
        }
    }

    private func showStatusMenu() {
        guard let statusItem, let button = statusItem.button else { return }
        let menu = NSMenu()

        let openItem = NSMenuItem(title: "打开 WiFiSwitch", action: #selector(openPopoverFromMenu), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)
        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 WiFiSwitch", action: #selector(quitFromMenu), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openPopoverFromMenu() {
        DispatchQueue.main.async { [weak self] in
            self?.showPopover()
        }
    }

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }

    // MARK: NSPopoverDelegate

    func popoverDidShow(_ notification: Notification) {
        model.refreshInBackground()
    }

    func popoverDidClose(_ notification: Notification) {
        // The app is an accessory; after the transient popover closes, give focus back to
        // whatever app the user was using before.
        NSApp.deactivate()
    }
}
