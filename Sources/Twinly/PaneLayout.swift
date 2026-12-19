import AppKit

extension BrowserPane: NSSearchFieldDelegate {
    private var headingY: CGFloat { Palette.tabs + Palette.address }
    private var contentY: CGFloat { headingY + (tab.view == .list ? 29 : 0) }
    private var footerY: CGFloat { bounds.height - Palette.bottom }
    private var sliderWidth: CGFloat { bounds.width < 360 ? 68 : 100 }

    /// 先为缩略图滑杆和取消按钮留出实际宽度，再按可用空间选择文案。
    /// 优先保留合计和可用容量，避免在小窗口中把数字截断。
    func footerText(width: CGFloat) -> String {
        let n = board.items.count
        let selected = board.selected.count
        let count = (tab.filter.enabled ? (tab.filter.deep ? "含子目录 · " : "已筛选 · ") : "") + "\(n) 个项目"
        let choices: [String]
        if let spring {
            choices = ["松开放入「\(Directory.title(spring.view.location))」 · Esc 取消", "松开放入 · Esc 取消"]
        } else if selected > 0 {
            choices = ["\(count)  |  选中 \(selected) 项 · \(board.selectedSize)",
                       "已选 \(selected) 项 · \(board.selectedSize)", board.selectedSize]
        } else if !notice.isEmpty { choices = [count + "  |  " + notice, notice] }
        else if let availableBytes {
            let disk = "可用 " + ByteCountFormatter.string(fromByteCount: availableBytes, countStyle: .file)
            choices = [count + "  |  " + disk, "\(n) 项 · " + disk, disk]
        } else { choices = [count, "\(n) 项"] }
        let font = NSFont.systemFont(ofSize: 11.5)
        return choices.first { ($0 as NSString).size(withAttributes: [.font: font]).width <= width - 3 } ?? choices.last ?? count
    }

    func arrangePane() {
        let width = bounds.width
        tabs.place(0, 0, width, Palette.tabs)
        address.place(0, Palette.tabs, width, Palette.address)
        let height = max(0, footerY - contentY)
        let shown = min(parents.count, max(0, Int(width / 150) - 1))
        let cellWidth = floor(width / CGFloat(shown + 1))
        var x: CGFloat = 0
        for (i, parent) in parents.enumerated() {
            parent.isHidden = i < parents.count - shown
            if !parent.isHidden {
                parent.place(x, contentY, cellWidth - 1, height)
                x += cellWidth
            }
        }
        board.place(x, contentY, width - x, height)
        busy.place(width - 26, footerY + 9, 16, 16)
        stopButton.place(width - 59, footerY + 4, 25, 25)
        retry.place(width / 2 - 15, contentY + height / 2 + 16, 30, 30)
        let slider = sliderWidth
        scale.place(width - slider - 12, footerY + 7, slider, 20)
        seek.place(8, footerY + 4, min(235, width - 92), 26)
        matchCount.place(seek.frame.maxX + 4, footerY + 9, 70, 17)
    }

