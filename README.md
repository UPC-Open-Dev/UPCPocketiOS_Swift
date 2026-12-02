# UPCPocket-iOS

面向中国石油大学（华东）的非官方校园工具。项目使用 Kotlin Multiplatform 实现共享业务层，由 SwiftUI 宿主负责界面和系统交互。

iPhone 和 iPad 版提供 **首页 / 课表 / 服务 / 专注** 四个入口。紧凑窗口使用悬浮底栏，宽窗口使用侧栏。

- 首页显示教学周进度、今日课程、个人日程、置顶服务和校园概览。设置入口在校区头图右上角。
- 课表支持周网格、日列表、课程详情和节次作息。可从文件或剪贴板导入完整 V3 课表，离线切周。
- 服务广场可按分类或关键词找服务并置顶。提供离线办公通讯录、校方空闲教室网页、离线校园地图和常用官方网页。
- 专注提供番茄钟和专注历史。个人日程、待办及一次性本机提醒可离线使用。
- 唐岛湾电量提供校方查询、本机读数记录和充值估算。古镇口电费从校方网页查询。
- 设置支持浅色、深色和跟随系统，提供轻量玻璃、质感样式、主题强调色和课表配色。

参与开发时请先阅读 [协作指引](AGENTS.md)。

## 目录分工

- 根目录管理 Gradle Wrapper、依赖版本与 CI。
- [`shared/`](shared/) 放置 KMP 共享业务、iOS 导出和公共测试。
- [`iosApp/`](iosApp/) 放置 SwiftUI 宿主、Swift 单元测试与 XcodeGen 工程配置。App 支持 iOS/iPadOS 17.0 及以上，覆盖 iPhone 和 iPad。共享框架的部署下限为 iOS 15.0。

## Windows 开发

安装 JDK 17 或更新的 JDK，将 `JAVA_HOME` 指向 JDK。Gradle Wrapper 固定为 8.13，Kotlin 为 2.3.10。以下命令编译 common metadata 和 JVM 模块，并在 JVM 上运行 `commonTest` 与 `jvmTest`。

```powershell
.\gradlew.bat :shared:compileCommonMainKotlinMetadata :shared:jvmTest
```

测试使用合成响应、临时磁盘目录和随应用交付的公开办公通讯录。报告位于 `shared/build/reports/tests/jvmTest/index.html`。

`.\gradlew.bat :shared:build` 还会在 Windows 上编译三个 iOS target 的 Kotlin/Native 库。首次运行需要下载 Kotlin/Native 工具链。Apple framework 链接和 iOS 测试运行需要 macOS。

## CI 与签名内测

KMP CI 在 Ubuntu 和 Windows 上编译 common metadata 并运行 JVM 测试。macOS 构建 `UPCPocketKit.xcframework`，验证真机目标，并在 iPad 模拟器运行离线 Release 测试。PR 产物为合成测试报告。项目方签名的内测从受保护的 `main` 构建并通过 TestFlight 分发。 [KMP CI](https://github.com/UPC-Open-Dev/UPCPocket-iOS/actions/workflows/kmp-ci.yml) · [签名和试跑](iosApp/README.md#签名内测分发)

框架联调使用 `UPCPocketKit-xcframework` Artifact。解开 ZIP 和其中的 `UPCPocketKit.xcframework.tar.gz`，再将框架放入 `iosApp/Frameworks/`。 [框架接入](docs/ios-integration.md#从-github-actions-获取框架)

## macOS 本地构建

在安装 JDK 17 或更新版本及 Xcode 26.0.1 的 macOS 上运行。

```sh
./gradlew :shared:assembleUPCPocketKitReleaseXCFramework
```

产物为 `shared/build/XCFrameworks/release/UPCPocketKit.xcframework`，包含 ARM64 真机、Apple Silicon 和 Intel 模拟器切片。 [生成 App 工程并运行测试](iosApp/README.md#macos-构建) · [KMP 与 SwiftUI 接口契约](docs/ios-integration.md)

## 上游参考

- Android 原项目为 [dlam12138/UPCPocket](https://github.com/dlam12138/UPCPocket)。模块、接口和本地存储的移植依据见 [Android 原版调查](docs/android-reference.md)。
- iOS 功能边界与界面交互参考了 [Salvation7/UPCPocket-iOS](https://github.com/Salvation7/UPCPocket-iOS)（仅作思路与边界参考，网络协议、业务状态与本地缓存均按本项目 KMP + SwiftUI 架构独立实现）。
