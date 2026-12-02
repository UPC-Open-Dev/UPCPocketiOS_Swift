# PR 草稿 · iOS 全原生 Swift 实验

目标为从本地 `experiment/pure-swift-native` 审查相对 `baseline/kmp` 的迁移差异。当前草稿在本地文件。

## 变更

- 保留 SwiftUI 与现有数据格式，把五项共享层业务移入 Swift；移除 App 的 UPCPocketKit 链接与 Gradle 依赖。
- 保留发布开关与认证边界。修复旧账号请求晚到和取消预约前确认的缺口。公开电量内测构建支持设备级加密落盘。
- 增加 Xcode Release 校验、合成测试 CI 和可复现对照实验。

## 审查项

- [功能对照](feature-parity.md) 与 [安全复核](security-review.md)
- [两组构建及测试证据](benchmark-results.md) 与 [实验流程](benchmark-methodology.md)
- [待验收事项和回滚](migration-plan.md) 与 [架构 ADR](adr/pure-swift-proposal.md)
