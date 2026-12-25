import AppKit
import SwiftUI

/// 搜索结果行的鼠标交互层：单击选中、双击打开、按住拖出真实文件。
///
/// 用 AppKit 拖拽源而不是 SwiftUI `.onDrag`，因为后者无法限定拖拽操作类型，
/// 拖进同一磁盘的 Finder 文件夹时可能把原文件移走。右键事件不在此处理，沿响应链交给 SwiftUI 的 contextMenu。
struct FileRowMouseLayer: NSViewRepresentable {
    let icon: NSImage
    let onSelect: () -> Void
    let onOpen: () -> Void
    /// 返回 nil 表示文件已不可用，不启动拖拽。
    let fileURL: () -> URL?

    func makeNSView(context: Context) -> FileRowMouseNSView {
        let view = FileRowMouseNSView()
        view.configuration = self
        return view
    }

    func updateNSView(_ nsView: FileRowMouseNSView, context: Context) {
        nsView.configuration = self
    }
}

final class FileRowMouseNSView: NSView, NSDraggingSource {
    /// 手抖不应被当成拖拽，超过该位移才开始。
    private static let dragThreshold: CGFloat = 4
    private static let dragIconSize = NSSize(width: 48, height: 48)

    var configuration: FileRowMouseLayer?
    /// 一次按下只尝试启动一次拖拽；启动后置空，避免松手时再触发打开。
    private var pressEvent: NSEvent?

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        // ⌃ + 单击等同右键，转给 contextMenu
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        pressEvent = event
        configuration?.onSelect()
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressEvent = nil }
        guard pressEvent != nil, event.clickCount == 2 else { return }
        configuration?.onOpen()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press = pressEvent else { return }
        let start = press.locationInWindow
        let current = event.locationInWindow
        guard hypot(current.x - start.x, current.y - start.y) >= Self.dragThreshold else { return }

        pressEvent = nil
        guard let configuration, let url = configuration.fileURL() else { return }

        let size = Self.dragIconSize
        let origin = convert(start, from: nil)
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(
            NSRect(x: origin.x - size.width / 2, y: origin.y - size.height / 2, width: size.width, height: size.height),
            contents: configuration.icon
        )
        beginDraggingSession(with: [item], event: press, source: self)
    }

    // MARK: - NSDraggingSource

    /// 只允许复制：放行 move 会让 Finder 移走原文件，放行 link 会让 Finder 在同一磁盘上只生成替身。
    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
}
