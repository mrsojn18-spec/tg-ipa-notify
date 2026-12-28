import SwiftUI

/// 液态玻璃胶囊：iOS 26 用系统玻璃（内容从下面滑过时会被折射、模糊、带高光），
/// 低版本退回超薄材质兜底。
extension View {
    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(iOS 26.0, *) {
            // 和底栏同一档通透度：用 clear 变体，后面的内容能透出来。
            self.glassEffect(.clear, in: .capsule)
        } else {
            self.background(.ultraThinMaterial, in: Capsule(style: .continuous))
        }
    }
}

/// 应用页三段标题。
let appSegmentTitles = ["未签名", "已签名", "批量"]

/// 悬浮玻璃分段条：与底栏同一套液态玻璃，两端等宽、选中块是白色胶囊。
struct GlassSegmentPicker: View {
    @Binding var selection: Int
    let titles: [String]
    @Namespace private var pill
    @AppStorage("accent") private var accent = "red"

    /// 选中块：半透明白色高亮，和底栏选中项一个性质，后面的卡片能隐约透出。
    private var pillColor: Color { Color.white.opacity(0.55) }
    /// 选中文字：跟底栏一样用主题色。
    private var selectedColor: Color { AccentColor.color(accent) }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                Button {
                    guard selection != index else { return }
                    // 和底栏一致的弹簧，而不是单独的 snappy。
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                        selection = index
                    }
                } label: {
                    Text(title)
                        .font(.subheadline.weight(selection == index ? .semibold : .regular))
                        .foregroundStyle(selection == index ? selectedColor : Color.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background {
                            if selection == index {
                                Capsule(style: .continuous)
                                    .fill(pillColor)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                                    .shadow(color: .black.opacity(0.08), radius: 4, y: 1)
                            }
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .glassCapsule()
    }
}

/// 跟随内容滚动、吸到导航栏下沿就停住的分段条。
/// 只管胶囊本身这一层玻璃，四周留白透明，卡片会从它两侧和上下穿过去。
struct FloatingSegmentHeader: View {
    @Binding var selection: Int
    let titles: [String]
    /// 胶囊上沿到导航栏/搜索框玻璃下沿的留白。带搜索框的页面传 0，让胶囊贴住玻璃，避免露出清晰内容带。
    var topPadding: CGFloat = 6
    /// 胶囊下沿留白。
    var bottomPadding: CGFloat = 6

    var body: some View {
        GlassSegmentPicker(selection: $selection, titles: titles)
            .padding(.horizontal, 16)
            .padding(.top, topPadding)
            .padding(.bottom, bottomPadding)
            .frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets())
    }
}
