import SwiftUI

/// 页内搜索条：点导航栏放大镜后冒出来，白胶囊 + 输入框 + 清空按钮，自动聚焦。
/// 顶栏不再挂系统搜索框，避免它在玻璃下沿画一条 1px 分隔线。
struct InlineSearchCapsule: View {
    @Binding var text: String
    var placeholder: String = "搜索"
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(.secondarySystemGroupedBackground), in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focused = true }
        }
    }
}

extension View {
    /// 列表里当搜索行用：清掉行背景、分隔线和内边距，只留胶囊本身。
    func inlineSearchRow() -> some View {
        self
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// 导航栏放大镜按钮：开合页内搜索，收起时清空关键词。
struct InlineSearchButton: View {
    @Binding var searching: Bool
    @Binding var query: String

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) {
                searching.toggle()
                if !searching { query = "" }
            }
        } label: {
            Image(systemName: searching ? "xmark" : "magnifyingglass")
        }
        .accessibilityLabel(searching ? "关闭搜索" : "搜索")
    }
}
