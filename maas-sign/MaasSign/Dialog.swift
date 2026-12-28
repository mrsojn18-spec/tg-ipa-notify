import SwiftUI

/// 居中弹窗：所有「改参数 / 编辑字段」都在屏幕中央的小卡片里完成，
/// 不再从底部滑出一整片 sheet。
extension View {
    func centeredDialog<C: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> C
    ) -> some View {
        modifier(CenteredDialogModifier(isPresented: isPresented, dialogContent: content))
    }
}

private struct CenteredDialogModifier<DialogContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    let dialogContent: () -> DialogContent

    func body(content: Content) -> some View {
        content.overlay {
            ZStack {
                if isPresented {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()
                        .transition(.opacity)
                        .onTapGesture { isPresented = false }
                    dialogContent()
                        .transition(.scale(scale: 0.94).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.16), value: isPresented)
        }
    }
}

private struct DialogHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 弹窗容器：居中标题 +（可选）居中说明 + 可滚动内容 + 底部并排按钮。
/// 视觉基准是系统编辑弹窗：实心白卡、大圆角、灰色输入框、并排胶囊按钮。
struct DialogPanel<Content: View>: View {
    let title: String
    var subtitle: String?
    var confirmTitle: String = "保存"
    var confirmDisabled: Bool = false
    var showsCancel: Bool = true
    var maxContentHeight: CGFloat = 360
    let onCancel: () -> Void
    let onConfirm: () -> Void
    let content: Content

    @State private var contentHeight: CGFloat = 0

    init(
        title: String,
        subtitle: String? = nil,
        confirmTitle: String = "保存",
        confirmDisabled: Bool = false,
        showsCancel: Bool = true,
        maxContentHeight: CGFloat = 360,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.confirmTitle = confirmTitle
        self.confirmDisabled = confirmDisabled
        self.showsCancel = showsCancel
        self.maxContentHeight = maxContentHeight
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .multilineTextAlignment(.center)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)

            ScrollView {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: DialogHeightKey.self,
                                                   value: proxy.size.height)
                        }
                    )
            }
            .frame(height: min(max(contentHeight, 1), maxContentHeight))
            .scrollBounceBehavior(.basedOnSize)
            .onPreferenceChange(DialogHeightKey.self) { contentHeight = $0 }

            HStack(spacing: 8) {
                if showsCancel {
                    Button(action: onCancel) {
                        Text("取消")
                            .font(.system(size: 17))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Color(.systemFill), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button(action: onConfirm) {
                    Text(confirmTitle)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(confirmDisabled ? .secondary : .primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(confirmDisabled
                                    ? Color(.systemFill).opacity(0.6)
                                    : Color(.systemBackground).opacity(0.92),
                                    in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(confirmDisabled)
            }
        }
        .padding(20)
        .frame(width: 316)
        .background {
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .fill(.regularMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 34, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground).opacity(0.72))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .strokeBorder(Color.white.opacity(0.5), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.18), radius: 40, y: 18)
    }
}

/// 弹窗内的小节标题。
struct DialogSectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).textSecondary(.caption)
    }
}

/// 弹窗内的输入框：和系统编辑弹窗同一个观感——浅灰底、圆角、单行。
struct DialogField: View {
    let placeholder: String
    @Binding var text: String
    var keyboardType: UIKeyboardType = .default

    var body: some View {
        TextField(placeholder, text: $text)
            .font(.system(size: 17))
            .keyboardType(keyboardType)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textFieldStyle(.plain)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color(.systemFill),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
