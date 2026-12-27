import Foundation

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
