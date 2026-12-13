import Flutter
import UIKit

/// 负责在 iOS 26+ 上弹出原生液态玻璃菜单（iPhone 为自适应 Sheet，iPad 为锚定 Popover）。
final class LiquidGlassMenuPresenter {
  struct MenuItem {
    let index: Int
    let label: String
    let enabled: Bool
    let selected: Bool
  }

  static func present(arguments: [String: Any], result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      guard let host = topViewController() else {
        result(nil)
        return
      }
      let title = (arguments["title"] as? String) ?? ""
      let rawItems = (arguments["items"] as? [[String: Any]]) ?? []
      let items: [MenuItem] = rawItems.compactMap { entry in
        guard let index = entry["index"] as? Int,
              let label = entry["label"] as? String else {
          return nil
        }
        return MenuItem(
          index: index,
          label: label,
          enabled: (entry["enabled"] as? Bool) ?? true,
          selected: (entry["selected"] as? Bool) ?? false
        )
      }
      if items.isEmpty {
        result(nil)
        return
      }

      let isDark = (arguments["isDark"] as? Bool) ?? false
      let accentColor = (arguments["accentColor"] as? Int).map(uiColor(from:)) ?? .systemRed
      let usePopover = (arguments["usePopover"] as? Bool) ?? false
      let anchorRect = parseAnchorRect(arguments["anchor"] as? [String: Any])

      var completed = false
      let finish: (Int?) -> Void = { picked in
        guard !completed else { return }
        completed = true
        result(picked)
      }

      let menuVC = LiquidGlassMenuViewController(
        menuTitle: title,
        items: items,
        accentColor: accentColor,
        isDark: isDark,
        onComplete: finish
      )

      let nav = UINavigationController(rootViewController: menuVC)
      nav.overrideUserInterfaceStyle = isDark ? .dark : .light
      nav.view.tintColor = accentColor
      // 保持容器背景透明，让 iOS 26 的 Sheet / Popover 自动呈现原生液态玻璃材质。
      nav.view.backgroundColor = .clear

      let rowHeight: CGFloat = 50
      let headerHeight: CGFloat = 56
      let contentHeight = min(CGFloat(items.count) * rowHeight + headerHeight + 16, 480)
      nav.preferredContentSize = CGSize(width: 280, height: contentHeight)

      if usePopover, let anchorRect {
        nav.modalPresentationStyle = .popover
        if let popover = nav.popoverPresentationController {
          popover.sourceView = host.view
          popover.sourceRect = anchorRect
          popover.permittedArrowDirections = [.up, .down]
          popover.delegate = menuVC
        }
      } else {
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
          sheet.prefersGrabberVisible = true
          sheet.prefersScrollingExpandsWhenScrolledToEdge = true
          if #available(iOS 16.0, *) {
            let fitDetent = UISheetPresentationController.Detent.custom(
              identifier: .init("thmr-menu-fit")
            ) { context in
              min(contentHeight, context.maximumDetentValue * 0.85)
            }
            sheet.detents = [fitDetent, .large()]
          } else {
            sheet.detents = [.medium(), .large()]
          }
          sheet.delegate = menuVC
        }
      }

      host.present(nav, animated: true)
    }
  }

  private static func parseAnchorRect(_ raw: [String: Any]?) -> CGRect? {
    guard let raw,
          let x = (raw["x"] as? NSNumber)?.doubleValue,
          let y = (raw["y"] as? NSNumber)?.doubleValue,
          let w = (raw["width"] as? NSNumber)?.doubleValue,
          let h = (raw["height"] as? NSNumber)?.doubleValue else {
      return nil
    }
    return CGRect(x: x, y: y, width: max(1, w), height: max(1, h))
  }

  private static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
    let keyWindow = scenes
      .flatMap(\.windows)
      .first(where: \.isKeyWindow)
      ?? scenes.flatMap(\.windows).first
    var current = keyWindow?.rootViewController
    while let presented = current?.presentedViewController {
      current = presented
    }
    return current
  }

  private static func uiColor(from argb: Int) -> UIColor {
    let a = CGFloat((argb >> 24) & 0xFF) / 255.0
    let r = CGFloat((argb >> 16) & 0xFF) / 255.0
    let g = CGFloat((argb >> 8) & 0xFF) / 255.0
    let b = CGFloat(argb & 0xFF) / 255.0
    return UIColor(red: r, green: g, blue: b, alpha: a)
  }
}

/// 透明列表菜单视图控制器，依托 iOS 26 原生容器呈现液态玻璃背景。
private final class LiquidGlassMenuViewController: UIViewController,
  UITableViewDataSource,
  UITableViewDelegate,
  UISheetPresentationControllerDelegate,
  UIPopoverPresentationControllerDelegate
{
  private let menuTitle: String
  private let items: [LiquidGlassMenuPresenter.MenuItem]
  private let accentColor: UIColor
  private let isDark: Bool
  private let onComplete: (Int?) -> Void
  private let tableView = UITableView(frame: .zero, style: .plain)

  init(
    menuTitle: String,
    items: [LiquidGlassMenuPresenter.MenuItem],
    accentColor: UIColor,
    isDark: Bool,
    onComplete: @escaping (Int?) -> Void
  ) {
    self.menuTitle = menuTitle
    self.items = items
    self.accentColor = accentColor
    self.isDark = isDark
    self.onComplete = onComplete
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    overrideUserInterfaceStyle = isDark ? .dark : .light
    view.backgroundColor = .clear
    view.tintColor = accentColor

    title = menuTitle
    navigationItem.rightBarButtonItem = UIBarButtonItem(
      barButtonSystemItem: .close,
      target: self,
      action: #selector(handleClose)
    )

    tableView.translatesAutoresizingMaskIntoConstraints = false
    tableView.backgroundColor = .clear
    tableView.separatorInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
    tableView.rowHeight = 50
    tableView.dataSource = self
    tableView.delegate = self
    tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
    view.addSubview(tableView)

    NSLayoutConstraint.activate([
      tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
      tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    if isBeingDismissed || navigationController?.isBeingDismissed == true {
      onComplete(nil)
    }
  }

  @objc private func handleClose() {
    dismiss(animated: true) { [onComplete] in
      onComplete(nil)
    }
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    onComplete(nil)
  }

  func adaptivePresentationStyle(for controller: UIPresentationController) -> UIModalPresentationStyle {
    .none
  }

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    items.count
  }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
    let item = items[indexPath.row]
    var content = cell.defaultContentConfiguration()
    content.text = item.label
    content.textProperties.font = .systemFont(ofSize: 16, weight: item.selected ? .semibold : .regular)
    if !item.enabled {
      content.textProperties.color = .tertiaryLabel
    } else if item.selected {
      content.textProperties.color = accentColor
    } else {
      content.textProperties.color = .label
    }
    cell.contentConfiguration = content
    cell.backgroundColor = .clear
    cell.selectionStyle = item.enabled ? .default : .none
    cell.isUserInteractionEnabled = item.enabled
    cell.accessoryType = item.selected ? .checkmark : .none
    cell.tintColor = accentColor
    return cell
  }

  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    let item = items[indexPath.row]
    guard item.enabled else { return }
    dismiss(animated: true) { [onComplete] in
      onComplete(item.index)
    }
  }
}
