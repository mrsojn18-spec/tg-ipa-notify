import SwiftUI
import UIKit

/// 悬浮胶囊的统一玻璃：全 App 的搜索框都走这里。
/// iOS 26 用系统 glassEffect（有折射和亮边，和分段条/底栏同一套玻璃），
/// 低版本才退回超薄材质。
extension View {
    @ViewBuilder
    func glassCapsule() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            self.background(.ultraThinMaterial, in: Capsule(style: .continuous))
        }
    }
}

/// 应用页三段标题。
let appSegmentTitles = ["未签名", "已签名", "批量"]

/// 顶部分段条：与底栏同源的系统控件。
/// 底栏是系统 TabView 的 Liquid Glass，玻璃底、选中块、切换动效都由 UIKit 绘制；
/// 这里直接搭载系统 UISegmentedControl，把选中项文字染成主题色，观感与底栏一致。
struct GlassSegmentPicker: View {
    @Binding var selection: Int
    let titles: [String]
    @AppStorage("accent") private var accent = "red"

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                GlassCapsuleSegments(selection: $selection, titles: titles)
            } else {
                NativeSegmented(selection: $selection,
                                titles: titles,
                                accent: UIColor(AccentColor.color(accent)))
                    .frame(maxWidth: .infinity)
            }
        }
        // 极轻的一层投影：让它像浮在卡片之上，而不是贴上去。
        .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
    }
}

@available(iOS 26.0, *)
private struct GlassCapsuleSegments: View {
    @Binding var selection: Int
    let titles: [String]
    @GestureState private var dragX: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let count = max(titles.count, 1)
            let segW = geo.size.width / CGFloat(count)
            let rest = segW * (CGFloat(selection) + 0.5)
            let center = min(max(dragX ?? rest, segW / 2), geo.size.width - segW / 2)
            let current = min(max(Int(center / segW), 0), count - 1)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: max(segW - 6, 0), height: 38)
                    .offset(x: center - segW / 2 + 3)

                HStack(spacing: 0) {
                    ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                        Text(title)
                            .font(.subheadline.weight(current == index ? .semibold : .medium))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .frame(width: segW, height: 44)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { selection = index }
                    }
                }
            }
            .contentShape(Capsule())
            .glassEffect(.regular, in: Capsule())
            .animation(.snappy, value: center)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($dragX) { value, state, _ in state = value.location.x }
                    .onEnded { value in
                        selection = min(max(Int(value.location.x / segW), 0), count - 1)
                    }
            )
        }
        .frame(height: 44)
    }
}

/// UISegmentedControl 的 SwiftUI 包装：只做主题色与字重的补充，外观交给系统。
private struct NativeSegmented: UIViewRepresentable {
    @Binding var selection: Int
    let titles: [String]
    let accent: UIColor

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl(items: titles)
        control.selectedSegmentIndex = selection
        control.addTarget(context.coordinator,
                          action: #selector(Coordinator.valueChanged(_:)),
                          for: .valueChanged)
        // 让控件按 SwiftUI 给的宽度铺开，各段等宽。
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        if control.numberOfSegments != titles.count {
            control.removeAllSegments()
            for (index, title) in titles.enumerated() {
                control.insertSegment(withTitle: title, at: index, animated: false)
            }
        }
        if control.selectedSegmentIndex != selection {
            control.selectedSegmentIndex = selection
        }
        control.setTitleTextAttributes([
            .font: UIFont.systemFont(ofSize: 15, weight: .regular),
            .foregroundColor: UIColor.secondaryLabel
        ], for: .normal)
        control.setTitleTextAttributes([
            .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: accent
        ], for: .selected)
    }

    final class Coordinator: NSObject {
        private let selection: Binding<Int>
        init(selection: Binding<Int>) { self.selection = selection }
        @objc func valueChanged(_ sender: UISegmentedControl) {
            selection.wrappedValue = sender.selectedSegmentIndex
        }
    }
}

/// 跟随内容滚动、吸到导航栏下沿就停住的分段条。
/// 只管控件这一层，四周留白透明，卡片会从它两侧和上下穿过去。
struct FloatingSegmentHeader: View {
    @Binding var selection: Int
    let titles: [String]
    /// 控件上沿到导航栏/搜索框玻璃下沿的留白。默认 0：贴住上方玻璃，滚动时内容从控件下穿过，
    /// 不会在控件上方留下一条清晰的卡片边，也不会显得“贴在卡片上”。
    var topPadding: CGFloat = 0
    /// 控件下沿留白。默认 0，让下面的卡片紧贴控件，看起来是浮在内容上的一层。
    var bottomPadding: CGFloat = 0

    var body: some View {
        GlassSegmentPicker(selection: $selection, titles: titles)
            .padding(.horizontal, 16)
            .padding(.top, topPadding)
            .padding(.bottom, bottomPadding)
            .frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets())
    }
}
