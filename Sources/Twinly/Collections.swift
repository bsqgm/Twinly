import AppKit

/// 在用户点开聚合视图之后才向 Spotlight 发起一次查询。停止查询后马上解绑，
/// 没有索引的卷仍可通过本次打开过的文件和用户主动设置过的标签补齐结果。
@MainActor
final class IndexLookup: NSObject {
    private let query = NSMetadataQuery()
    private var handler: (([URL], String) -> Void)?
    private var timeout: DispatchWorkItem?
    private var recent = false

    func fetch(_ scope: CollectionScope, completion: @escaping ([URL], String) -> Void) {
        handler = completion
        switch scope {
        case .recent:
            recent = true
            query.searchScopes = [NSMetadataQueryUserHomeScope]
            query.predicate = NSPredicate(format: "kMDItemLastUsedDate >= %@", Date(timeIntervalSince1970: 0) as NSDate)
            query.sortDescriptors = [NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false)]
        case .color(let value):
            query.searchScopes = [NSMetadataQueryLocalComputerScope]
            query.predicate = NSPredicate(format: "kMDItemFSLabel == %d", value)
        case .trash:
            completion([], "")
            handler = nil
            return
        }
        NotificationCenter.default.addObserver(self, selector: #selector(ready(_:)),
                                               name: NSMetadataQuery.didFinishGatheringNotification, object: query)
        let item = DispatchWorkItem { [weak self] in self?.finish(note: "索引仍在更新，已显示部分结果") }
        timeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: item)
        if !query.start() { finish(note: "Spotlight 不可用，已显示本次会话中的项目") }
    }

    @objc private func ready(_ notification: Notification) { finish(note: "") }

    private func finish(note: String) {
        guard let handler else { return }
        query.disableUpdates()
        var urls: [URL] = []
        let count = recent ? min(300, query.resultCount) : query.resultCount
        for i in 0..<count {
            guard let item = query.result(at: i) as? NSMetadataItem,
                  let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            // 不让 URL 初始化器在主线程探测每一项是否是目录。
            urls.append(URL(fileURLWithPath: path, isDirectory: false))
        }
        cancel()
        handler(urls, note)
    }

    func cancel() {
        handler = nil
        timeout?.cancel()
        NotificationCenter.default.removeObserver(self)
        if query.isStarted { query.stop() }
    }
}

/// 只记录本应用经系统 API 移入废纸篓且能取得真实返回地址的项目。记录跨重启保留，
/// 还原前仍须核对磁盘上的文件身份。其他应用丢弃的文件不能猜测原位置。
struct TrashIndex: Codable {
    private(set) var records: [Relocation] = []

    mutating func merge(_ moves: [Relocation]) {
        guard !moves.isEmpty else { return }
        let changed = Set(moves.flatMap { [$0.old.path, $0.new.path] })
        records.removeAll { changed.contains($0.new.path) }
        records.append(contentsOf: moves.filter { $0.trashed && $0.identity != nil })
    }

    func original(for url: URL) -> Relocation? {
        records.last { $0.new.standardizedFileURL.path == url.standardizedFileURL.path }
    }

    /// 用用户主动选择的磁盘作上下文，不自行创建、修改或接管任何废纸篓目录。
    static func roots(volumes: [URL]) -> [URL] {
        let fm = FileManager.default
        var roots = fm.urls(for: .trashDirectory, in: .userDomainMask)
        for volume in volumes where volume.path != "/" {
            if let url = try? fm.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: volume, create: false) {
                roots.append(url)
            }
        }
        var seen = Set<String>()
        return roots.filter { $0.path != "/" && seen.insert($0.standardizedFileURL.path).inserted }
    }

    func listing(roots: [URL], cancelled: () -> Bool) throws -> Listing {
        var rows: [Entry] = [], seen = Set<String>()
        var denied = 0
        for root in roots {
            do {
                for row in try Directory.read(root, hidden: false, cancelled: cancelled) {
                    if seen.insert(row.url.standardizedFileURL.path).inserted { rows.append(row) }
                }
            } catch is CancellationError { throw CancellationError() }
            catch {
                if (error as NSError).code != NSFileReadNoSuchFileError { denied += 1 }
            }
        }
        for record in records {
            if cancelled() { throw CancellationError() }
            if seen.contains(record.new.standardizedFileURL.path) { continue }
            if record.identity != nil, Identity(record.new) == record.identity,
               let entry = Directory.entry(record.new) {
                rows.append(entry)
                seen.insert(entry.url.standardizedFileURL.path)
            }
        }
        let note = denied == 0 ? "" : "部分废纸篓受系统限制，请在 Finder 中查看"
        return Listing(entries: rows, skipped: denied, note: note)
    }
}

extension Directory {
    /// 从聚合来源得到的地址可能重复、失效或已经被改名。以当前磁盘属性为准，
    /// 不能让 Spotlight 的旧颜色把已经移除标签的文件重新带回列表。
    static func collected(_ scope: CollectionScope, urls: [URL], hidden: Bool,
                          cancelled: () -> Bool) throws -> Listing {
        var seen = Set<String>(), result = [Entry]()
        for url in urls {
            if cancelled() { throw CancellationError() }
            guard url.isFileURL, seen.insert(url.standardizedFileURL.path).inserted,
                  !url.pathComponents.contains(".Trash"), !url.pathComponents.contains(".Trashes"),
                  hidden || !url.pathComponents.contains(where: { $0.hasPrefix(".") }),
                  let item = entry(url) else { continue }
            switch scope {
            case .recent:
                if !item.folder { result.append(item) }
                if result.count == 25 { return Listing(entries: result) }
            case .color(let color):
                if item.tag == color { result.append(item) }
            case .trash: break
            }
        }
        return Listing(entries: result)
    }
}
