import Foundation

/// 只保存本次双击的短暂状态。系统负责判定点击次数，另行核对窗口、坐标和时间，
/// 防止 Finder 失去焦点后，旧的识别结果套用到下一次点击。
struct DesktopClick {
    enum Phase { case down, up, drag }
    enum Response: Equatable {
        case pass
        case inspect(Int)
        case single
        case open(URL)
    }

    private struct First {
        let point: CGPoint
        let window: Int64
        let time: TimeInterval
        var released = false
        var folder: URL?
    }

    private var first: First?
    private var second = false
    private(set) var generation = 0

    mutating func reset() {
        generation &+= 1
        first = nil
        second = false
    }

    /// 辅助功能请求可能比鼠标操作慢。只有最新一轮、第二次按下前的答复可以生效。
    mutating func identified(_ folder: URL?, for token: Int) {
        guard generation == token, !second else { return }
        first?.folder = folder
    }

    mutating func handle(_ phase: Phase, count: Int64, point: CGPoint, window: Int64,
                         time: TimeInterval, interval: TimeInterval, modified: Bool) -> Response {
        if phase == .down && count == 1 {
            reset()
            guard !modified else { return .pass }
            first = First(point: point, window: window, time: time)
            return .inspect(generation)
        }
        guard let start = first else { return .pass }
        let elapsed = time - start.time
        let dx = point.x - start.point.x, dy = point.y - start.point.y
        let same = !modified && window == start.window && elapsed >= 0 && dx * dx + dy * dy <= 25
        if second {
            // Finder 已正常收到按下事件。拖动直接交回原生处理，松开时才允许 Twinly 抢到前台。
            reset()
            if phase == .up, same, elapsed <= interval + 0.5, let folder = start.folder {
                return .open(folder)
            }
            return phase == .down ? .pass : .single
        }
        guard same, elapsed <= interval else { reset(); return .pass }
        if phase == .up && !start.released {
            first?.released = true
            return .pass
        }
        guard phase == .down, count == 2, start.released, start.folder != nil else {
            reset()
            return .pass
        }
        second = true
        return .single
    }
}

/// Finder 提供的 URL 必须指向桌面的直接子目录。图标名称可能隐藏扩展名或被本地化，绝不拼接猜测路径。
enum DesktopFolder {
    static func validate(_ item: URL, desktop: URL) -> URL? {
        guard item.isFileURL, (item.host ?? "").isEmpty || item.host?.lowercased() == "localhost",
              item.path.hasPrefix("/"), !item.path.contains("\0") else { return nil }
        let folder = URL(fileURLWithPath: item.standardizedFileURL.path, isDirectory: true)
        let parent = folder.deletingLastPathComponent().standardizedFileURL
        // iCloud 桌面可能从另一个文件系统入口映射到同一目录，只解析父路径，绝不跟随末端链接。
        guard parent.path == desktop.standardizedFileURL.path ||
                parent.resolvingSymlinksInPath().path == desktop.resolvingSymlinksInPath().path,
              // 不靠 URL 尾部斜杠推断类型。属性查询不跟随末级链接，拒绝链接到桌面目录的替身。
              let attrs = try? FileManager.default.attributesOfItem(atPath: folder.path),
              (attrs[.type] as? FileAttributeType) == .typeDirectory,
              let metadata = try? folder.resourceValues(forKeys: [
                .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isAliasFileKey, .isVolumeKey
              ]), metadata.isDirectory == true, metadata.isPackage == false, metadata.isSymbolicLink == false,
              metadata.isAliasFile != true, metadata.isVolume != true,
              FileManager.default.isReadableFile(atPath: folder.path) else { return nil }
        return folder
    }
}
