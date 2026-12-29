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

/// 按 Telegram 的做法重做：玻璃容器 + 独立的选中玻璃气泡。
/// Telegram 的 GlassBackgroundView 在 iOS 26 上把多个玻璃元素放进
/// UIGlassContainerEffect，靠近时像水滴一样融合形变；按压有 TouchEffect
/// （弹簧放大、沿拖动方向拉伸、手指处径向高光）。SwiftUI 对应
/// GlassEffectContainer，这里照这个结构做：整条轨道一块玻璃，选中气泡是
/// 另一块带白色调的交互玻璃，拖动时连续跟手而不是一格一格跳。
/// 整个类型只存在于 iOS 26，低版本由调用方退回系统分段控件。
@available(iOS 26.0, *)
private struct GlassCapsuleSegments: View {
    @Binding var selection: Int
    let titles: [String]
    @AppStorage("accent") private var accent = "red"
    /// 整条实测宽度，拖动时用它换算每段宽度。
    @State private var trackWidth: CGFloat = 0
    @State private var dragging = false
    /// 拖动中气泡中心相对选中段中心的偏移，松手弹簧归零。
    @State private var dragOffset: CGFloat = 0
    /// 手指当前位置，给径向高光定位。
    @State private var touchX: CGFloat = 0
    /// 拖动速度换算的拉伸量，停手自动回落。
    @State private var stretch: CGFloat = 0
    @State private var lastDragX: CGFloat?
    @State private var lastDragTime: Date?

    private var segmentWidth: CGFloat {
        trackWidth > 0 && !titles.isEmpty ? trackWidth / CGFloat(titles.count) : 0
    }

    /// 气泡当前压住的段：拖动中按气泡位置算，静止时就是选中段。
    private var highlightedIndex: Int {
        guard segmentWidth > 0 else { return selection }
        let center = segmentWidth * (CGFloat(selection) + 0.5) + dragOffset
        return min(max(Int(center / segmentWidth), 0), titles.count - 1)
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let segW = titles.isEmpty ? width : width / CGFloat(titles.count)
            ZStack {
                // 容器里只放两块玻璃。文字必须在容器外叠加：
                // 放容器里会被玻璃层盖住，按住时整条发白、字看不清。
                GlassEffectContainer(spacing: 12) {
                    ZStack {
                        // 轨道：一块连续玻璃。
                        Capsule(style: .continuous)
                            .fill(.clear)
                            .glassEffect(.regular, in: Capsule())
                        // 选中气泡：独立的交互玻璃，带一点白色调和轨道区分。
                        Capsule(style: .continuous)
                            .fill(.clear)
                            .frame(width: max(segW - 4, 0), height: 44)
                            .glassEffect(.clear.interactive(),
                                         in: Capsule())
                            .overlay {
                                Text(titles.indices.contains(highlightedIndex)
                                     ? titles[highlightedIndex] : "")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(AccentColor.color(accent))
                                    .lineLimit(1)
                                    .scaleEffect(dragging ? 1.1 : 1.0)
                            }
                            .scaleEffect(x: (dragging ? 1.03 : 1.0) + stretch,
                                         y: dragging ? 1.08 : 1.0)
                            .offset(x: -width / 2 + segW * (CGFloat(selection) + 0.5) + dragOffset)
                    }
                }
                HStack(spacing: 0) {
                    ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                        Text(title)
                            .font(.subheadline.weight(highlightedIndex == index ? .semibold : .regular))
                            .foregroundStyle(highlightedIndex == index
                                             ? AccentColor.color(accent)
                                             : Color.primary)
                            .opacity(highlightedIndex == index ? 0 : 1)
                            .lineLimit(1)
                            .frame(width: segW)
                    }
                }
                .allowsHitTesting(false)
                // TouchEffect 的径向高光：跟着手指走，松手淡出。
                if dragging {
                    RadialGradient(colors: [.white.opacity(0.25), .clear],
                                   center: .center,
                                   startRadius: 0, endRadius: 60)
                        .frame(width: 120, height: 72)
                        .offset(x: touchX - width / 2)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Capsule())
            .onAppear { trackWidth = width }
            .onChange(of: width) { _, newWidth in trackWidth = newWidth }
        }
        .frame(height: 48)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard segmentWidth > 0 else { return }
                    if !dragging {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                            dragging = true
                        }
                        lastDragX = value.location.x
                        lastDragTime = value.time
                    }
                    touchX = value.location.x
                    // 气泡连续跟手，夹在第一段和最后一段中心之间。
                    let center = segmentWidth * (CGFloat(selection) + 0.5)
                    let minOffset = segmentWidth * 0.5 - center
                    let maxOffset = trackWidth - segmentWidth * 0.5 - center
                    dragOffset = min(max(value.location.x - center, minOffset), maxOffset)
                    // 速度越快拉伸越多，模拟水滴被拖长的形变。
                    if let lastX = lastDragX, let lastTime = lastDragTime {
                        let dt = max(value.time.timeIntervalSince(lastTime), 0.001)
                        let velocity = abs(value.location.x - lastX) / CGFloat(dt)
                        stretch = min(velocity / 9000, 0.07)
                    }
                    lastDragX = value.location.x
                    lastDragTime = value.time
                }
                .onEnded { value in
                    guard segmentWidth > 0 else {
                        dragging = false
                        return
                    }
                    let target = min(max(Int(value.location.x / segmentWidth), 0),
                                     titles.count - 1)
                    lastDragX = nil
                    lastDragTime = nil
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                        selection = target
                        dragOffset = 0
                        stretch = 0
                        dragging = false
                    }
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
