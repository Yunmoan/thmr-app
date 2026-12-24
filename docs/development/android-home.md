# Android 桌面入口与真机验收

## 编译与安装

使用仓库锁定的 Flutter 和已配置的 Android SDK。以下 PowerShell 命令面向单台通过 USB 授权的 ARM64 手机。使用其他 ABI 时需要替换目标架构。兼容脚本会更新当前 Pub 缓存内的 WebView、文件选择插件的 Gradle 配置，与 Android CI 相同。

```powershell
$env:ANDROID_HOME = "$env:LOCALAPPDATA\Android\Sdk"
adb -d get-state
flutter pub get --enforce-lockfile
python tool/patch_android_plugin.py
flutter build apk --debug --target-platform android-arm64 --no-pub
adb -d install -r build/app/outputs/flutter-apk/app-debug.apk
```

调试版为 `THMR Dev`（`cn.yunmoan.thmr.thmr_app.debug`），独立于正式版。不要卸载正式版来处理签名冲突。原生布局、组件声明和快捷方式修改后重新打包安装。应用内的正式版升级包不能覆盖开发包。

## 无窗口验证

```powershell
flutter test --no-pub test/android_home_test.dart test/station_provider_test.dart test/playback_volume_test.dart test/media_controls_test.dart test/collection_detail_actions_test.dart
adb -d shell am instrument -w cn.yunmoan.thmr.thmr_app.debug/cn.yunmoan.thmr.thmr_app.HomeWidgetSmoke
adb -d exec-out run-as cn.yunmoan.thmr.thmr_app.debug cat cache/home-preview.png > build/home-preview.png
```

最后一行的二进制重定向需要 PowerShell 7.4 或更高版本。该验证会重新启动调试包进程，先结束调试包内的收听。它检查系统登记的快捷方式、目标包名、两个组件，并用样例曲目在设备上加载三种 RemoteViews。输出的图片只用于检查布局。手机桌面的实际留白、裁切和菜单项数量还需要单独验收。

## 桌面验收

1. 长按 THMR Dev 图标，依次检查立即收听、曲库、我的收藏、我的。分别在应用未启动、后台收听、停留在详情页面时测试。进入曲库保留应用已有的登录逻辑。
2. 在系统桌面组件列表中找到「THMR · 正在放送」，添加后横向和纵向缩放。布局按桌面提供的实际可用宽高调整。检查播放、暂停、断网重连、切歌、锁屏、停止服务。确认通知、组件和应用播放状态一致。
3. 登录后在有收藏夹的测试账号上验证收藏和取消收藏。未登录时心形按钮打开收藏页。切换账号或曲目后验证旧按钮不会修改另一首歌。
4. 添加「THMR · 个性图标」，选择图案、底色、大小和透明度。应用后长按组件拖动边框调整占用格数。支持重新配置的桌面可通过编辑入口修改。分别添加两个实例验证配置互相独立。
5. 在 OriginOS 上单独检查普通应用图标的长按变形入口。桌面组件和系统应用图标属于两种对象，标准组件不会为原图标启用系统变形按钮。记录手机型号、系统版本、桌面版本和主题。

诊断时可用 `adb -d shell dumpsys appwidget | Select-String thmr` 和 `adb -d shell dumpsys shortcut | Select-String thmr` 查看系统登记情况。勿将完整手机日志、认证信息或非测试账号数据上传到仓库。
