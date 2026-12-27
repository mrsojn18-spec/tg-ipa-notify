import SwiftUI

/// 全 App 统一的三级文字层级：不要再各写一套字号和深浅。
/// 一级 `textPrimary`   —— 名称、标题           headline / primary
/// 二级 `textSecondary` —— 说明、副标题句        subheadline / secondary
/// 三级 `textMeta`      —— 时间、大小、数量等    caption / tertiary
extension View {
    func textPrimary(_ font: Font = .headline) -> some View {
        self.font(font).foregroundStyle(.primary)
    }

    func textSecondary(_ font: Font = .subheadline) -> some View {
        self.font(font).foregroundStyle(.secondary)
    }

    func textMeta(_ font: Font = .caption) -> some View {
        self.font(font).foregroundStyle(.tertiary)
    }
}
