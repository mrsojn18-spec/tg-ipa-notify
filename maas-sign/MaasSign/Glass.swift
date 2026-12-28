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

/// 顶部交给 iOS 26 系统自带的 Liquid Glass：内容从栏下滚过时由系统做
/// 「滚动边缘效果」的模糊过渡，标题和工具按钮浮在上面。
/// 注意：绝不能再用 UINavigationBarAppearance 铺材质，那会覆盖掉系统的玻璃，变成一条灰带。
enum GlassChrome {
    static func applyNavigationBar() {
        // 低版本没有 Liquid Glass，用超薄模糊顶栏；iOS 26 及以上保持系统默认外观。
        guard #unavailable(iOS 26.0) else { return }
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterial)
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

extension View {
    /// 顶部滚动边缘交给系统默认：内容从导航栏底下经过时会被真正模糊掉，
    /// 而不是之前 `.soft` 那种只做淡出、字还读得出来。低版本无副作用。
    @ViewBuilder
    func topEdgeBlur() -> some View {
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }
}

extension View {
    @ViewBuilder
    func minimizedSearchToolbar() -> some View {
        if #available(iOS 26.0, *) {
            self.searchToolbarBehavior(.minimize)
        } else {
            self
        }
    }
}
