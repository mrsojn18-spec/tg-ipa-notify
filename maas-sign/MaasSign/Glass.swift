import SwiftUI
import UIKit

/// 液态玻璃：iOS 26 用系统 glassEffect，低版本退回超薄毛玻璃，
/// 保证底栏/操作条是半透明玻璃，内容能从后面透出来而不是被盖死。
extension View {
    @ViewBuilder
    func glassButtonStyle(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent)
            } else {
                self.buttonStyle(.bordered)
            }
        }
    }
}

/// 顶部导航栏统一成毛玻璃：标题和按钮浮在内容上，内容从栏下穿过而不是被一条实底遮死。
enum GlassChrome {
    static func applyNavigationBar() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        // iOS 26 交给系统：栏底完全透明，页面背景原样透上来，不再叠一层材质变成灰条。
        if #available(iOS 26.0, *) {
            appearance.backgroundEffect = nil
        } else {
            appearance.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterial)
        }
        appearance.backgroundColor = .clear
        appearance.shadowColor = .clear
        let bar = UINavigationBar.appearance()
        bar.isTranslucent = true
        bar.standardAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        bar.compactAppearance = appearance
        bar.compactScrollEdgeAppearance = appearance
    }
}