    func paintPane() {
        let w = bounds.width
        bounds.paint(.controlBackgroundColor)
        if tab.view == .list {
            let heading = NSRect(x: 0, y: headingY, width: w, height: 29)
            heading.paint(Palette.inactive.withAlphaComponent(0.042))
            NSRect(x: 0, y: heading.maxY - 1, width: w, height: 1).paint(Palette.line)
            for order in Order.allCases where order != .original {
                if order == .modified && w < 310 || order == .size && w < 405 { continue }
                let x: CGFloat = order == .name ? 0 : (order == .modified ? w * 0.56 : w * 0.82)
                let end: CGFloat = order == .name ? w * 0.56 : (order == .modified ? w * 0.82 : w)
                if x > 0 { NSRect(x: x, y: headingY + 6, width: 1, height: 16).paint(Palette.line) }
                let mark = tab.order == order ? (tab.ascending ? "  ↑" : "  ↓") : ""
                let text = NSRect(x: x + 12, y: headingY, width: end - x - 26, height: 29)
                (order.title + mark).paint(text, font: .systemFont(ofSize: 11.5, weight: .medium),
                                          color: .secondaryLabelColor, align: order == .size ? .right : .left)
            }
        }
        for col in parents where !col.isHidden {
            NSRect(x: col.frame.maxX, y: contentY, width: 1, height: footerY - contentY).paint(Palette.line)
        }
        NSRect(x: 0, y: footerY, width: w, height: Palette.bottom).paint(.windowBackgroundColor)
        NSRect(x: 0, y: footerY, width: w, height: 1).paint(Palette.line)
        guard seek.isHidden else { return }
        let legend = tab.view == .list && w > 454 && windowHost?.ageColors == true && spring == nil && stopButton.isHidden && notice.isEmpty
        let space: CGFloat = !stopButton.isHidden ? 72 : (tab.view == .grid ? sliderWidth + 37 : (legend ? 146 : 38))
        let textWidth = max(0, w - space)
        footerText(width: textWidth).paint(NSRect(x: 13, y: footerY, width: textWidth, height: Palette.bottom),
                                          font: .systemFont(ofSize: 11.5), color: .secondaryLabelColor)
        if legend {
            "文件年龄".paint(NSRect(x: w - 128, y: footerY, width: 53, height: Palette.bottom),
                             font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
            for (i, color) in Palette.folderAge.enumerated() {
                NSRect(x: w - 75 + CGFloat(i * 11), y: footerY + 14, width: 6, height: 6).paint(color, radius: 3)
            }
        }
    }

    func hitHeader(_ event: NSEvent) {
        activate()
        let point = convert(event.locationInWindow, from: nil)
        guard tab.view == .list, point.y >= headingY, point.y < contentY else { return }
        let width = bounds.width
        if width >= 405 && point.x >= width * 0.82 { sort(.size) }
        else if width >= 310 && point.x >= width * 0.56 { sort(.modified) }
        else { sort(.name) }
    }

    /// 快速定位用原生文本编辑器接收首个按键，中文输入法可在此完成拼写和选词。
    /// 与顶部搜索独立：不会删掉当前列表中不匹配的行。
    func findByTyping(_ event: NSEvent) {
        seek.isHidden = false
        matchCount.isHidden = false
        scale.isHidden = true
        needsDisplay = true
        window?.makeFirstResponder(seek)
        if let editor = seek.currentEditor() as? NSTextView {
            editor.keyDown(with: event)
        }
    }

    func stopFinding() {
        findTimer?.invalidate()
        findTimer = nil
        guard !seek.isHidden else { return }
        seek.isHidden = true
        matchCount.isHidden = true
        seek.stringValue = ""
        matched = []
        scale.isHidden = tab.view != .grid || !stopButton.isHidden
        needsDisplay = true
    }

    private func updateTimer() {
        findTimer?.invalidate()
        findTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, !self.seek.isHidden else { return }
                if let editor = self.seek.currentEditor() as? NSTextView, editor.hasMarkedText() {
                    self.updateTimer()
                    return
                }
                let focused = self.seek.currentEditor() != nil
                self.stopFinding()
                if focused { self.window?.makeFirstResponder(self.board.canvas) }
            }
        }
    }

    func locate(_ name: String) {
        matched = Directory.matches(name, in: board.items)
        matchIndex = 0
        showMatch()
    }

    private func showMatch() {
        if matched.isEmpty { matchCount.stringValue = "未找到" }
        else {
            board.select(matched[matchIndex], reveal: true)
            matchCount.stringValue = "\(matchIndex + 1) / \(matched.count)"
        }
        updateTimer()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let editor = seek.currentEditor() as? NSTextView, !editor.hasMarkedText() else { return }
        if seek.stringValue.isEmpty { stopFinding(); activate() }
        else { locate(seek.stringValue) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            stopFinding(); activate()
        case #selector(NSResponder.insertNewline(_:)):
            let ok = !matched.isEmpty
            stopFinding(); activate()
            if ok { openSelected() }
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
            if !matched.isEmpty {
                let delta = commandSelector == #selector(NSResponder.moveUp(_:)) ? -1 : 1
                matchIndex = (matchIndex + delta + matched.count) % matched.count
                showMatch()
            }
        default: return false
        }
        return true
    }
}
