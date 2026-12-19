import AppKit

/// Menu items hold a weak target, so each item keeps its own closure alive.
@MainActor private final class ClosureMenuItem: NSMenuItem {
  private let handler: () -> Void

  init(_ title: String, handler: @escaping () -> Void) {
    self.handler = handler
    super.init(title: title, action: #selector(invoke), keyEquivalent: "")
    target = self
  }

  required init(coder: NSCoder) { fatalError("Menu items are created in code") }

  @objc private func invoke() { handler() }
}

@MainActor extension NSMenu {
  @discardableResult func addCommand(
    _ title: String, isEnabled: Bool = true, isChecked: Bool = false,
    action: @escaping () -> Void
  ) -> NSMenuItem {
    autoenablesItems = false
    let item = ClosureMenuItem(title, handler: action)
    item.isEnabled = isEnabled
    item.state = isChecked ? .on : .off
    addItem(item)
    return item
  }

  func addSubmenu(_ title: String, build: (NSMenu) -> Void) {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    let submenu = NSMenu(title: title)
    build(submenu)
    item.submenu = submenu
    addItem(item)
  }
}
