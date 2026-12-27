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
