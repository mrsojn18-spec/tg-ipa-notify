import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct DocumentPicker: UIViewControllerRepresentable {
    var onPick: ([URL]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentPicker
        init(_ parent: DocumentPicker) { self.parent = parent }
        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            parent.onPick(urls)
            parent.dismiss()
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.dismiss()
        }
    }
}

struct ContentView: View {
    @StateObject private var store = SourceStore()
    @StateObject private var cert = CertStore()
    @State private var query = ""
    @State private var showCert = false

    var filtered: [SourceApp] {
        query.isEmpty ? store.apps
            : store.apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            List(filtered) { app in
                NavigationLink {
                    AppDetailView(app: app, cert: cert)
                } label: {
                    HStack(spacing: 12) {
                        AsyncImage(url: app.iconURL) { img in
                            img.resizable().scaledToFill()
                        } placeholder: {
                            Color.gray.opacity(0.3)
                        }
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        VStack(alignment: .leading, spacing: 3) {
                            Text(app.name).font(.headline).lineLimit(1)
                            Text(app.subtitle)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Text("v\(app.version) · \(app.size) · iOS \(app.min_os)+")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("MaasSign")
            .searchable(text: $query, prompt: "搜索 App")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showCert = true
                    } label: {
                        Image(systemName: cert.hasP12 && cert.hasProfile
                              ? "checkmark.seal.fill" : "seal")
                    }
                }
            }
            .refreshable { await store.load() }
            .task { if store.apps.isEmpty { await store.load() } }
            .sheet(isPresented: $showCert) {
                CertView(cert: cert)
            }
            .overlay {
                if store.loading && store.apps.isEmpty {
                    ProgressView("加载源…")
                } else if let error = store.error, store.apps.isEmpty {
                    ContentUnavailableView("加载失败", systemImage: "wifi.slash",
                                           description: Text(error))
                }
            }
        }
    }
}

struct AppDetailView: View {
    let app: SourceApp
    @ObservedObject var cert: CertStore
    @State private var status = ""
    @State private var busy = false
    @StateObject private var installer = Installer()
    @State private var showInstall = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    AsyncImage(url: app.iconURL) { img in
                        img.resizable().scaledToFill()
                    } placeholder: { Color.gray.opacity(0.3) }
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(app.name).font(.title3.bold())
                        Text(app.subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("信息") {
                LabeledContent("版本", value: app.version)
                LabeledContent("大小", value: app.size)
                LabeledContent("最低系统", value: "iOS \(app.min_os)+")
                LabeledContent("更新", value: String(app.date.prefix(10)))
            }
            Section {
                Button {
                    Task { await downloadAndSign() }
                } label: {
                    HStack {
                        Spacer()
                        if busy { ProgressView() }
                        Text(busy ? "处理中…" : "签名安装").bold()
                        Spacer()
                    }
                }
                .disabled(busy || app.downloadURL == nil)
                if !status.isEmpty {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let repo = app.repoURL {
                Section {
                    Link("作者仓库", destination: repo)
                }
            }
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showInstall) {
            if let url = installer.installURL {
                InstallWebView(url: url)
                    .ignoresSafeArea()
            }
        }
    }

    private func downloadAndSign() async {
        guard cert.hasP12, cert.hasProfile else {
            status = "先在右上角导入证书（p12 + 描述文件）"
            return
        }
        busy = true
        defer { busy = false }
        do {
            let signed = try await SigningService().downloadSignPack(
                app: app, cert: cert) { stage in
                Task { @MainActor in status = stage.rawValue + "…" }
            }
            try installer.prepare(signed)
            status = "已签名，唤起安装；装完回桌面看图标"
            showInstall = true
        } catch {
            status = "失败：\(error.localizedDescription)"
        }
    }
}

struct CertView: View {
    @ObservedObject var cert: CertStore
    @State private var importing = false
    @State private var password = ""
    @State private var message = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("证书文件") {
                    LabeledContent("p12 证书", value: cert.hasP12 ? "已导入" : "未导入")
                    LabeledContent("描述文件", value: cert.hasProfile ? "已导入" : "未导入")
                    if let name = cert.certName {
                        LabeledContent("证书名称", value: name)
                    }
                    Button("导入 p12 / 描述文件") { importing = true }
                }
                Section("p12 密码") {
                    SecureField("密码（存钥匙串）", text: $password)
                    Button("保存密码") {
                        cert.savePassword(password)
                        message = "已保存"
                    }
                }
                if !message.isEmpty {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("签名证书")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $importing) {
                DocumentPicker { urls in
                    var ok = 0
                    for url in urls {
                        do { try cert.importFile(url); ok += 1 }
                        catch { message = "导入失败 \(url.lastPathComponent)：\(error.localizedDescription)" }
                    }
                    if ok > 0 { message = "已导入 \(ok) 个文件" }
                    cert.refresh()
                }
            }
        }
    }
}
