import SwiftUI

/// 页内搜索胶囊：点导航栏放大镜后出现，独立固定在标题下沿，
/// 背景是系统液态玻璃，内容从它底下滑过时会被折射/模糊。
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
        .glassCapsule()
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focused = true }
        }
    }
}

/// 固定在页面顶部的搜索层：整条独立于列表，左右 16、上下 6 留白。
struct FixedSearchBar: View {
    @Binding var text: String
    var placeholder: String = "搜索"

    var body: some View {
        InlineSearchCapsule(text: $text, placeholder: placeholder)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 6)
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
