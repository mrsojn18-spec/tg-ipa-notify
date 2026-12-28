import Foundation
import SwiftUI
import Combine

enum BatchTaskStatus: String, Codable, CaseIterable {
    case queued
    case downloading
    case signing
    case packing
    case installing
    case succeeded
    case failed
    case cancelled

    var title: String {
        switch self {
        case .queued: return "等待中"
        case .downloading: return "下载中"
        case .signing: return "签名中"
        case .packing: return "打包中"
        case .installing: return "安装中"
        case .succeeded: return "已完成"
        case .failed: return "失败"
        case .cancelled: return "已取消"
        }
    }

    var isActive: Bool {
        switch self {
        case .queued, .downloading, .signing, .packing, .installing:
            return true
        case .succeeded, .failed, .cancelled:
            return false
        }
    }

    var canRetry: Bool { self == .failed || self == .cancelled }
}

struct BatchTask: Identifiable, Codable {
    var id: String
    var name: String
    var version: String
    var sourceURL: URL?
    var localFileURL: URL?
    var iconURL: URL?
    var status: BatchTaskStatus
    var progress: Double
    var stageText: String
    var error: String?
    var signedFileName: String?
    var bundleId: String?
    var originalBundleId: String?
    var createdAt: Date
    var updatedAt: Date
    var finishedAt: Date?
    var cancelRequested: Bool = false

    var isLocalFile: Bool { localFileURL != nil }
    var signedFileURL: URL? {
        guard let signedFileName else { return nil }
        return SignedLibrary.shared.dir.appendingPathComponent(signedFileName)
    }
    var signedRecord: SignedRecord? {
        guard let signedFileName else { return nil }
        return SignedLibrary.shared.records.first { $0.fileName == signedFileName }
    }
}

struct BatchSettings: Codable, Equatable {
    var certSlotId: String = ""
    var customName: String = ""
    var customBundleId: String = ""
    var customVersion: String = ""
    var removeExtensions: Bool = false
    var injectIntoExtensions: Bool = false
    var outputFormat: String = "ipa"
    var fastCompression: Bool = false
    var autoInstall: Bool = false
    var maxConcurrent: Int = 1
    var perTaskOverrides: [String: BatchTaskOverride] = [:]

    func signOptions(for task: BatchTask, pluginURLs: [URL]) -> SignOptions {
        let override = perTaskOverrides[task.id]
        var options = SignOptions()
        options.customName = override?.customName.nilIfEmpty ?? customName.nilIfEmpty ?? ""
        options.customBundleId = override?.customBundleId.nilIfEmpty ?? customBundleId.nilIfEmpty ?? ""
        options.customVersion = override?.customVersion.nilIfEmpty ?? customVersion.nilIfEmpty ?? ""
        options.removeExtensions = override?.removeExtensions ?? removeExtensions
        options.injectionFiles = pluginURLs
        options.injectIntoExtensions = override?.injectIntoExtensions ?? injectIntoExtensions
        options.outputFormat = outputFormat
        options.fastCompression = fastCompression
        return options
    }
}

struct BatchTaskOverride: Codable, Equatable {
    var customName: String = ""
    var customBundleId: String = ""
    var customVersion: String = ""
    var removeExtensions: Bool?
    var injectIntoExtensions: Bool?

    var hasChanges: Bool {
        customName.nilIfEmpty != nil || customBundleId.nilIfEmpty != nil ||
        customVersion.nilIfEmpty != nil ||
        removeExtensions != nil || injectIntoExtensions != nil
    }
}

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

final class BatchQueue: ObservableObject {
    static let shared = BatchQueue()

    @Published var tasks: [BatchTask] = []
    @Published var settings = BatchSettings()
    @Published var isRunning = false
    @Published var isPaused = false
    @Published var selectedTaskID: String?
    @Published var showSettings = false
    @Published var showTaskSettings = false
    @Published var showInstallSheet = false
    @Published var installMessage = ""
    @Published var installNeedsSafari = false
    @Published var installURL: URL?
    @Published var installTaskID: String?

