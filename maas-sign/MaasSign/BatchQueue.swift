import Foundation
import SwiftUI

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
    var createdAt: Date
    var updatedAt: Date
    var finishedAt: Date?
    var cancelRequested: Bool = false

    var isLocalFile: Bool { localFileURL != nil }
    var signedFileURL: URL? {
        guard let signedFileName else { return nil }
        return SignedLibrary.shared.dir.appendingPathComponent(signedFileName)
    }
}

struct BatchSettings: Codable, Equatable {
    var certSlotId: String = ""
    var customName: String = ""
    var customBundleId: String = ""
    var customVersion: String = ""
    var removeExtensions: Bool = false
    var injectIntoExtensions: Bool = false
    var injectionFileNames: [String] = []
    var outputFormat: String = "ipa"
    var fastCompression: Bool = false
    var autoInstall: Bool = false
    var maxConcurrent: Int = 1

    func signOptions(pluginURLs: [URL]) -> SignOptions {
        var options = SignOptions()
        options.customName = customName
        options.customBundleId = customBundleId
        options.customVersion = customVersion
        options.removeExtensions = removeExtensions
        options.injectionFiles = pluginURLs
        options.injectIntoExtensions = injectIntoExtensions
        options.outputFormat = outputFormat
        options.fastCompression = fastCompression
        return options
    }
}

@MainActor
final class BatchQueue: ObservableObject {
    static let shared = BatchQueue()

    @Published var tasks: [BatchTask] = []
    @Published var settings = BatchSettings()
    @Published var isRunning = false
    @Published var isPaused = false
    @Published var selectedTaskID: String?
    @Published var showSettings = false
    @Published var showInstallSheet = false
    @Published var installMessage = ""
    @Published var installNeedsSafari = false
    @Published var installURL: URL?

