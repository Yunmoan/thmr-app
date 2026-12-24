import Flutter
import UIKit

/// 注册 iOS 26 原生液态玻璃底栏（原生 UITabBar）与悬浮迷你播放条视图。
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

/// 承载系统原生 UITabBar（自带 iOS 26 放大镜液态透镜与滑动拖拽交互）以及悬浮液态玻璃迷你播放条。
final class LiquidGlassDockPlatformView: NSObject, FlutterPlatformView, UITabBarDelegate {
  private static let coverCache = NSCache<NSString, UIImage>()

  private let rootView: UIView
  private let channel: FlutterMethodChannel

  // 悬浮迷你播放条（独立于 UITabBar 上方，保留系统完整的光学边缘折射）
  private let playerEffect: UIVisualEffect
  private let playerGlassView: UIVisualEffectView
  private let playerHitControl = UIControl()
  private let coverImageView = UIImageView()
  private let coverPlaceholder = UIImageView()
  private let titleLabel = UILabel()
  private let artistLabel = UILabel()
  private let playButton = UIButton(type: .system)
  private let busyIndicator = UIActivityIndicatorView(style: .medium)
  private let openChevron = UIImageView()

  // 系统原生 UITabBar：在 iOS 26 上自动具备悬浮液态玻璃胶囊、放大镜拖拽折射与弹性物理反馈
  private let tabBar = UITabBar()
  private var tabItems: [UITabBarItem] = []