    private let storeURL: URL = {
        FileStore.migrateStateIfNeeded()
        return FileStore.state.appendingPathComponent("batch-queue.json")
    }()
    private var runTask: Task<Void, Never>?
    private var runGeneration = 0
    private var currentDownloader: IPAFileDownloader?
    private var currentDownloadTaskID: String?
    private var currentInstaller: Installer?
    private var installerCancellables = Set<AnyCancellable>()

    init() {
        load()
        recoverInterruptedTasks()
    }

    var activeCount: Int { tasks.filter(\.status.isActive).count }
    var queuedCount: Int { tasks.filter { $0.status == .queued }.count }
    var failedCount: Int { tasks.filter(\.status.canRetry).count }
    var succeededCount: Int { tasks.filter { $0.status == .succeeded }.count }

    var canStart: Bool {
        !isRunning && !isPaused && tasks.contains { $0.status == .queued }
    }

    func addSourceApps(_ apps: [SourceApp]) {
        var added = 0
        for app in apps {
            guard let url = app.downloadURL else { continue }
            let id = "source-\(app.id)-\(url.absoluteString)"
            guard !tasks.contains(where: { $0.id == id }) else { continue }
            tasks.append(BatchTask(
                id: id,
                name: app.name,
                version: app.version,
                sourceURL: url,
                iconURL: app.iconURL,
                status: .queued,
                progress: 0,
                stageText: "等待中",
                createdAt: Date(),
                updatedAt: Date()
            ))
            added += 1
        }
        save()
        if added > 0 { startIfNeeded() }
    }