    private let storeURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("batch-queue.json")
    }()
    private let pluginDir: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BatchPlugins", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private var runTask: Task<Void, Never>?
    private var currentInstaller: Installer?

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
            let dest = FileStore.input.appendingPathComponent(url.lastPathComponent)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try? FileManager.default.removeItem(at: dest)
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
            update(task.id) { item in
                item.status = .cancelled
                item.stageText = "已取消"
                item.finishedAt = Date()
            }
            save()
            return
        }
        update(task.id) { item in
            item.cancelRequested = true
            item.stageText = "正在取消"
        }
    }

    func remove(_ task: BatchTask) {
        guard !task.status.isActive else { return }
        tasks.removeAll { $0.id == task.id }
        save()
    }

    func clearFinished() {
        tasks.removeAll { !$0.status.isActive }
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
        runTask = Task { [weak self] in
            await self?.processQueue()
        }
    }

    func stopQueue() {
        isPaused = true
        runTask?.cancel()
        runTask = nil
        isRunning = false
        for task in tasks where task.status.isActive {
            update(task.id) { item in
                item.status = .cancelled
                item.stageText = "已停止"
                item.finishedAt = Date()
            }
        }
        save()
    }

    func importPlugins(_ urls: [URL]) {
        for url in urls where url.pathExtension.lowercased() == "dylib" {
            let dest = pluginDir.appendingPathComponent(url.lastPathComponent)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try? FileManager.default.removeItem(at: dest)
            try? FileManager.default.copyItem(at: url, to: dest)
            if !settings.injectionFileNames.contains(url.lastPathComponent) {
                settings.injectionFileNames.append(url.lastPathComponent)
            }
        }
        save()
    }

    func removePlugin(_ name: String) {
        settings.injectionFileNames.removeAll { $0 == name }
        try? FileManager.default.removeItem(at: pluginDir.appendingPathComponent(name))
        save()
    }

    func pluginURLs() -> [URL] {
        settings.injectionFileNames.map { pluginDir.appendingPathComponent($0) }
    }

    func install(_ task: BatchTask) {
        guard let url = task.signedFileURL, FileManager.default.fileExists(atPath: url.path) else {
            installMessage = "签名文件不存在，请重新签名"
            installNeedsSafari = false
            installURL = nil
            showInstallSheet = true
            return
        }
        currentInstaller?.stop()
        let installer = Installer()
        currentInstaller = installer
        let signed = SignedApp(
            ipaURL: url,
            bundleId: task.bundleId ?? "",
            name: task.name,
            version: task.version
        )
        do {
            try installer.prepare(signed)
            installMessage = installer.installStatus
            installNeedsSafari = installer.needsSafari
            installURL = installer.installURL
            showInstallSheet = true
            update(task.id) { item in
                item.status = .installing
                item.stageText = "等待系统安装"
            }
            installer.onFinish = { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.installMessage = installer.installStatus
                    self.installNeedsSafari = installer.needsSafari
                    self.update(task.id) { item in
                        item.status = .succeeded
                        item.progress = 1
                        item.stageText = "安装包已交给系统"
                        item.finishedAt = Date()
                    }
                    self.save()
                }
            }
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
        }
    }

    // MARK: - Private processing

    private func processQueue() async {
        defer {
            isRunning = false
            save()
        }
        while !Task.isCancelled {
            if isPaused {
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
            update(taskID) { item in
                item.status = .cancelled
                item.stageText = "已取消"
                item.finishedAt = Date()
            }
            return
        }

        do {
            if task.cancelRequested {
                throw CancellationError()
            }
            let cert = CertStore()
            if !settings.certSlotId.isEmpty {
                cert.selectSlot(settings.certSlotId)
            }
            _ = try cert.validate()

            let localURL: URL
            if let existing = task.localFileURL,
               FileManager.default.fileExists(atPath: existing.path) {
                localURL = existing
            } else if let sourceURL = task.sourceURL {
                update(taskID) { item in
                    item.status = .downloading
                    item.stageText = "下载中"
                    item.progress = 0.05
                }
                let (tmp, response) = try await URLSession.shared.download(from: sourceURL)
                try Task.checkCancellation()
                let suggested = response.suggestedFilename ?? sourceURL.lastPathComponent
                let dest = FileStore.downloads.appendingPathComponent(suggested)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                localURL = dest
                update(taskID) { item in
                    item.localFileURL = dest
                    item.progress = 0.25
                }
            } else {
                throw SignError.noApp
            }

            update(taskID) { item in
                item.status = .signing
                item.stageText = "准备签名"
                item.progress = 0.3
            }

            if task.cancelRequested {
                throw CancellationError()
            }
            let options = settings.signOptions(pluginURLs: pluginURLs())
            let signed = try await SigningService().signLocalPack(
                file: localURL,
                cert: cert,
                options: options
            ) { stage in
                Task { @MainActor in
                    self.update(taskID) { item in
                        switch stage {
                        case .downloading:
                            item.status = .downloading
                            item.progress = 0.2
                        case .unzipping:
                            item.status = .signing
                            item.progress = 0.45
                        case .signing:
                            item.status = .signing
                            item.progress = 0.65
                        case .packing:
                            item.status = .packing
                            item.progress = 0.85
                        case .ready:
                            item.status = .packing
                            item.progress = 0.95
                        }
                        item.stageText = stage.rawValue
                    }
                }
            }

            if task.cancelRequested {
                throw CancellationError()
            }
            let libraryURL = SignedLibrary.shared.add(
                signed: signed,
                iconURL: task.iconURL?.absoluteString
            )
            if libraryURL.path != signed.ipaURL.path,
               !FileManager.default.fileExists(atPath: libraryURL.path) {
                throw SignError.signFailed("签名文件保存失败")
            }
            let fileName = libraryURL.lastPathComponent

            update(taskID) { item in
                item.status = .succeeded
                item.progress = 1
                item.stageText = settings.autoInstall ? "签名完成，等待安装" : "签名完成"
                item.signedFileName = fileName
                item.bundleId = signed.bundleId
                item.finishedAt = Date()
            }
            save()

            if settings.autoInstall {
                install(taskID)
            }
        } catch is CancellationError {
            update(taskID) { item in
                item.status = .cancelled
                item.stageText = "已取消"
                item.finishedAt = Date()
            }
        } catch {
            update(taskID) { item in
                item.status = .failed
                item.stageText = "失败"
                item.error = error.localizedDescription
                item.finishedAt = Date()
            }
            LogStore.append("批量任务失败 \(task.name)：\(error.localizedDescription)")
        }
        save()
    }

    private func update(_ id: String, mutate: (inout BatchTask) -> Void) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        mutate(&tasks[index])
        tasks[index].updatedAt = Date()
    }

    private func recoverInterruptedTasks() {
        for index in tasks.indices where tasks[index].status.isActive {
            tasks[index].status = .failed
            tasks[index].stageText = "上次中断"
            tasks[index].error = "App 退出或任务被中断，可重试"
            tasks[index].finishedAt = Date()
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
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("batch-settings.json")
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