  private var selectedIndex: Int = 0
  private var isPlayerVisible: Bool = false
  private var accentColor: UIColor = .systemRed
  private var onAccentColor: UIColor = .white
  private var isDark: Bool = false
  private var currentCoverUrl: String = ""
  private var coverTask: URLSessionDataTask?
  private let lightImpact = UIImpactFeedbackGenerator(style: .light)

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
      let playerGlass = UIGlassEffect(style: .regular)
      playerGlass.isInteractive = true
      self.playerEffect = playerGlass
    } else {
      self.playerEffect = UIBlurEffect(style: .systemChromeMaterial)
    }

    self.playerGlassView = UIVisualEffectView(effect: nil)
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
    // 不裁剪子视图边界，避免截断 iOS 26 放大镜透镜放大与液态玻璃边缘高光。
    rootView.clipsToBounds = false

    setupTabBar()
    setupPlayerBar()

    NSLayoutConstraint.activate([
      tabBar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
      tabBar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
      tabBar.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
      // Flutter 已扣除系统安全区，为透镜和迷你播放条留出上沿空间。
      tabBar.heightAnchor.constraint(equalToConstant: 68),

      playerGlassView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 16),
      playerGlassView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -16),
      playerGlassView.bottomAnchor.constraint(equalTo: tabBar.topAnchor, constant: -8),
      playerGlassView.heightAnchor.constraint(equalToConstant: 56),
    ])
  }

  private func setupTabBar() {
    tabBar.translatesAutoresizingMaskIntoConstraints = false
    tabBar.delegate = self
    tabBar.isTranslucent = true

    tabItems = defaultTabs.enumerated().map { idx, spec in
      let item = UITabBarItem(
        title: spec.label,
        image: UIImage(systemName: spec.icon),
        selectedImage: UIImage(systemName: spec.selectedIcon)
      )
      item.tag = idx
      return item
    }
    tabBar.items = tabItems
    tabBar.selectedItem = tabItems.first
    rootView.addSubview(tabBar)
  }

  private func setupPlayerBar() {
    playerGlassView.translatesAutoresizingMaskIntoConstraints = false
    if #available(iOS 26.0, *) {
      // 使用原生胶囊圆角配置且不对玻璃外层强行 clipsToBounds，以保留完整的光学折射边缘。
      playerGlassView.cornerConfiguration = .capsule()
    } else {
      playerGlassView.layer.cornerRadius = 28
      playerGlassView.layer.cornerCurve = .continuous
      playerGlassView.clipsToBounds = true
    }
    playerGlassView.isHidden = true
    playerGlassView.contentView.alpha = 0
    rootView.addSubview(playerGlassView)

    // 用 UIControl 承接整条播放条点击与按压回弹手势，不遮挡右侧播放按钮。
    playerHitControl.translatesAutoresizingMaskIntoConstraints = false
    playerHitControl.backgroundColor = .clear
    playerHitControl.isAccessibilityElement = true
    playerHitControl.accessibilityTraits = .button
    playerHitControl.accessibilityHint = "打开收听页"
    playerHitControl.addTarget(self, action: #selector(handlePlayerTouchDown), for: [.touchDown, .touchDragEnter])
    playerHitControl.addTarget(self, action: #selector(handlePlayerTouchUp), for: [.touchUpOutside, .touchCancel, .touchDragExit])
    playerHitControl.addTarget(self, action: #selector(handleOpenPlayer), for: .touchUpInside)
    playerGlassView.contentView.addSubview(playerHitControl)

    let coverContainer = UIView()
    coverContainer.translatesAutoresizingMaskIntoConstraints = false
    coverContainer.layer.cornerRadius = 18
    coverContainer.layer.cornerCurve = .continuous
    coverContainer.clipsToBounds = true
    coverContainer.backgroundColor = UIColor.secondarySystemFill
    coverContainer.isUserInteractionEnabled = false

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
    titleLabel.isUserInteractionEnabled = false

    artistLabel.font = .systemFont(ofSize: 12, weight: .regular)
    artistLabel.textColor = .secondaryLabel
    artistLabel.lineBreakMode = .byTruncatingTail
    artistLabel.numberOfLines = 1
    artistLabel.isUserInteractionEnabled = false

    let textStack = UIStackView(arrangedSubviews: [titleLabel, artistLabel])
    textStack.axis = .vertical
    textStack.spacing = 1
    textStack.isUserInteractionEnabled = false
    textStack.translatesAutoresizingMaskIntoConstraints = false
    textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    playButton.translatesAutoresizingMaskIntoConstraints = false
    if #available(iOS 26.0, *) {
      var config = UIButton.Configuration.prominentGlass()
      config.cornerStyle = .capsule
      config.contentInsets = .zero
      playButton.configuration = config
    } else {
      playButton.layer.cornerRadius = 22
      playButton.clipsToBounds = true
    }
    playButton.addTarget(self, action: #selector(handleTogglePlayback), for: .touchUpInside)

    busyIndicator.translatesAutoresizingMaskIntoConstraints = false
    busyIndicator.hidesWhenStopped = true
    busyIndicator.isUserInteractionEnabled = false
    playButton.addSubview(busyIndicator)

    openChevron.translatesAutoresizingMaskIntoConstraints = false
    openChevron.image = UIImage(
      systemName: "chevron.up",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
    )
    openChevron.tintColor = .secondaryLabel
    openChevron.contentMode = .scaleAspectFit
    openChevron.isUserInteractionEnabled = false
    openChevron.setContentHuggingPriority(.required, for: .horizontal)

    let infoRow = UIStackView(arrangedSubviews: [coverContainer, textStack, openChevron])
    infoRow.axis = .horizontal
    infoRow.alignment = .center
    infoRow.spacing = 10
    infoRow.isUserInteractionEnabled = false
    infoRow.translatesAutoresizingMaskIntoConstraints = false
    playerHitControl.addSubview(infoRow)

    playerGlassView.contentView.addSubview(playButton)

    NSLayoutConstraint.activate([
      playerHitControl.leadingAnchor.constraint(equalTo: playerGlassView.contentView.leadingAnchor),
      playerHitControl.topAnchor.constraint(equalTo: playerGlassView.contentView.topAnchor),
      playerHitControl.bottomAnchor.constraint(equalTo: playerGlassView.contentView.bottomAnchor),
      playerHitControl.trailingAnchor.constraint(equalTo: playButton.leadingAnchor, constant: -6),

      coverContainer.widthAnchor.constraint(equalToConstant: 36),
      coverContainer.heightAnchor.constraint(equalToConstant: 36),
      coverPlaceholder.centerXAnchor.constraint(equalTo: coverContainer.centerXAnchor),
      coverPlaceholder.centerYAnchor.constraint(equalTo: coverContainer.centerYAnchor),
      coverPlaceholder.widthAnchor.constraint(equalToConstant: 16),
      coverPlaceholder.heightAnchor.constraint(equalToConstant: 16),
      coverImageView.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
      coverImageView.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
      coverImageView.topAnchor.constraint(equalTo: coverContainer.topAnchor),
      coverImageView.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

      openChevron.widthAnchor.constraint(equalToConstant: 16),

      infoRow.leadingAnchor.constraint(equalTo: playerHitControl.leadingAnchor, constant: 10),
      infoRow.trailingAnchor.constraint(equalTo: playerHitControl.trailingAnchor, constant: -4),
      infoRow.centerYAnchor.constraint(equalTo: playerHitControl.centerYAnchor),

      playButton.trailingAnchor.constraint(equalTo: playerGlassView.contentView.trailingAnchor, constant: -6),
      playButton.centerYAnchor.constraint(equalTo: playerGlassView.contentView.centerYAnchor),
      playButton.widthAnchor.constraint(equalToConstant: 44),
      playButton.heightAnchor.constraint(equalToConstant: 44),

      busyIndicator.centerXAnchor.constraint(equalTo: playButton.centerXAnchor),
      busyIndicator.centerYAnchor.constraint(equalTo: playButton.centerYAnchor),
    ])
  }

  // MARK: - UITabBarDelegate

  func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
    let idx = item.tag
    selectedIndex = idx
    channel.invokeMethod("onSelectTab", arguments: idx)
  }

  // MARK: - 状态同步

  private func applyState(_ args: [String: Any], animated: Bool) {
    if let dark = args["isDark"] as? Bool, !animated || dark != isDark {
      isDark = dark
      rootView.overrideUserInterfaceStyle = dark ? .dark : .light
    }
    if let accentArgb = args["accentColor"] as? Int {
      accentColor = uiColor(from: accentArgb)
    }
    if let onAccentArgb = args["onAccentColor"] as? Int {
      onAccentColor = uiColor(from: onAccentArgb)
    }
    if let labels = args["labels"] as? [String], labels.count == tabItems.count {
      for (index, label) in labels.enumerated() where tabItems[index].title != label {
        tabItems[index].title = label
      }
    }

    if tabBar.tintColor != accentColor { tabBar.tintColor = accentColor }
    titleLabel.textColor = .label
    artistLabel.textColor = .secondaryLabel
    busyIndicator.color = onAccentColor

    let nextIndex = (args["selectedIndex"] as? Int) ?? selectedIndex
    selectedIndex = max(0, min(nextIndex, tabItems.count - 1))
    if tabBar.selectedItem !== tabItems[selectedIndex] {
      tabBar.selectedItem = tabItems[selectedIndex]
    }

    let showPlayer = (args["showPlayer"] as? Bool) ?? false
    let title = (args["trackTitle"] as? String) ?? "暂无播放"
    let artist = (args["trackArtist"] as? String) ?? "等待下一首"
    let playing = (args["playing"] as? Bool) ?? false
    let busy = (args["busy"] as? Bool) ?? false
    let coverUrl = (args["coverUrl"] as? String) ?? ""

    playerHitControl.accessibilityLabel = "\(title)，\(artist)"
    titleLabel.text = title
    artistLabel.text = artist
    updatePlayButton(playing: playing, busy: busy)
    if showPlayer { updateCover(urlString: coverUrl) }
    setPlayerVisible(showPlayer, animated: animated)
  }

  private func setPlayerVisible(_ visible: Bool, animated: Bool) {
    guard visible != isPlayerVisible else { return }
    isPlayerVisible = visible
    playerGlassView.isUserInteractionEnabled = visible
    playerGlassView.accessibilityElementsHidden = !visible
    let resting = CGAffineTransform(translationX: 0, y: 10).scaledBy(x: 0.97, y: 0.97)
    let glass = playerGlassView
    if glass.isHidden {
      glass.transform = resting
      glass.isHidden = false
    }
    // 保持玻璃外层不透明，分别过渡材质和内容，避免半透明合成时折射突然消失。
    let changes = {
      glass.effect = visible ? self.playerEffect : nil
      glass.contentView.alpha = visible ? 1 : 0
      glass.transform = visible ? .identity : resting
    }
    let finish = { (_: Bool) in
      guard !self.isPlayerVisible else { return }
      glass.isHidden = true
      self.updateCover(urlString: "")
    }
    if !animated || UIAccessibility.isReduceMotionEnabled {
      UIView.performWithoutAnimation(changes)
      finish(true)
      return
    }
    UIView.animate(
      withDuration: visible ? 0.36 : 0.22,
      delay: 0,
      usingSpringWithDamping: visible ? 0.86 : 1,
      initialSpringVelocity: 0,
      options: [.allowUserInteraction, .beginFromCurrentState],
      animations: changes,
      completion: finish
    )
  }

  private func updatePlayButton(playing: Bool, busy: Bool) {
    let symbol = playing ? "pause.fill" : "play.fill"
    let symbolConfig = UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
    let icon = busy ? nil : UIImage(systemName: symbol, withConfiguration: symbolConfig)

    if #available(iOS 26.0, *) {
      var config = playButton.configuration ?? UIButton.Configuration.prominentGlass()
      config.baseBackgroundColor = accentColor
      config.baseForegroundColor = onAccentColor
      config.image = icon
      config.cornerStyle = .capsule
      config.contentInsets = .zero
      playButton.configuration = config
    } else {
      playButton.backgroundColor = accentColor
      playButton.tintColor = onAccentColor
      playButton.setImage(icon, for: .normal)
    }

    if busy {
      busyIndicator.startAnimating()
      playButton.accessibilityLabel = "取消连接"
    } else {
      busyIndicator.stopAnimating()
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
        UIView.transition(
          with: self.coverImageView,
          duration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.18,
          options: [.transitionCrossDissolve, .beginFromCurrentState]
        ) {
          self.coverImageView.image = image
          self.coverPlaceholder.isHidden = true
        }
      }
    }
    coverTask = task
    task.resume()
  }

  // MARK: - 交互反馈

  @objc private func handlePlayerTouchDown() {
    guard isPlayerVisible, !UIAccessibility.isReduceMotionEnabled else { return }
    UIView.animate(
      withDuration: 0.22,
      delay: 0,
      usingSpringWithDamping: 0.72,
      initialSpringVelocity: 0.4,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      self.playerGlassView.transform = CGAffineTransform(scaleX: 0.97, y: 0.97)
    }
  }

  @objc private func handlePlayerTouchUp() {
    guard isPlayerVisible else { return }
    if UIAccessibility.isReduceMotionEnabled {
      playerGlassView.transform = .identity
      return
    }
    UIView.animate(
      withDuration: 0.36,
      delay: 0,
      usingSpringWithDamping: 0.68,
      initialSpringVelocity: 0.5,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      self.playerGlassView.transform = .identity
    }
  }

  @objc private func handleTogglePlayback() {
    lightImpact.impactOccurred()
    channel.invokeMethod("onTogglePlayback", arguments: nil)
  }

  @objc private func handleOpenPlayer() {
    handlePlayerTouchUp()
    lightImpact.impactOccurred()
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
