import Foundation
import SwiftUI

extension Notification.Name {
    /// 文件目录（InputFile / Downloads / Output）发生变化，列表页据此重新扫描。
    static let filesChanged = Notification.Name("maas.filesChanged")
}

/// 列表小字里的时间统一成「2026/12/27 15:54」这种写法。
enum Stamp {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy/MM/dd HH:mm"
        return f
    }()

    static func date(_ date: Date) -> String {
        formatter.string(from: date)
    }
}

/// 证书名、描述文件名这类可能很长的一行文字：只占一行，
/// 放不下时字号自动缩小（最小 65%），仍放不下就在中间截断。
private struct OneLineFit: ViewModifier {
    func body(content: Content) -> some View {
        content
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .truncationMode(.middle)
    }
}

extension View {
    func oneLineFit() -> some View { modifier(OneLineFit()) }
}
