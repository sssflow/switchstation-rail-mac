import AppKit
import SwitchStationCore

/// U06 R-IPC-4 (`tFD6Z` › `NYJJA`): a not-running project with Preferred Host "Ask Every Time" - native
/// menu at the icon. Installed hosts only; "Remember for this project" is ticked by default and kept
/// open on click (a checkbox view), so the choice becomes the project's Preferred Host.
@MainActor
final class HostMenu: NSObject {
    enum Pick {
        case terminal
        case host(HostChoice)
        case finder
        case otherApp
    }

    private let menu = NSMenu()
    private let hosts: [HostChoice]
    private let onPick: (Pick, Bool) -> Void
    private var remember: NSButton?

    init(project: Project, root: String, terminal: Bool, hosts: [HostChoice], canRemember: Bool,
         onPick: @escaping (Pick, Bool) -> Void) {
        self.hosts = hosts
        self.onPick = onPick
        super.init()
        menu.autoenablesItems = false
        let header = NSMenuItem(title: "Open “\(project.name)” in", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        if terminal { add("SwitchStation Workspace", symbol: "apple.terminal", tag: -1) }
        for (index, host) in hosts.enumerated() {
            add(host.name, image: NSWorkspace.shared.icon(forFile: host.url.path), tag: index)
        }
        add("Other App…", symbol: "ellipsis.circle", tag: -3)
        menu.addItem(.separator())
        add("Reveal in Finder", symbol: "folder", tag: -2)
        if canRemember {
            menu.addItem(.separator())
            let box = NSButton(checkboxWithTitle: "Remember for this project", target: nil, action: nil)
            box.state = .on
            box.font = .menuFont(ofSize: 0)
            box.sizeToFit()
            let container = NSView(frame: NSRect(x: 0, y: 0, width: box.frame.width + 28, height: 24))
            box.frame.origin = NSPoint(x: 14, y: (24 - box.frame.height) / 2)
            container.addSubview(box)
            let item = NSMenuItem()
            item.view = container
            menu.addItem(item)
            remember = box
        }
    }

    private func add(_ title: String, symbol: String? = nil, image: NSImage? = nil, tag: Int) {
        let item = NSMenuItem(title: title, action: #selector(pick(_:)), keyEquivalent: "")
        item.target = self
        item.tag = tag
        item.image = image ?? symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        item.image?.size = NSSize(width: 16, height: 16)
        menu.addItem(item)
    }

    /// `point`: screen coordinates of the menu's top-left corner (left of the clicked icon).
    func show(at point: CGPoint) {
        let width = menu.size.width
        menu.popUp(positioning: nil, at: NSPoint(x: point.x - width, y: point.y), in: nil)
    }

    @objc private func pick(_ item: NSMenuItem) {
        let keep = remember?.state == .on
        switch item.tag {
        case -1: onPick(.terminal, keep)
        case -2: onPick(.finder, false)
        case -3: onPick(.otherApp, false)
        default: if hosts.indices.contains(item.tag) { onPick(.host(hosts[item.tag]), keep) }
        }
    }
}
