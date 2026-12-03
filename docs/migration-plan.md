# 迁移进度与回滚

| 阶段 | 已执行内容 | 验证 |
| --- | --- | --- |
| 0 | 同步并记录原分支，保留 KMP 基线引用及独立副本，建立功能清单 | KMP Gradle 元数据、iOS 模拟器 arm64 Release 框架与 JVM 31 项，基线 iPad 68 通过、1 原有 HTTPS 断言失败 |
| 1 | 固定端点的 Swift 传输、CAS 导航与内存 Cookie 策略 | iPhone Release 定向 3 项 |
| 2–3 | 接到课表和教室入口，迁移学校响应、周次和 v1 缓存，验证会话边界 | iPhone Release 27 项，合成端到端、过期、取消、刷新与隔离，对照性能见结果文档 |
| 4 | 替换地图、通讯录、手工电量，移除 App 的最后三处框架业务引用和链接依赖 | 实际移走 XCFramework 后，iPhone Release 80 项通过 |
| 5 | 复核原生会话和预约，保护公开电量记录，增加独立 CI 和签名前检查 | 全量结果及环境见结果文档，无签名 arm64 Release 校验 |
| 6–7 | 可重复对照脚本、测量记录、架构决策和本地 PR 草稿 | 提交按阶段保留，交付范围为独立本地仓库 |

## 重建对照组

```sh
git worktree add --detach .artifacts/kmp-worktree e831a3433f871b2b15eeeed3dcc82369d35e5b32
cd .artifacts/kmp-worktree
./gradlew :shared:compileCommonMainKotlinMetadata :shared:jvmTest
./gradlew :shared:assembleUPCPocketKitReleaseXCFramework
iosApp/generate-project.sh
```

原 KMP CI 配置和签名工作流从基线提交查看，原仓库继续作为可独立构建的对照。实验分支的本机 CI 只需要 Xcode 和项目生成器。

## 分阶段发布与退出

先用同一数据通过离线真机验收，再分别授权验证 CAS、教室、图书馆及电量。原生试点构建、签名和真实写入需要维护者独立评审，任何一项失败时可从固定的 KMP 基线提交构建对照版本。回滚时保持签名身份和 Bundle ID，避免卸载带有个人记录的安装。私有电量 v1 继续由原扩展打开，公开 v2 继续由 Swift 读写，回切时保留两类密文即可。真机覆盖安装和回滚仍列为验收项。
