import Flutter
import UIKit

/// 注册 iOS 26 原生液态玻璃底栏与迷你播放条视图。
final class LiquidGlassDockFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    LiquidGlassDockPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args as? [String: Any],
      messenger: messenger
    )
  }
}

/// 承载原生 UIGlassContainerEffect / UIGlassEffect 的悬浮导航栏与迷你播放条。
final class LiquidGlassDockPlatformView: NSObject, FlutterPlatformView {
  private static let coverCache = NSCache<NSString, UIImage>()

  private let rootView: UIView
  private let channel: FlutterMethodChannel
  private let containerEffectView: UIVisualEffectView
  private let stackView = UIStackView()

  // 悬浮迷你播放条
  private let playerGlassView: UIVisualEffectView
  private let coverImageView = UIImageView()
  private let coverPlaceholder = UIImageView()
  private let titleLabel = UILabel()
  private let artistLabel = UILabel()
  private let playButton = UIButton(type: .system)
  private let busyIndicator = UIActivityIndicatorView(style: .medium)
  private let openChevron = UIImageView()

  // 悬浮底部导航栏
  private let navGlassView: UIVisualEffectView
  private let navStackView = UIStackView()
  private let selectionPill = UIView()
  private var tabButtons: [DockTabButton] = []
  private var selectionPillCenterX: NSLayoutConstraint?
  private var selectionPillWidth: NSLayoutConstraint?

  private var selectedIndex: Int = 0
  private var accentColor: UIColor = .systemRed
  private var onAccentColor: UIColor = .white
  private var isDark: Bool = false
  private var currentCoverUrl: String = ""
  private var coverTask: URLSessionDataTask?

  private struct TabSpec {
    let label: String
    let icon: String
    let selectedIcon: String
  }

  private let defaultTabs: [TabSpec] = [
    TabSpec(label: "收听", icon: "dot.radiowaves.left.and.right", selectedIcon: "dot.radiowaves.left.and.right"),
    TabSpec(label: "曲库", icon: "music.note.list", selectedIcon: "music.note.list"),
    TabSpec(label: "收藏", icon: "bookmark", selectedIcon: "bookmark.fill"),
    TabSpec(label: "我的", icon: "person", selectedIcon: "person.fill"),
  ]

  init(
    frame: CGRect,
    viewId: Int64,
    arguments: [String: Any]?,
    messenger: FlutterBinaryMessenger
  ) {
    self.rootView = UIView(frame: frame)
    self.channel = FlutterMethodChannel(
      name: "thmr/ios_liquid_dock_\(viewId)",
      binaryMessenger: messenger
    )
    if #available(iOS 26.0, *) {
      let containerEffect = UIGlassContainerEffect()
      containerEffect.spacing = 10
      self.containerEffectView = UIVisualEffectView(effect: containerEffect)

      let playerGlass = UIGlassEffect(style: .regular)
      playerGlass.isInteractive = true
      self.playerGlassView = UIVisualEffectView(effect: playerGlass)

      let navGlass = UIGlassEffect(style: .regular)
      navGlass.isInteractive = true
      self.navGlassView = UIVisualEffectView(effect: navGlass)
    } else {
      self.containerEffectView = UIVisualEffectView(effect: nil)
      self.playerGlassView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
      self.navGlassView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    }

