# 发布指南

[返回文档目录](../README.md) · [客户端发布与签名](client-builds.md) · [更新 API 与镜像](update-api.md) · [TestFlight](testflight.md)

## 选哪条工作流

| 目的 | 触发方式 | 结果与验收 |
| --- | --- | --- |
| 验证 PR | 提交或更新 PR | [Build Clients](../../.github/workflows/build.yml) 始终执行公共校验，按变更打包。独立的 [Build iOS](../../.github/workflows/ios.yml) 按变更编译。只查看 Actions，不发布。 |
| 测试全部平台 | 在同一提交上手动运行 Build Clients，勾选 `artifacts_only`，另运行 Build iOS | 下载四份 Actions Artifacts，内含五个安装包。iOS 只检查无签名真机编译。两条工作流各自编号。 |
| 获取公开预览 | 推送到 `main`，或在分支上手动运行 Build Clients 且不勾选 `artifacts_only` | 当前分支头提交生成 `build-版本-构建号` 预发布。构建期间分支已推进时，旧提交只保留 Artifacts。 |
| 发布候选版 | 推送 `vX.Y.Z-rc.1` | GitHub 预发布。使用基础版本的更新说明，不生成更新清单，不触发 TestFlight。 |
| 首次发布稳定版 | 推送 `vX.Y.Z` | GitHub 正式 Release、签名清单。另行启动 TestFlight 上传，需单独确认上传结果。 |
| 提高同版本构建号 | 从成功的 main 构建创建 `vX.Y.Z+N`，在该标签手动运行 [Finalize Existing Release](../../.github/workflows/finalize-release.yml) | 复用原构建附件，替换 `vX.Y.Z` 的产物，原标签不移动。触发 TestFlight。 |
| 恢复未完成的正式发布 | 用原标签构建的运行 ID、版本与构建号运行 Finalize Existing Release | 使用原始源码和未过期的 Artifacts，必要时单独重建 Windows。恢复首发后按需手动补传 TestFlight。 |
| 仅补传 iOS | 在对应版本或构建标签上运行 [Upload iOS to TestFlight](../../.github/workflows/ios-testflight.yml) | 核对已发布版本与构建号，从对应提交导出并上传 IPA。 |

## 各平台交付物

| 平台 | Actions Artifact | 发布文件 | 核验重点 |
| --- | --- | --- | --- |
| Windows x64 | `thmr-app-windows` | `thmr-app-windows-x64.zip` | EXE 产品版本、迷你窗口过渡、更新和回滚 |
| Linux x64 | `thmr-app-linux` | `thmr-app-linux-x64.tar.gz` | 完整 `bundle/`、glibc ≤ 2.39、启动、托盘、MPRIS 和频谱 |
| macOS Universal | `thmr-app-macos` | `thmr-app-macos-universal.dmg`、`thmr-app-macos-universal.zip` | 两种 CPU 架构、签名与启动。DMG 用于首次安装，ZIP 用于应用内更新 |
| Android | `thmr-app-apk` | `thmr-app-android.apk` | 通用 APK，核对包名、版本、构建号与正式签名的覆盖安装 |
| iOS arm64 | 无公开附件 | 签名 IPA 直接上传 App Store Connect | 无签名构建通过后，仍需单独核对签名归档、上传、Apple 处理结果及测试组 |

## 发布顺序

1. 同步 [pubspec.yaml](../../pubspec.yaml) 和 [CHANGELOG.md](../../CHANGELOG.md)。在拟发布提交上确认两条构建工作流的检查结果，包括 iOS。稳定标签不会等待另一条工作流。
2. 按上表选择触发方式。运行 ID 来自 Actions 链接中的 `/runs/<ID>`，构建号取 Build Clients 的 `validate` 输出，两者不可互换。
3. 核对 Release 的目标标签、标题、五个安装包、`SHA256SUMS` 和 `RELEASE_NOTES.md`。正式发布还必须包含 `thmr-update.json`。下载到同一目录后，用 `sha256sum -c SHA256SUMS` 核对安装包。
4. 按 [更新 API 与镜像](update-api.md) 验签，部署同批安装包及清单。GitHub Release 发布成功不会自动更新外部服务。验证客户端查询、下载和升级。
5. 打开 TestFlight 独立运行，确认实际上传步骤成功，再检查 Apple 处理和测试组。Apple 分发与 GitHub Release 分开验收。

## 失败后如何继续

- **平台构建失败**。在原运行中查看失败步骤。macOS 托管机器分配或失联故障由 [Retry macOS Runner](../../.github/workflows/retry-macos-runner.yml) 重试，默认从首次运行起 24 小时、含首次最多 10 次。代码错误、测试失败和构建超时需单独处理。
- **所有平台成功但发布失败**。安装包仍在 Actions。检查是否分支已推进、标签被移动、缺少签名配置或缺少写入权限。修复后优先重跑失败任务，避免把不同运行或构建号的包拼在一起。
- **补发中断**。GitHub 附件按文件替换，期间可能存在部分新旧附件。确认原运行及构建号，重新核对完整附件与签名清单后再同步镜像。已发布版本的普通构建不能覆盖公开附件。
- **仅 iOS 上传失败**。保留已发布 Release，按 [TestFlight 上传与分发](testflight.md#上传与分发) 补传。无需重新打包桌面与 Android。
