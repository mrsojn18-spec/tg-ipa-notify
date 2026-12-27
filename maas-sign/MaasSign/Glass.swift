import SwiftUI

/// 液态玻璃：iOS 26 用系统 glassEffect，低版本退回超薄毛玻璃，
/// 保证底栏/操作条是半透明玻璃，内容能从后面透出来而不是被盖死。
extension View {
    @ViewBuilder
    func glassBar() -> some View {
        if #available(iOS 26.0, *) {
            self.background {
                Rectangle()
                    .fill(.clear)
                    .glassEffect(.regular, in: .rect(cornerRadius: 0))
            }
        } else {
            self.background(.ultraThinMaterial)
        }
    }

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