    super.init()
    setupViews()
    if let arguments {
      applyState(arguments, animated: false)
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "updateState":
        if let args = call.arguments as? [String: Any] {
          self.applyState(args, animated: true)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  deinit {
    coverTask?.cancel()
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView {
    rootView
  }

  private func setupViews() {
    rootView.backgroundColor = .clear
    rootView.isOpaque = false

    containerEffectView.translatesAutoresizingMaskIntoConstraints = false
    containerEffectView.backgroundColor = .clear
    rootView.addSubview(containerEffectView)

    stackView.axis = .vertical
    stackView.spacing = 8
    stackView.alignment = .fill
    stackView.distribution = .fill
    stackView.translatesAutoresizingMaskIntoConstraints = false
    containerEffectView.contentView.addSubview(stackView)

    NSLayoutConstraint.activate([
      containerEffectView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
      containerEffectView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
      containerEffectView.topAnchor.constraint(equalTo: rootView.topAnchor),
      containerEffectView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

      stackView.leadingAnchor.constraint(equalTo: containerEffectView.contentView.leadingAnchor, constant: 12),
      stackView.trailingAnchor.constraint(equalTo: containerEffectView.contentView.trailingAnchor, constant: -12),
      stackView.topAnchor.constraint(greaterThanOrEqualTo: containerEffectView.contentView.topAnchor),
      stackView.bottomAnchor.constraint(equalTo: containerEffectView.contentView.bottomAnchor, constant: -4),
    ])

    setupPlayerBar()
    setupNavBar()
  }

  private func setupPlayerBar() {
    playerGlassView.translatesAutoresizingMaskIntoConstraints = false
    playerGlassView.layer.cornerRadius = 22
    playerGlassView.layer.cornerCurve = .continuous
    playerGlassView.clipsToBounds = true
    playerGlassView.isHidden = true
    stackView.addArrangedSubview(playerGlassView)

    let heightConstraint = playerGlassView.heightAnchor.constraint(equalToConstant: 58)
    heightConstraint.priority = .defaultHigh
    heightConstraint.isActive = true

    // 整条播放条可点击回到收听页
    let openTap = UITapGestureRecognizer(target: self, action: #selector(handleOpenPlayer))
    playerGlassView.contentView.addGestureRecognizer(openTap)

    let coverContainer = UIView()
    coverContainer.translatesAutoresizingMaskIntoConstraints = false
    coverContainer.layer.cornerRadius = 10
    coverContainer.layer.cornerCurve = .continuous
    coverContainer.clipsToBounds = true
    coverContainer.backgroundColor = UIColor.secondarySystemFill

    coverPlaceholder.translatesAutoresizingMaskIntoConstraints = false
    coverPlaceholder.image = UIImage(systemName: "music.note")
    coverPlaceholder.contentMode = .scaleAspectFit
    coverPlaceholder.tintColor = .secondaryLabel
    coverContainer.addSubview(coverPlaceholder)

    coverImageView.translatesAutoresizingMaskIntoConstraints = false
    coverImageView.contentMode = .scaleAspectFill
    coverImageView.clipsToBounds = true
    coverContainer.addSubview(coverImageView)

    titleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.numberOfLines = 1

    artistLabel.font = .systemFont(ofSize: 12, weight: .regular)
    artistLabel.textColor = .secondaryLabel
    artistLabel.lineBreakMode = .byTruncatingTail
    artistLabel.numberOfLines = 1

    let textStack = UIStackView(arrangedSubviews: [titleLabel, artistLabel])
    textStack.axis = .vertical
    textStack.spacing = 2
    textStack.translatesAutoresizingMaskIntoConstraints = false
    textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    playButton.translatesAutoresizingMaskIntoConstraints = false
    playButton.layer.cornerRadius = 18
    playButton.clipsToBounds = true
    playButton.addTarget(self, action: #selector(handleTogglePlayback), for: .touchUpInside)

    busyIndicator.translatesAutoresizingMaskIntoConstraints = false
    busyIndicator.hidesWhenStopped = true
    busyIndicator.isUserInteractionEnabled = false
    playButton.addSubview(busyIndicator)

    openChevron.translatesAutoresizingMaskIntoConstraints = false
    openChevron.image = UIImage(
      systemName: "chevron.up",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
    )
    openChevron.tintColor = .secondaryLabel
    openChevron.contentMode = .scaleAspectFit
    openChevron.setContentHuggingPriority(.required, for: .horizontal)

    let row = UIStackView(arrangedSubviews: [coverContainer, textStack, playButton, openChevron])
    row.axis = .horizontal
    row.alignment = .center
    row.spacing = 10
    row.translatesAutoresizingMaskIntoConstraints = false
    playerGlassView.contentView.addSubview(row)

    NSLayoutConstraint.activate([
      coverContainer.widthAnchor.constraint(equalToConstant: 42),
      coverContainer.heightAnchor.constraint(equalToConstant: 42),
      coverPlaceholder.centerXAnchor.constraint(equalTo: coverContainer.centerXAnchor),
      coverPlaceholder.centerYAnchor.constraint(equalTo: coverContainer.centerYAnchor),
      coverPlaceholder.widthAnchor.constraint(equalToConstant: 18),
      coverPlaceholder.heightAnchor.constraint(equalToConstant: 18),
      coverImageView.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
      coverImageView.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
      coverImageView.topAnchor.constraint(equalTo: coverContainer.topAnchor),
      coverImageView.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

      playButton.widthAnchor.constraint(equalToConstant: 36),
      playButton.heightAnchor.constraint(equalToConstant: 36),
      busyIndicator.centerXAnchor.constraint(equalTo: playButton.centerXAnchor),
      busyIndicator.centerYAnchor.constraint(equalTo: playButton.centerYAnchor),

      openChevron.widthAnchor.constraint(equalToConstant: 18),

      row.leadingAnchor.constraint(equalTo: playerGlassView.contentView.leadingAnchor, constant: 10),
      row.trailingAnchor.constraint(equalTo: playerGlassView.contentView.trailingAnchor, constant: -12),
      row.topAnchor.constraint(equalTo: playerGlassView.contentView.topAnchor, constant: 8),
      row.bottomAnchor.constraint(equalTo: playerGlassView.contentView.bottomAnchor, constant: -8),
    ])
  }

  private func setupNavBar() {
    navGlassView.translatesAutoresizingMaskIntoConstraints = false
    navGlassView.layer.cornerRadius = 31
    navGlassView.layer.cornerCurve = .continuous
    navGlassView.clipsToBounds = true
    stackView.addArrangedSubview(navGlassView)

    let heightConstraint = navGlassView.heightAnchor.constraint(equalToConstant: 62)
    heightConstraint.priority = .defaultHigh
    heightConstraint.isActive = true

    selectionPill.translatesAutoresizingMaskIntoConstraints = false
    selectionPill.layer.cornerRadius = 25
    selectionPill.layer.cornerCurve = .continuous
    selectionPill.isUserInteractionEnabled = false
    navGlassView.contentView.addSubview(selectionPill)

    navStackView.axis = .horizontal
    navStackView.distribution = .fillEqually
    navStackView.alignment = .fill
    navStackView.spacing = 4
    navStackView.translatesAutoresizingMaskIntoConstraints = false
    navGlassView.contentView.addSubview(navStackView)

    NSLayoutConstraint.activate([
      navStackView.leadingAnchor.constraint(equalTo: navGlassView.contentView.leadingAnchor, constant: 6),
      navStackView.trailingAnchor.constraint(equalTo: navGlassView.contentView.trailingAnchor, constant: -6),
      navStackView.topAnchor.constraint(equalTo: navGlassView.contentView.topAnchor, constant: 5),
      navStackView.bottomAnchor.constraint(equalTo: navGlassView.contentView.bottomAnchor, constant: -5),

      selectionPill.topAnchor.constraint(equalTo: navGlassView.contentView.topAnchor, constant: 6),
      selectionPill.bottomAnchor.constraint(equalTo: navGlassView.contentView.bottomAnchor, constant: -6),
    ])

    for (idx, spec) in defaultTabs.enumerated() {
      let button = DockTabButton(
        index: idx,
        title: spec.label,
        iconName: spec.icon,
        selectedIconName: spec.selectedIcon
      )
      button.addTarget(self, action: #selector(handleTabTap(_:)), for: .touchUpInside)
      tabButtons.append(button)
      navStackView.addArrangedSubview(button)
    }

    if let first = tabButtons.first {
      selectionPillCenterX = selectionPill.centerXAnchor.constraint(equalTo: first.centerXAnchor)
      selectionPillWidth = selectionPill.widthAnchor.constraint(equalTo: first.widthAnchor)
      selectionPillCenterX?.isActive = true
      selectionPillWidth?.isActive = true
    }
  }

  private func applyState(_ args: [String: Any], animated: Bool) {
    if let dark = args["isDark"] as? Bool {
      isDark = dark
      rootView.overrideUserInterfaceStyle = dark ? .dark : .light
    }
    if let accentArgb = args["accentColor"] as? Int {
      accentColor = uiColor(from: accentArgb)
    }
    if let onAccentArgb = args["onAccentColor"] as? Int {
      onAccentColor = uiColor(from: onAccentArgb)
    }
    if let labels = args["labels"] as? [String], labels.count == tabButtons.count {
      for (index, label) in labels.enumerated() {
        tabButtons[index].updateTitle(label)
      }
    }

    let nextIndex = (args["selectedIndex"] as? Int) ?? selectedIndex
    selectedIndex = max(0, min(nextIndex, tabButtons.count - 1))

    // 同步主题强调色与选中的胶囊高亮
    selectionPill.backgroundColor = accentColor.withAlphaComponent(isDark ? 0.24 : 0.16)
    playButton.backgroundColor = accentColor
    playButton.tintColor = onAccentColor
    busyIndicator.color = onAccentColor
    titleLabel.textColor = .label
    artistLabel.textColor = .secondaryLabel

    for (idx, button) in tabButtons.enumerated() {
      button.apply(selected: idx == selectedIndex, accentColor: accentColor)
    }

    // 更新迷你播放条内容
    let showPlayer = (args["showPlayer"] as? Bool) ?? false
    let title = (args["trackTitle"] as? String) ?? "暂无播放"
    let artist = (args["trackArtist"] as? String) ?? "等待下一首"
    let playing = (args["playing"] as? Bool) ?? false
    let busy = (args["busy"] as? Bool) ?? false
    let coverUrl = (args["coverUrl"] as? String) ?? ""

    titleLabel.text = title
    artistLabel.text = artist
    updatePlayButton(playing: playing, busy: busy)
    updateCover(urlString: coverUrl)

    let updateLayout = {
      if self.playerGlassView.isHidden == showPlayer {
        self.playerGlassView.isHidden = !showPlayer
        self.playerGlassView.alpha = showPlayer ? 1 : 0
      }
      if self.selectedIndex < self.tabButtons.count {
        let target = self.tabButtons[self.selectedIndex]
        self.selectionPillCenterX?.isActive = false
        self.selectionPillCenterX = self.selectionPill.centerXAnchor.constraint(equalTo: target.centerXAnchor)
        self.selectionPillCenterX?.isActive = true
      }
      self.rootView.layoutIfNeeded()
    }

    if animated {
      UIView.animate(
        withDuration: 0.28,
        delay: 0,
        usingSpringWithDamping: 0.86,
        initialSpringVelocity: 0.4,
        options: [.allowUserInteraction, .beginFromCurrentState],
        animations: updateLayout
      )
    } else {
      updateLayout()
    }
  }

  private func updatePlayButton(playing: Bool, busy: Bool) {
    if busy {
      playButton.setImage(nil, for: .normal)
      busyIndicator.startAnimating()
      playButton.accessibilityLabel = "取消连接"
    } else {
      busyIndicator.stopAnimating()
      let symbol = playing ? "pause.fill" : "play.fill"
      let config = UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)
      playButton.setImage(UIImage(systemName: symbol, withConfiguration: config), for: .normal)
      playButton.accessibilityLabel = playing ? "暂停播放" : "播放"
    }
  }

  private func updateCover(urlString: String) {
    guard urlString != currentCoverUrl else { return }
    currentCoverUrl = urlString
    coverTask?.cancel()
    coverTask = nil

    guard !urlString.isEmpty, let url = URL(string: urlString) else {
      coverImageView.image = nil
      coverPlaceholder.isHidden = false
      return
    }
    if let cached = Self.coverCache.object(forKey: urlString as NSString) {
      coverImageView.image = cached
      coverPlaceholder.isHidden = true
      return
    }
    coverImageView.image = nil
    coverPlaceholder.isHidden = false
    let task = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
      guard let data, let image = UIImage(data: data) else { return }
      Self.coverCache.setObject(image, forKey: urlString as NSString)
      DispatchQueue.main.async {
        guard let self, self.currentCoverUrl == urlString else { return }
        self.coverImageView.image = image
        self.coverPlaceholder.isHidden = true
      }
    }
    coverTask = task
    task.resume()
  }

  @objc private func handleTabTap(_ sender: DockTabButton) {
    let idx = sender.tabIndex
    if idx != selectedIndex {
      selectedIndex = idx
      for (i, button) in tabButtons.enumerated() {
        button.apply(selected: i == idx, accentColor: accentColor)
      }
      UIView.animate(
        withDuration: 0.28,
        delay: 0,
        usingSpringWithDamping: 0.86,
        initialSpringVelocity: 0.4,
        options: [.allowUserInteraction, .beginFromCurrentState]
      ) {
        self.selectionPillCenterX?.isActive = false
        self.selectionPillCenterX = self.selectionPill.centerXAnchor.constraint(equalTo: sender.centerXAnchor)
        self.selectionPillCenterX?.isActive = true
        self.navGlassView.layoutIfNeeded()
      }
    }
    channel.invokeMethod("onSelectTab", arguments: idx)
  }

  @objc private func handleTogglePlayback() {
    channel.invokeMethod("onTogglePlayback", arguments: nil)
  }

  @objc private func handleOpenPlayer() {
    channel.invokeMethod("onOpenPlayer", arguments: nil)
  }

  private func uiColor(from argb: Int) -> UIColor {
    let a = CGFloat((argb >> 24) & 0xFF) / 255.0
    let r = CGFloat((argb >> 16) & 0xFF) / 255.0
    let g = CGFloat((argb >> 8) & 0xFF) / 255.0
    let b = CGFloat(argb & 0xFF) / 255.0
    return UIColor(red: r, green: g, blue: b, alpha: a)
  }
}

/// 单个底部导航按钮，提供图标与文字组合及无障碍语义。
private final class DockTabButton: UIControl {
  let tabIndex: Int
  private let iconName: String
  private let selectedIconName: String
  private let iconView = UIImageView()
  private let titleLabel = UILabel()

  init(index: Int, title: String, iconName: String, selectedIconName: String) {
    self.tabIndex = index
    self.iconName = iconName
    self.selectedIconName = selectedIconName
    super.init(frame: .zero)

    isAccessibilityElement = true
    accessibilityLabel = title
    accessibilityTraits = [.button]

    iconView.translatesAutoresizingMaskIntoConstraints = false
    iconView.contentMode = .scaleAspectFit

    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.text = title
    titleLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
    titleLabel.textAlignment = .center

    let stack = UIStackView(arrangedSubviews: [iconView, titleLabel])
    stack.axis = .vertical
    stack.alignment = .center
    stack.spacing = 2
    stack.isUserInteractionEnabled = false
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)

    NSLayoutConstraint.activate([
      iconView.heightAnchor.constraint(equalToConstant: 21),
      iconView.widthAnchor.constraint(equalToConstant: 24),
      stack.centerXAnchor.constraint(equalTo: centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
      stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4),
      stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
    ])
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var isHighlighted: Bool {
    didSet {
      alpha = isHighlighted ? 0.6 : 1.0
    }
  }

  func updateTitle(_ title: String) {
    titleLabel.text = title
    accessibilityLabel = title
  }

  func apply(selected: Bool, accentColor: UIColor) {
    let symbolName = selected ? selectedIconName : iconName
    let config = UIImage.SymbolConfiguration(pointSize: 18, weight: selected ? .semibold : .regular)
    iconView.image = UIImage(systemName: symbolName, withConfiguration: config)
    iconView.tintColor = selected ? accentColor : .secondaryLabel
    titleLabel.textColor = selected ? accentColor : .secondaryLabel
    titleLabel.font = .systemFont(ofSize: 10.5, weight: selected ? .bold : .medium)
    accessibilityTraits = selected ? [.button, .selected] : [.button]
  }
}