    func addLocalFiles(_ urls: [URL]) {
        var added = 0
        for url in urls where ["ipa", "tipa"].contains(url.pathExtension.lowercased()) {
            let id = "local-\(url.path)-\(url.fileSize)"
            guard !tasks.contains(where: { $0.id == id }) else { continue }
            let dest = FileStore.uniqueDestination(in: FileStore.input,
                                                   preferredName: url.lastPathComponent)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                try FileManager.default.copyItem(at: url, to: dest)
            } catch {
                continue
            }
            tasks.append(BatchTask(
                id: id,
                name: url.deletingPathExtension().lastPathComponent,
                version: "1.0",
                localFileURL: dest,
                status: .queued,
                progress: 0,
                stageText: "等待中",
                createdAt: Date(),
                updatedAt: Date()
            ))
            added += 1
        }
        save()
        if added > 0 { startIfNeeded() }
    }

    func retry(_ task: BatchTask) {
        guard task.status.canRetry else { return }
        update(task.id) { item in
            item.status = .queued
            item.progress = 0
            item.stageText = "等待重试"
            item.error = nil
            item.signedFileName = nil
            item.bundleId = nil
            item.originalBundleId = nil
            item.finishedAt = nil
            item.cancelRequested = false
        }
        startIfNeeded()
    }

    func retryFailed() {
        for task in tasks where task.status.canRetry { retry(task) }
    }

    func cancel(_ task: BatchTask) {
        guard task.status.isActive else { return }
        if task.status == .queued {
            markCancelled(task.id)
            return
        }
        update(task.id) { item in
            item.cancelRequested = true
            item.stageText = "正在取消"
        }
        // 下载中立刻中断下载；签名中 Zsign 是同步的，签完会检查取消标记并丢弃结果。
        if currentDownloadTaskID == task.id {
            currentDownloader?.cancel()
        }
        save()
    }

    private func isCancelRequested(_ id: String) -> Bool {
        tasks.first(where: { $0.id == id })?.cancelRequested ?? true
    }

    func remove(_ task: BatchTask) {
        guard !task.status.isActive else { return }
        tasks.removeAll { $0.id == task.id }
        settings.perTaskOverrides.removeValue(forKey: task.id)
        save()
    }

    func clearFinished() {
        let removed = tasks.filter { !$0.status.isActive }
        tasks.removeAll { !$0.status.isActive }
        for task in removed {
            settings.perTaskOverrides.removeValue(forKey: task.id)
        }
        save()
    }

    func pause() {
        isPaused = true
        save()
    }

    func resume() {
        isPaused = false
        startIfNeeded()
    }

    func startIfNeeded() {
        guard !isRunning, !isPaused else { return }
        guard tasks.contains(where: { $0.status == .queued }) else { return }
        isRunning = true
        runGeneration += 1
        let generation = runGeneration
        runTask = Task { [weak self] in
            await self?.processQueue(generation: generation)
        }
    }

    func stopQueue() {
        isPaused = true
        runGeneration += 1
        currentDownloader?.cancel()
        runTask?.cancel()
        runTask = nil
        isRunning = false
        let activeInstallID = installTaskID
        currentInstaller?.stop()
        currentInstaller = nil
        installerCancellables.removeAll()
        installTaskID = nil
        for task in tasks where task.status.isActive {
            update(task.id) { item in
                item.status = .cancelled
                item.stageText = "已停止"
                item.error = nil
                item.finishedAt = Date()
            }
        }
        if let activeInstallID,
           tasks.first(where: { $0.id == activeInstallID })?.status == .cancelled {
            installMessage = "已停止当前安装"
            installNeedsSafari = false
            installURL = nil
            showInstallSheet = true
        }
        save()
    }

    func importPlugins(_ urls: [URL]) {
        PluginManager.shared.importFiles(urls)
        TaskDiagnostics.shared.record(
            taskID: "batch",
            taskName: "批量设置",
            stage: "导入插件",
            message: urls.map(\.lastPathComponent).joined(separator: ", ")
        )
        save()
    }

    func removePlugin(_ name: String) {
        if let item = PluginManager.shared.plugins.first(where: { $0.fileName == name }) {
            PluginManager.shared.remove(item)
        }
        TaskDiagnostics.shared.record(
            taskID: "batch",
            taskName: "批量设置",
            stage: "移除插件",
            message: name
        )
        save()
    }

    func pluginURLs() -> [URL] {
        PluginManager.shared.enabledURLs
    }

    private func markMissingSignedFile(_ task: BatchTask, message: String) {
        installMessage = message
        installNeedsSafari = false
        installURL = nil
        if installTaskID == task.id { installTaskID = nil }
        update(task.id) { item in
            item.status = .failed
            item.stageText = "签名文件不可用"
            item.error = message
            item.finishedAt = Date()
        }
        save()
        showInstallSheet = true
        if isRunning { continueAfterInstall() }
    }

    private func continueAfterInstall() {
        guard installTaskID == nil, !isPaused else { return }
        // 队列循环在安装期间是等着的，会自己继续；只有循环已结束时才新开。
        if !isRunning { startIfNeeded() }
    }

    func install(_ task: BatchTask) {
        guard let url = task.signedFileURL else {
            markMissingSignedFile(task, message: "没有记录签名文件名，请重新签名")
            return
        }
        do {
            if let record = task.signedRecord {
                try SignedLibrary.shared.verify(record)
            } else {
                try SignedLibrary.shared.validateIPA(url)
            }
        } catch {
            markMissingSignedFile(task, message: error.localizedDescription)
            return
        }
        if let activeID = installTaskID, activeID != task.id {
            installMessage = "正在安装另一个应用，请等当前安装完成"
            installNeedsSafari = false
            installURL = nil
            showInstallSheet = true
            // 保持已签名状态，等当前安装完再点安装；不能塞回队列重签一遍。
            save()
            return
        }
        currentInstaller?.stop()
        currentInstaller = nil
        installerCancellables.removeAll()
        installTaskID = task.id
        update(task.id) { item in
            item.status = .installing
            item.progress = 0.98
            item.stageText = "准备安装"
        }
        save()
        let installer = Installer()
        currentInstaller = installer
        let signed = SignedApp(
            ipaURL: url,
            bundleId: task.bundleId ?? "",
            name: task.name,
            version: task.version
        )
        // 回调必须在 prepare 前绑定：包交得快时完成通知不会被错过。
        installer.onFinish = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                guard self.installTaskID == task.id else { return }
                self.installMessage = installer.installStatus
                self.installNeedsSafari = installer.needsSafari
                let cancelled = self.isCancelRequested(task.id)
                self.update(task.id) { item in
                    item.status = cancelled ? .cancelled : .succeeded
                    item.progress = 1
                    item.stageText = cancelled ? "已取消" : "安装包已交给系统"
                    item.finishedAt = Date()
                }
                self.save()
                if self.installTaskID == task.id {
                    self.installTaskID = nil
                }
                self.continueAfterInstall()
            }
        }
        installer.$needsSafari.sink { [weak self] needed in
            guard let self, self.installTaskID == task.id else { return }
            self.installNeedsSafari = needed
            if needed, let url = installer.installURL {
                self.installURL = url
            }
        }
        .store(in: &installerCancellables)
        do {
            try installer.prepare(signed)
            installMessage = installer.installStatus
            installNeedsSafari = installer.needsSafari
            installURL = installer.installURL
            showInstallSheet = true
            update(task.id) { item in
                item.status = .installing
                item.stageText = installer.needsSafari ? "等待在 Safari 中确认安装" : "等待系统安装"
            }
            save()
        } catch {
            installMessage = "安装准备失败：\(error.localizedDescription)"
            installNeedsSafari = false
            installURL = nil
            showInstallSheet = true
            update(task.id) { item in
                item.status = .failed
                item.stageText = "安装准备失败"
                item.error = error.localizedDescription
                item.finishedAt = Date()
            }
            if installTaskID == task.id {
                installTaskID = nil
            }
            save()
            continueAfterInstall()
        }
    }

    // MARK: - Private processing

    private func processQueue(generation: Int) async {
        defer {
            if generation == runGeneration {
                isRunning = false
            }
            save()
        }
        while !Task.isCancelled, generation == runGeneration {
            // 暂停或正在安装时等着，不并发签下一个、更不开第二条队列。
            if isPaused || installTaskID != nil {
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }
            guard let index = tasks.firstIndex(where: { $0.status == .queued }) else { break }
            let task = tasks[index]
            await processOne(taskID: task.id)
            if Task.isCancelled { break }
        }
    }

    private func processOne(taskID: String) async {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }
        let task = tasks[index]
        guard !task.cancelRequested else {
            markCancelled(taskID)
            return
        }

        do {
            if isCancelRequested(taskID) {
                throw CancellationError()
            }
            let cert = CertStore()
            if !settings.certSlotId.isEmpty, !cert.selectSlot(settings.certSlotId) {
                throw CertError.invalidProfile("批量设置选的证书已被删除，请重新选证书")
            }
            _ = try cert.validate()

            let localURL: URL
            if let existing = task.localFileURL,
               FileManager.default.fileExists(atPath: existing.path) {
                localURL = existing
                TaskDiagnostics.shared.record(taskID: taskID, taskName: task.name, stage: "本地文件", message: existing.lastPathComponent)
            } else if let sourceURL = task.sourceURL {
                update(taskID) { item in
                    item.status = .downloading
                    item.stageText = "下载中"
                    item.progress = 0.05
                }
                TaskDiagnostics.shared.record(taskID: taskID, taskName: task.name, stage: "下载", message: sourceURL.absoluteString)
                let downloader = IPAFileDownloader()
                currentDownloader = downloader
                currentDownloadTaskID = taskID
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("batch-\(UUID().uuidString).ipa")
                do {
                    _ = try await downloader.download(from: sourceURL, to: tmp) { _, _, _ in }
                } catch {
                    currentDownloader = nil
                    currentDownloadTaskID = nil
                    if isCancelRequested(taskID) { throw CancellationError() }
                    throw error
                }
                currentDownloader = nil
                currentDownloadTaskID = nil
                if isCancelRequested(taskID) {
                    try? FileManager.default.removeItem(at: tmp)
                    throw CancellationError()
                }
                // 不是真 IPA（错误页等）不落盘、不进签名。
                try SignedLibrary.shared.validateIPA(tmp)
                var suggested = sourceURL.lastPathComponent
                if suggested.isEmpty || suggested == "/" { suggested = "\(task.name).ipa" }
                if !["ipa", "tipa"].contains(URL(fileURLWithPath: suggested).pathExtension.lowercased()) {
                    suggested += ".ipa"
                }
                let dest = FileStore.uniqueDestination(in: FileStore.downloads,
                                                       preferredName: suggested)
                try FileManager.default.moveItem(at: tmp, to: dest)
                localURL = dest
                update(taskID) { item in
                    item.localFileURL = dest
                    item.progress = 0.25
                }
                TaskDiagnostics.shared.record(taskID: taskID, taskName: task.name, stage: "下载完成", message: dest.lastPathComponent)
            } else {
                throw SignError.noApp
            }

            update(taskID) { item in
                item.status = .signing
                item.stageText = "准备签名"
                item.progress = 0.3
            }
            TaskDiagnostics.shared.record(taskID: taskID, taskName: task.name, stage: "准备签名")

            if isCancelRequested(taskID) {
                throw CancellationError()
            }
            if task.originalBundleId == nil {
                let originalBundleId = try? Self.readBundleId(from: localURL)
                update(taskID) { item in
                    item.originalBundleId = originalBundleId
                }
            }
            let plugins = pluginURLs()
            let architectureIssues = plugins.compactMap { url in
                let arch = MachOInspector.architecture(at: url)
                return arch.isEmpty || arch.localizedCaseInsensitiveContains("arm64") || arch.localizedCaseInsensitiveContains("universal")
                    ? nil
                    : "\(url.lastPathComponent)(\(arch))"
            }
            TaskDiagnostics.shared.record(
                taskID: taskID,
                taskName: task.name,
                stage: "插件",
                message: plugins.map(\.lastPathComponent).joined(separator: ", ")
                    + (architectureIssues.isEmpty ? "" : "；架构可能不匹配：\(architectureIssues.joined(separator: ", "))")
            )
            let options = settings.signOptions(for: task, pluginURLs: plugins)
            let signed = try await SigningService().signLocalPack(
                file: localURL,
                cert: cert,
                options: options,
                persist: false
            ) { stage in
                Task { @MainActor in
                    self.update(taskID) { item in
                        switch stage {
                        case .downloading:
                            item.status = .downloading
                            item.progress = 0.2
                            item.stageText = "下载中"
                        case .unzipping:
                            item.status = .signing
                            item.progress = 0.45
                            item.stageText = "解包中"
                        case .signing:
                            item.status = .signing
                            item.progress = 0.65
                            item.stageText = "签名中"
                        case .packing:
                            item.status = .packing
                            item.progress = 0.85
                            item.stageText = "打包中"
                        case .ready:
                            item.status = .packing
                            item.progress = 0.95
                            item.stageText = "准备安装"
                        }
                        item.stageText = stage.rawValue
                    }
                    TaskDiagnostics.shared.record(taskID: taskID, taskName: task.name, stage: stage.rawValue)
                }
            }

            if isCancelRequested(taskID) {
                throw CancellationError()
            }
            let libraryURL = try SignedLibrary.shared.add(
                signed: signed,
                iconURL: task.iconURL?.absoluteString
            )
            guard let record = SignedLibrary.shared.records.first(where: {
                $0.fileName == libraryURL.lastPathComponent
            }) else {
                throw SignError.signFailed("签名记录保存失败")
            }
            try SignedLibrary.shared.verify(record)
            let fileName = record.fileName

            update(taskID) { item in
                item.status = .succeeded
                item.progress = 1
                item.stageText = settings.autoInstall ? "签名完成，等待安装" : "签名完成"
                item.signedFileName = fileName
                item.bundleId = signed.bundleId
                item.finishedAt = Date()
            }
            TaskDiagnostics.shared.record(taskID: taskID, taskName: task.name, stage: "完成", message: fileName)
            save()

            if settings.autoInstall {
                // 用最新状态（含刚写入的 signedFileName），不能用任务开始时的快照。
                // 队列循环会等安装结束再继续，不在这里改 isRunning。
                if let latest = tasks.first(where: { $0.id == taskID }) {
                    install(latest)
                }
                return
            }
        } catch is CancellationError {
            TaskDiagnostics.shared.record(taskID: taskID, taskName: task.name, stage: "已取消")
            markCancelled(taskID)
        } catch {
            if isCancelRequested(taskID) {
                TaskDiagnostics.shared.record(taskID: taskID, taskName: task.name, stage: "已取消")
                markCancelled(taskID)
                save()
                return
            }
            update(taskID) { item in
                item.status = .failed
                item.stageText = "失败"
                item.error = error.localizedDescription
                item.finishedAt = Date()
            }
            TaskDiagnostics.shared.record(taskID: taskID, taskName: task.name, stage: "失败", message: error.localizedDescription)
            LogStore.append("批量任务失败 \(task.name)：\(error.localizedDescription)")
        }
        save()
    }

    private func update(_ id: String, mutate: (inout BatchTask) -> Void) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        mutate(&tasks[index])
        tasks[index].updatedAt = Date()
    }

    private func markCancelled(_ id: String) {
        update(id) { item in
            item.status = .cancelled
            item.stageText = "已取消"
            item.error = nil
            item.finishedAt = Date()
        }
        if installTaskID == id {
            installTaskID = nil
        }
        save()
    }

    func override(for task: BatchTask) -> BatchTaskOverride {
        settings.perTaskOverrides[task.id] ?? BatchTaskOverride()
    }

    func saveOverride(_ override: BatchTaskOverride, for task: BatchTask) {
        var normalized = override
        normalized.customName = override.customName.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.customBundleId = override.customBundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.customVersion = override.customVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasChanges {
            settings.perTaskOverrides[task.id] = normalized
        } else {
            settings.perTaskOverrides.removeValue(forKey: task.id)
        }
        save()
    }

    func clearOverride(for task: BatchTask) {
        settings.perTaskOverrides.removeValue(forKey: task.id)
        save()
    }

    private static func readBundleId(from ipaURL: URL) throws -> String? {
        let coordinator = NSFileCoordinator()
        var coordinatorError: NSError?
        var bundleId: String?
        var workError: NSError?
        coordinator.coordinate(readingItemAt: ipaURL, options: [], error: &coordinatorError) { url in
            let work = FileManager.default.temporaryDirectory
                .appendingPathComponent("bundle-id-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                try FileManager.default.unzipItem(at: url, to: work)
                let payload = work.appendingPathComponent("Payload", isDirectory: true)
                let app = try FileManager.default.contentsOfDirectory(atPath: payload.path)
                    .first { $0.hasSuffix(".app") }
                guard let app else { return }
                let infoURL = payload.appendingPathComponent(app).appendingPathComponent("Info.plist")
                let plist = NSDictionary(contentsOf: infoURL) as? [String: Any]
                bundleId = plist?["CFBundleIdentifier"] as? String
            } catch {
                workError = error as NSError
            }
            try? FileManager.default.removeItem(at: work)
        }
        if let coordinatorError { throw coordinatorError }
        if let workError { throw workError }
        return bundleId
    }

    private func recoverInterruptedTasks() {
        for index in tasks.indices {
            if tasks[index].status.isActive {
                tasks[index].status = .failed
                tasks[index].stageText = "上次中断"
                tasks[index].error = "App 退出或任务被中断，可重试"
                tasks[index].finishedAt = Date()
            } else if tasks[index].status == .succeeded {
                do {
                    guard let url = tasks[index].signedFileURL else {
                        throw SignError.signFailed("没有签名文件记录")
                    }
                    if let record = tasks[index].signedRecord {
                        try SignedLibrary.shared.verify(record)
                    } else {
                        try SignedLibrary.shared.validateIPA(url)
                    }
                } catch {
                    tasks[index].status = .failed
                    tasks[index].stageText = "签名文件不可用"
                    tasks[index].error = error.localizedDescription
                    tasks[index].finishedAt = Date()
                }
            }
        }
        save()
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(tasks)
            try data.write(to: storeURL, options: .atomic)
            let settingsData = try JSONEncoder().encode(settings)
            try settingsData.write(to: settingsURL, options: .atomic)
        } catch {
            LogStore.append("批量队列保存失败：\(error.localizedDescription)")
        }
    }

    private var settingsURL: URL {
        FileStore.migrateStateIfNeeded()
        return FileStore.state.appendingPathComponent("batch-settings.json")
    }

    private func load() {
        if let data = try? Data(contentsOf: storeURL),
           let decoded = try? JSONDecoder().decode([BatchTask].self, from: data) {
            tasks = decoded
        }
        if let data = try? Data(contentsOf: settingsURL),
           let decoded = try? JSONDecoder().decode(BatchSettings.self, from: data) {
            settings = decoded
        }
    }
}

private extension URL {
    var fileSize: Int {
        (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
    }
}
