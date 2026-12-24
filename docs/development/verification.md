# 验证与手动检查

[返回开发指南](README.md)

从仓库根目录运行。平台集成测试所需的系统组件见对应平台开发页。

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
python3 -m unittest discover -s tool -p 'test_*.py' -v
node --test tool/test_update_release.cjs
```

| 改动 | 对应检查 |
| --- | --- |
| 后端接口 | [Radio 请求测试](../../test/radio_api_test.dart)、[账号请求测试](../../test/thmr_api_test.dart)、[线路测试](../../test/radio_source_test.dart) 使用本地服务和模拟数据。 |
| 焦点、读屏、手柄 | [无障碍测试](../../test/accessibility_test.dart)、[输入分发测试](../../test/app_input_test.dart)、[手柄导航测试](../../test/gamepad_navigation_test.dart)。发版前在 NVDA 或讲述人、VoiceOver、TalkBack 与实物手柄上检查收听、搜索、收藏、登录和反馈。 |
| 大屏幕、迷你窗口 | [大屏幕测试](../../test/large_screen_test.dart)、[大屏设置测试](../../test/large_screen_settings_test.dart)、[迷你窗口切换测试](../../test/mini_mode_transition_test.dart) 覆盖布局、焦点与页面状态保留。 |
| 频谱、播放资源 | [频谱验证](spectrum.md#验证) 和 [退出测试](../../test/application_exit_test.dart)。变更 macOS 渲染或退出流程时在真实设备上检查切页、滚动、缩放、托盘恢复与播放中退出。macOS 的渲染配置见 [`Info.plist`](../../macos/Runner/Info.plist)。 |
| 安装辅助程序 | [更新辅助程序测试](../../tool/test_update_helpers.py) 在临时目录验证成功替换和失败回滚。Windows 用系统 C# 编译器创建假应用，Linux 用 shell 假应用。 |
| 发布安装包 | [Linux 测试](linux.md#自动化验证) · [iOS 真机验证](ios.md#真机验证) · [发布验收](../release/client-builds.md#产物与验收)。 |

## CI 与测试构建

公共验证使用 [.fvmrc](../../.fvmrc) 指定的 SDK 和已提交的依赖锁文件。改动 workflow 时在仓库根目录运行 `actionlint`。CI 使用固定版本并校验下载文件。

- PR 通过 [路径分类脚本](../../tool/ci_changed_platforms.py) 比较合并提交与第一父提交。普通文档和 Dart 测试只跑公共验证，平台原生改动跑对应平台，公共业务代码和无法判定的差异跑全部平台。Windows 迷你窗口过渡测试单独在 Windows 运行。
- 测试完整安装包时，在同一个分支上手动运行下面两条命令。确认两次运行的提交 SHA 一致。也可以在 Actions 界面选择同名输入。Build iOS 不产生可安装 IPA。

```sh
gh workflow run build.yml --ref main -f artifacts_only=true
gh workflow run ios.yml --ref main
```

下载 Build Clients 中的四个 Artifact 并合并解压到空目录。目录根部应只有五个安装包。在安装了 Android SDK Build Tools 的 Linux 上，按 `validate` 输出替换版本与构建号后检查。

```sh
python3 tool/verify_release_assets.py release 0.2.3 18101
```

测试 APK 使用调试签名，无法直接覆盖同包名的正式签名版本，建议使用独立测试设备。后续发布步骤见[发布指南](../release/README.md)。

## 手动检查

| 用途 | 命令 |
| --- | --- |
| 检查真实服务连接并生成本地报告 | `dart tool/manual/diagnostics_smoke.dart`，写入 `build/diagnostics-smoke.txt`。 |
| 预览键盘与手柄帮助的截图 | `flutter test tool/manual/input_help_preview_test.dart`，图片写入 `build/`。 |
| 验证 Windows 大屏幕的原生窗口与绘制切换 | `flutter run -d windows -t tool/manual/large_screen_smoke.dart --no-pub`。 |
| 验证 Windows 迷你播放器的原生窗口过渡 | `flutter run -d windows -t tool/manual/window_transition_smoke.dart --no-pub`。 |

Windows 两项检查使用真实窗口。先关闭正在运行的 THMR。脚本使用模拟播放状态，省略网络、音频和应用偏好写入。
