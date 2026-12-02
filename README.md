# UPCPocket 原生 Swift 实验

面向中国石油大学（华东）的非官方校园工具。实验分支沿用 UPCPocket 现有 SwiftUI 界面和本地数据，校园课表、空闲教室、地图、通讯录和手工电量由 Swift 原生实现。App 使用 `com.upcpocket.ios`，覆盖 iPhone 和 iPad，最低 iOS/iPadOS 17.0。

## 构建与试跑

在 macOS 安装 Xcode，并安装 iOS 模拟器运行时。

```sh
iosApp/generate-project.sh
xcodebuild -project iosApp/UPCPocket.xcodeproj -scheme UPCPocket -showdestinations
```

[测试、无签名 Release 与校园试点开关](iosApp/README.md) · [Swift CI](.github/workflows/native-swift.yml)

## 原实现与审查材料

KMP 对照组来自 `baseline/kmp`（`e831a3433f87`）。`shared/` 和 Gradle 配置留在实验仓库供查阅，原始 XcodeGen、Swift 桥接和 CI 可从对照分支重建。日常 Swift 开发只需要 Xcode、项目生成器和 Apple SDK。

- [功能对照](docs/feature-parity.md) · [代码和数据架构](docs/native-swift-architecture.md) · [迁移进度和回滚](docs/migration-plan.md)
- [安全复核](docs/security-review.md) · [对照实验方法](docs/benchmark-methodology.md) · [实测结果](docs/benchmark-results.md)
- [架构决策提案](docs/adr/pure-swift-proposal.md) · [本地 PR 草稿](docs/pr-draft.md)
