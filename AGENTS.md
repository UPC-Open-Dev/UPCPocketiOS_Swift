# UPCPocket 原生 Swift 实验协作指引

本仓库是本地实验。对照引用 `baseline/kmp` 固定到原始 KMP 宿主提交，`experiment/pure-swift-native` 承载实验提交。请先检查工作树和分支。远端发布、向主分支合并或改变签名策略需要新的明确授权。原 UPCPocket-iOS 工作区和 Android 原项目只读。

- iOS App、资源、单元和 UI 测试在 [iosApp](iosApp/)；独立构建流程见 [开发说明](iosApp/README.md)。数据约定和发布开关见 [原生架构](docs/native-swift-architecture.md)。
- [原实现对照](docs/feature-parity.md) 说明各功能、来源和验收入口，基线旧文档可通过 `git show baseline/kmp:<路径>` 读取。仓库中的 shared/ 和 Gradle 文件供对照，Swift 工程直接从 Xcode 创建、构建和测试。
- 变更涉及认证、会话或副作用时，使用合成数据核对切换账号、超时、失败、取消和重复操作。真实校园验证仅限当次授权的本人账户和数据。账号、凭据、业务 Cookie 和私有扩展留在 Git 之外。
- 界面改动至少验证窄窗和宽窗，支持 iPhone/iPad 和 iOS 17.0。用 [发布校验](scripts/verify-release.sh) 检查无签名 Release，用 [Benchmark](docs/benchmark-methodology.md) 对照同设备、同数据、同配置并如实报告结果。
