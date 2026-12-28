import SwiftUI
import UIKit

/// 统一的键盘收口：任何页面只要有输入框，滑动列表或点键盘上方「完成」
/// 都能立刻把键盘收回，不用再去找返回键。
enum Keyboard {
    static func dismiss() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

extension View {
    /// 键盘顶部加一个「完成」按钮，点一下收回键盘。
    func keyboardDoneBar() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { Keyboard.dismiss() }
            }
        }
    }

    /// 键盘弹出时一滑动就收起，不遮挡内容。
    func keyboardDismissOnScroll() -> some View {
        scrollDismissesKeyboard(.immediately)
    }
}

/// 底部固定操作条：页面里一弹键盘就自动藏起来（淡出），键盘收起再淡入回来，
/// 不让操作条顶在键盘上方挡住内容。项目详情、选择应用等页面统一用这一套。
private struct KeyboardAwareBottomBar<Bar: View>: ViewModifier {
    @ViewBuilder var bar: () -> Bar
    @State private var keyboardUp = false

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !keyboardUp {
                    bar().transition(.opacity)
                }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: UIResponder.keyboardWillShowNotification)) { _ in
                withAnimation(.snappy(duration: 0.2)) { keyboardUp = true }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation(.snappy(duration: 0.2)) { keyboardUp = false }
            }
    }
}

extension View {
    /// 挂一条底部操作条，并让它随键盘自动隐藏/恢复。
    func keyboardAwareBottomBar<Bar: View>(@ViewBuilder _ bar: @escaping () -> Bar) -> some View {
        modifier(KeyboardAwareBottomBar(bar: bar))
    }
}
