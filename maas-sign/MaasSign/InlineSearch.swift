import SwiftUI

/// 页内搜索胶囊：点导航栏放大镜后出现，独立固定在标题下沿。
/// 背景走 glassCapsule()：iOS 26 是系统液态玻璃，内容从它底下滑过时会被折射/模糊。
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

/// 顶部玻璃搜索栏，自己控制开关状态。
/// 不用系统 `.searchable` + `.searchToolbarBehavior(.minimize)`：
/// iOS 27 在 TabView 里关搜索时系统状态不同步，第二次起 X 关不掉。
/// 外观照系统那种：右上角放大镜，点开整条玻璃搜索框占标题位，右边 X 收起。
struct ControlledTopSearch: ViewModifier {
    @Binding var text: String
    var placeholder: String
    var fieldWidth: CGFloat
    @State private var presented = false
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .toolbar {
                if presented {
                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 6) {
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
                                .onSubmit { focused = false }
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
                        .padding(.vertical, 8)
                        .frame(width: fieldWidth)
                        .glassCapsule()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if presented {
                            focused = false
                            withAnimation(.snappy(duration: 0.2)) {
                                presented = false
                                text = ""
                            }
                        } else {
                            withAnimation(.snappy(duration: 0.2)) {
                                presented = true
                            }
                        }
                    } label: {
                        Image(systemName: presented ? "xmark" : "magnifyingglass")
                    }
                    .accessibilityLabel(presented ? "关闭搜索" : "搜索")
                }
            }
            .onChange(of: presented) { _, isPresented in
                guard isPresented else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    if presented { focused = true }
                }
            }
    }
}

extension View {
    func controlledTopSearch(text: Binding<String>,
                             placeholder: String,
                             fieldWidth: CGFloat = 240) -> some View {
        modifier(ControlledTopSearch(text: text,
                                     placeholder: placeholder,
                                     fieldWidth: fieldWidth))
    }
}
