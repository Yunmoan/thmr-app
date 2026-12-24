# 客户端发布

[返回发布指南](README.md)

## 版本与说明

版本优先取 `v` 标签，然后是手动构建的版本参数，最后取 [`pubspec.yaml`](../../pubspec.yaml)。CI 构建号使用 `run number × 100 + run attempt`。本地构建默认使用 `pubspec.yaml`，可以用 `--build-name` 和 `--build-number` 覆盖。版本解析规则见 [`resolve_version.py`](../../tool/resolve_version.py)。

在 [`CHANGELOG.md`](../../CHANGELOG.md) 的 `## 版本号` 小节维护拟发布的更新说明。缺少对应段落时，CI 会在构建前停止。预发布版本可以使用同一数字版本的说明。发布页正文、`RELEASE_NOTES.md` 附件和签名清单中的 `notes` 都由这个文件生成。

## 构建与发布

触发方式、平台产物名及失败恢复入口见[发布流程表](README.md#选哪条工作流)。在分支上手动运行 Build Clients 时，默认会发布预览。只需要测试包时勾选 `artifacts_only`，可在更新日志尚未准备好时试构建。PR 和仅测试模式使用 Android 调试签名、macOS 本地签名，不会创建 Release 或调用 TestFlight。

平台任务仅上传 Actions Artifacts。四端产物齐全后，工作流使用 [verify_release_assets.py](../../tool/verify_release_assets.py) 核对五个文件与版本信息。macOS 任务另行挂载 DMG 检查应用。普通发布通过校验并生成元数据后才创建草稿，上传安装包、说明与校验和，最后上传签名清单并公开。未配置公私钥的分支预览会省略清单。只有部分签名配置时会报错。

### 补发同一版本

1. 选取默认分支成功的 Build Clients 推送运行，确认提交在首发标签之后，安装包版本与原正式版一致且构建号更高。确认该次 Android 和 macOS 使用预期的分发签名。记录运行 ID、提交 SHA 与包内构建号。
2. 从该提交创建 `v<版本>+<构建号>` 标签。此类标签不会触发普通发布。选择该标签运行 [Finalize Existing Release](../../.github/workflows/finalize-release.yml)，传入 `run_id`、不带 v 的 `version` 和 `build_number`。仅在缺 Windows 包时勾选 `rebuild_windows`。
3. 工作流验证运行来源、标签与包内版本，拒绝覆盖相同或更高构建号及不可变 Release。在原版本页检查所有附件。完成[更新服务部署](update-api.md)并核实 [TestFlight](testflight.md#上传与分发) 结果。

## 平台签名

更新清单签名与平台包签名各有用途。清单配置见 [更新 API 与镜像](update-api.md#更新签名)。iOS 的签名在独立的 [TestFlight 环境](testflight.md#github-actions-签名) 配置。

### Android

在仓库的 Actions Secrets 配置固定的签名材料。对已部署的应用沿用原 keystore，系统按签名判断能否覆盖安装。

| Secret | 用途 |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | 正式 keystore 的 Base64 |
| `ANDROID_KEYSTORE_PASSWORD` | keystore 密码 |
| `ANDROID_KEY_ALIAS` | 密钥别名 |
| `ANDROID_KEY_PASSWORD` | 密钥密码 |

CI 使用 Android SDK Build Tools 的 `aapt` 校验包名、版本和构建号，使用 `apksigner` 校验 APK 签名。正式发布和补发拒绝标准 Android Debug 证书。首次分发和证书调整时还应核对签名证书的 SHA-256 指纹。

本地签名方式见 [Android Gradle 配置](../../android/app/build.gradle.kts)。可通过忽略提交的 `android/key.properties` 或 `THMR_ANDROID_KEYSTORE_PATH`、`THMR_ANDROID_KEYSTORE_PASSWORD`、`THMR_ANDROID_KEY_ALIAS`、`THMR_ANDROID_KEY_PASSWORD` 环境变量配置，开发构建可使用 debug keystore。

### macOS

公开分发可在仓库 Actions Secrets 配置以下材料。[`macos_distribution.sh`](../../tool/macos_distribution.sh) 使用同一个通用 `.app` 生成首次安装用的 DMG 和自更新用的 ZIP，并按配置签名、公证和 staple。未提供 Developer ID 证书时使用 ad-hoc 签名。

| Secret | 用途 |
| --- | --- |
| `MACOS_CERTIFICATE_BASE64` | Developer ID Application 证书与私钥的 `.p12`（Base64） |
| `MACOS_CERTIFICATE_PASSWORD` | `.p12` 导出密码 |
| `MACOS_CODESIGN_IDENTITY` | Developer ID Application 签名身份 |
| `APPLE_API_KEY_P8` | App Store Connect API Key 的 `.p8` 原文 |
| `APPLE_API_KEY_ID` | Key ID |
| `APPLE_API_ISSUER_ID` | Issuer ID |

## 产物与验收

可分发的包及安装方法见 [安装说明](../user/install.md)。同时分发 macOS ZIP 时，自更新镜像必须使用 ZIP。macOS 构建验证每个 Mach-O 的 Intel 与 Apple Silicon 架构、签名和权限，并在运行器的原生架构启动应用。另一架构的启动需要实机确认。Linux 产物需要完整保留 `bundle/`，并按 [Linux 构建与验证](../development/linux.md) 检查运行依赖。

在要支持的平台从实际分发的版本覆盖更新，检查用户数据保留、启动成功和失败回滚。Android 使用同一签名检查系统覆盖安装，macOS 用实际分发包检查公证与两个架构的首次启动。
