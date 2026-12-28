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
    /// 设置里可选两套实现，装一个包就能对比：
    /// A = 系统 UISegmentedControl；B = 每段各自一块系统玻璃胶囊。
    @AppStorage("segment-style") private var style = "A"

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
        .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
    }
}

/// B 方案：整条连续的系统玻璃胶囊 + 内侧一块淡白选中胶囊，支持按住左右拖动切换。
/// 玻璃只在外层铺一次（.regular），所以是一条连起来的，不像逐段玻璃那样中间断开；
/// 选中块用淡白半透明 + 亮边（和底栏选中指示器同一档观感），不是叠一层 clear 玻璃。
/// 整个类型只存在于 iOS 26（glassEffect 的最低版本），低版本由调用方退回系统分段控件。
@available(iOS 26.0, *)
private struct GlassCapsuleSegments: View {
    @Binding var selection: Int
    let titles: [String]
    @AppStorage("accent") private var accent = "red"
    /// 整条实测宽度，拖动时用它换算每段宽度。
    @State private var trackWidth: CGFloat = 0
    @State private var dragging = false
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                Text(title)
                    .font(.subheadline.weight(selection == index ? .semibold : .regular))
                    .foregroundStyle(selection == index
                                     ? AccentColor.color(accent)
                                     : Color.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background {
                        if selection == index {
                            // 和底栏选中项同一档：淡白半透明白胶囊 + 一圈亮边 + 极轻投影。
                            // 不能用 Glass.clear 叠玻璃——那档玻璃是把背景压暗，在浅色底上会发灰。
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.55))
                                .overlay {
                                    Capsule(style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.85), lineWidth: 1)
                                }
                                .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                                .matchedGeometryEffect(id: "pill", in: pill)
                                .scaleEffect(dragging ? 1.12 : 1.0)
                        }
                    }
                    .contentShape(Capsule())
                    .onTapGesture {
                        guard selection != index else { return }
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                            selection = index
                        }
                    }
            }
        }
        .padding(2)
        // 整条只铺一层玻璃：连续、不中断，选中高亮在它内侧。
        .glassEffect(.regular.interactive(), in: Capsule())
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { trackWidth = geo.size.width }
                    .onChange(of: geo.size.width) { _, width in trackWidth = width }
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !dragging { withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { dragging = true } }
                    guard trackWidth > 0, !titles.isEmpty else { return }
                    let segmentWidth = trackWidth / CGFloat(titles.count)
                    guard segmentWidth > 0 else { return }
                    let target = min(max(Int(value.location.x / segmentWidth), 0), titles.count - 1)
                    guard target != selection else { return }
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                        selection = target
                    }
                }
                .onEnded { _ in
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { dragging = false }
                }
        )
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
