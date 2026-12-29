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

/// 顶部分类栏：Telegram 文件夹栏风格。
/// 一条玻璃胶囊轨道，选中项是一块独立胶囊背景，切换时用
/// matchedGeometryEffect 连续滑动；文字颜色/字重随选中状态过渡。
/// 分类多时横向滚动，选中项自动滚入可视区，文字不挤压不重叠。
struct GlassSegmentPicker: View {
    @Binding var selection: Int
    let titles: [String]
    @AppStorage("accent") private var accent = "red"
    @Namespace private var pillNamespace

    var body: some View {
        GeometryReader { geo in
          ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                        tab(title: title, index: index,
                            width: max((geo.size.width - 6) / CGFloat(max(titles.count, 1)) - 2, 72))
                            .id(index)
                    }
                }
                .padding(3)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background { track }
            .clipShape(Capsule(style: .continuous))
            .onChange(of: selection) { _, newValue in
                withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
          }
        }
        .frame(height: 40)
    }

    @ViewBuilder
    private var track: some View {
        if #available(iOS 26.0, *) {
            Capsule(style: .continuous)
                .fill(.clear)
                .glassEffect(.regular, in: Capsule())
        } else {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
        }
    }

    private func tab(title: String, index: Int, width: CGFloat) -> some View {
        let selected = selection == index
        return Button {
            guard selection != index else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                selection = index
            }
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected
                                 ? AccentColor.color(accent)
                                 : Color.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: width)
                .frame(height: 34)
                .background {
                    if selected {
                        Capsule(style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                            .matchedGeometryEffect(id: "selectedPill",
                                                   in: pillNamespace)
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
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
        for (index, title) in titles.enumerated()
        where control.titleForSegment(at: index) != title {
            control.setTitle(title, forSegmentAt: index)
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
