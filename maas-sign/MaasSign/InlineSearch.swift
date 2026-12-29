import SwiftUI
import UIKit

/// 页内搜索胶囊：点导航栏放大镜后出现，独立固定在标题下沿。
/// 背景走 glassCapsule()：iOS 26 是系统液态玻璃，内容从它底下滑过时会被折射/模糊。
struct InlineSearchCapsule: View {
    @Binding var text: String
    var placeholder: String = "搜索"
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glassCapsule()
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focused = true }
        }
    }
}

/// 固定在页面顶部的搜索层：整条独立于列表，左右 16、上下 6 留白。
struct FixedSearchBar: View {
    @Binding var text: String
    var placeholder: String = "搜索"

    var body: some View {
        InlineSearchCapsule(text: $text, placeholder: placeholder)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 6)
    }
}

/// 导航栏放大镜按钮：开合页内搜索，收起时清空关键词。
struct InlineSearchButton: View {
    @Binding var searching: Bool
    @Binding var query: String

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) {
                searching.toggle()
                if !searching { query = "" }
            }
        } label: {
            Image(systemName: searching ? "xmark" : "magnifyingglass")
        }
        .accessibilityLabel(searching ? "关闭搜索" : "搜索")
    }
}

/// 顶部搜索：直接用系统 UISearchController，不再手绘。
/// 手绘版和原生的差距在固定宽度、没有放大镜展开成搜索框的形变动画、
/// X 是独立按钮不和搜索框融合、字号偏小。系统搜索控制器这些全是原生的：
/// 工具栏里的放大镜玻璃钮点开展开、右边 X 收起、键盘和取消行为都跟系统走。
/// 之前关不掉的是 SwiftUI `.searchable` + 最小化工具栏那一层的状态 bug，
/// UIKit 的 searchController 不走那条路。
struct ControlledTopSearch: ViewModifier {
    @Binding var text: String
    var placeholder: String
    /// 旧手绘版的固定宽度参数，系统搜索栏自适应宽度，不再使用。
    var fieldWidth: CGFloat = 240

    func body(content: Content) -> some View {
        content.background {
            NativeSearchInstaller(text: $text, placeholder: placeholder)
                .frame(width: 0, height: 0)
        }
    }
}

private struct NativeSearchInstaller: UIViewControllerRepresentable {
    @Binding var text: String
    var placeholder: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIViewController(context: Context) -> InstallerViewController {
        let vc = InstallerViewController()
        vc.coordinator = context.coordinator
        vc.placeholder = placeholder
        return vc
    }

    func updateUIViewController(_ vc: InstallerViewController, context: Context) {
        vc.placeholder = placeholder
        let searchBar = context.coordinator.searchController.searchBar
        if searchBar.placeholder != placeholder {
            searchBar.placeholder = placeholder
        }
        if searchBar.text != text {
            searchBar.text = text
        }
    }

    static func dismantleUIViewController(_ vc: InstallerViewController,
                                          coordinator: Coordinator) {
        vc.uninstall()
    }

    final class Coordinator: NSObject, UISearchResultsUpdating, UISearchBarDelegate {
        private let text: Binding<String>
        let searchController = UISearchController(searchResultsController: nil)

        init(text: Binding<String>) {
            self.text = text
            super.init()
            searchController.searchResultsUpdater = self
            searchController.searchBar.delegate = self
            searchController.obscuresBackgroundDuringPresentation = false
            searchController.hidesNavigationBarDuringPresentation = false
            searchController.searchBar.autocapitalizationType = .none
            searchController.searchBar.autocorrectionType = .no
        }

        func updateSearchResults(for searchController: UISearchController) {
            let value = searchController.searchBar.text ?? ""
            if text.wrappedValue != value {
                text.wrappedValue = value
            }
        }

        func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
            text.wrappedValue = ""
        }
    }

    final class InstallerViewController: UIViewController {
        var coordinator: Coordinator?
        var placeholder = ""
        private weak var installedItem: UINavigationItem?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil { install() }
        }

        private func install() {
            guard let coordinator, installedItem == nil else { return }
            // SwiftUI 页面对应的宿主控制器在父链上，它的 navigationItem
            // 就是导航栏用的那一份。
            var target = parent
            while let vc = target, vc.navigationController == nil {
                target = vc.parent
            }
            guard let item = target?.navigationItem else { return }
            coordinator.searchController.searchBar.placeholder = placeholder
            item.searchController = coordinator.searchController
            // integratedButton = 工具栏里永远先是放大镜钮，点开才展开搜索框。
            // 旧的 inline 在有空间时会直接展开成长条，把标题挤到左边。
            if #available(iOS 26.0, *) {
                item.preferredSearchBarPlacement = .integratedButton
            } else {
                item.preferredSearchBarPlacement = .inline
            }
            item.hidesSearchBarWhenScrolling = true
            installedItem = item
        }

        func uninstall() {
            if installedItem?.searchController === coordinator?.searchController {
                installedItem?.searchController = nil
            }
            installedItem = nil
        }
    }
}

extension View {
    func controlledTopSearch(text: Binding<String>,
                             placeholder: String,
                             fieldWidth: CGFloat = 240) -> some View {
        modifier(ControlledTopSearch(text: text,
                                     placeholder: placeholder,
                                     fieldWidth: fieldWidth))
    }
}
