# UPCPocket iOS 离线内测

App 标识为 `com.upcpocket.ios`，支持 iPhone 和 iPad，最低 iOS/iPadOS 17.0。首页、课表、服务、专注在窄窗使用底栏，在宽窗使用侧栏。

## Windows 侧载到 iPad

1. 登录 GitHub，在对应提交成功的 Actions 运行中打开 **Artifacts**，下载 `UPCPocket-unsigned`，解压外层 ZIP 得到 `UPCPocket-unsigned.ipa`。安装前需要使用个人 Apple 账号为设备签名。 [KMP CI](https://github.com/UPC-Open-Dev/UPCPocket-iOS/actions/workflows/kmp-ci.yml)
2. 使用 **Sideloadly** 时，按官网说明安装 Windows 依赖，通过 USB 连接并解锁 iPad，在设备上信任电脑。在 Sideloadly 中选中设备，添加 IPA，使用本人 Apple 账号启动签名和安装。 [Sideloadly 官网](https://sideloadly.io/)
3. 使用 **AltStore Classic** 时，先用 Windows 的 AltServer 给 iPad 安装 AltStore Classic，将 IPA 传到 iPad「文件」。保持设备通过 USB 连接电脑或与 AltServer 同处一个局域网，在 **My Apps** 点 **+** 并选择该 IPA。 [AltStore Windows 安装](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) · [AltServer 连接](https://faq.altstore.io/altstore-classic/altserver)

设备提示启用开发者模式时，打开「设置 → 隐私与安全性 → 开发者模式」，按提示重启并确认。若提示开发者未受信任，在「设置 → 通用 → VPN 与设备管理」中信任对应的个人签名。免费账号签名有效期通常为 7 天，可使用所选工具刷新。 [Apple 开发者模式说明](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) · [AltStore 刷新说明](https://faq.altstore.io/altstore-classic/your-altstore)


## macOS 构建

CI 使用 JDK 21、Gradle Wrapper 8.13、Xcode 26.0.1 编译共享框架，使用 Xcode 26.2 编译宿主和运行 iPad（A16）模拟器测试。项目生成脚本使用固定的 XcodeGen 2.49.0，并校验下载包的 SHA-256。

```sh
./gradlew :shared:compileCommonMainKotlinMetadata :shared:jvmTest
./gradlew :shared:assembleUPCPocketKitReleaseXCFramework
iosApp/generate-project.sh
xcodebuild -project iosApp/UPCPocket.xcodeproj -scheme UPCPocket -showdestinations
xcodebuild test -project iosApp/UPCPocket.xcodeproj -scheme UPCPocket \
  -configuration Release -destination 'platform=iOS Simulator,id=<模拟器 ID>' \
  -parallel-testing-enabled NO -resultBundlePath /tmp/upcpocket-offline-release.xcresult \
  ENABLE_TESTABILITY=YES SWIFT_ACTIVE_COMPILATION_CONDITIONS=OFFLINE_UI_TESTING
```

模拟器测试使用独立的本地存储和合成 V3 课表。Release 界面测试记录 UPCPocketKit 的校园业务请求数，并用 `XCTApplicationLaunchMetric` 记录 App 启动到可响应的时间。生成工程以 [project.yml](project.yml) 为准。

## 在 Device Hub 测试校园课表

在 Xcode 选择 `UPCPocketCampusPilot` Scheme 和 iPhone 或 iPad 模拟器，运行后在 Device Hub 打开「UPCPocket 校园测试」。模拟器使用独立的 `com.upcpocket.ios.campus-pilot` 容器。经 App 内的「课表 → 登录并同步」打开学校统一认证。完成校方登录后，App 会校验业务会话并自动同步当前教学周。若自动识别尚未成功，可在登录页点「验证登录」。已缓存周和同步后的课程在原生课表展示。

「服务 → 空闲教室」在同一测试构建中打开原生查询。上午、下午和晚上为快捷组，启用快捷组时日期和校区变更后自动查询，自选节次由「查询空闲教室」提交。

## 在 Device Hub 测试图书馆预约

`UPCPocketCampusPilot` 模拟器构建提供「服务 → 图书馆座位预约」。在 App 内打开学校统一认证后，图书馆会校验本人身份。用户可选择将已验证的图书馆会话保存到本机钥匙串。下次进入会重新校验身份，会话过期时通过校方认证续登。

唐岛湾 libseat 使用原生房间筛选、座号搜索和座位图。预约使用学校实际提供的起止时段，并在确认后再次核对座位与时段。「我的预约」可查看当前记录、取消有效预约和分页读取历史记录。学校要求预约验证码时，App 停在提交前并提示。学校写操作仍需本人验收。

图标来自 Android 项目的原始 SVG。iOS 使用同底色的无透明通道 PNG，由系统应用主屏图标遮罩。 [原始 SVG](https://github.com/dlam12138/UPCPocket/blob/d338fe6958f244ad75142b484bddcbff13a87bb0/docs/images/app-icon.svg) · [许可](Sources/AndroidAppIconLicense.txt)

## 签名内测分发

面向 PR 的 [KMP CI](https://github.com/UPC-Open-Dev/UPCPocket-iOS/actions/workflows/kmp-ci.yml) 上传合成测试的 `.xcresult`，同时编译无签名的 Release 真机目标进行兼容性检查。受信任内测包通过 [Signed offline TestFlight](../.github/workflows/offline-testflight.yml) 构建，使用项目 Apple 团队签名，上传到 TestFlight Internal Testing。Archive 写入受审查的完整提交 SHA，并与调度参数和通过的 `main` CI 核对。

仓库管理员启用 `main` 的 PR 审查规则，在 `offline-testflight` 环境限制部署分支为 `main`，配置必需审查人和禁止自审，再设置环境变量 `OFFLINE_TESTFLIGHT_ENABLED=true`。其余环境变量为 `APPLE_TEAM_ID`、`APPLE_PROFILE_NAME`、`APP_STORE_CONNECT_KEY_ID` 和 `APP_STORE_CONNECT_ISSUER_ID`。工作流通过环境密钥读取项目的分发证书、证书密码、App Store 分发描述文件和 App Store Connect API 密钥。提交合并且 CI 通过后，由维护者以完整 SHA 和未使用的构建号触发，审核该次部署，然后在 App Store Connect 中将构建分配给指定的内部测试组。 [GitHub 环境保护](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments) · [Apple TestFlight 分发](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases)

普通 Release 和离线 TestFlight 均关闭校园课表登录、同步和空闲教室直连。课表和服务广场提供经用户点击打开的校方网页，由系统处理网页会话。校方课表与空闲教室须分别提交授权、受支持的会话交接或传输及真机业务结果，再通过受审查的签名试点单独开放。

## 数据迁移

- 远端原型沿用 `com.upcpocket.ios`。旧版合并存储的日程与待办缺少类型，迁入为待办，保留原日期与完成状态。专注状态和历史继续使用原有存储。
- SwiftData 保存手动导入课表和个人记录；同一容器内保留已有数据。旧独立工程的 ID 为 `org.upcopendev.upcpocket`，两个 App 使用不同容器。通过原 V3 JSON 重新导入课表，个人记录留在旧 App 容器。
- 旧校园快照在启动时清理。试点的新课表快照走 UPCPocketKit 的按周接口，写入独立受保护缓存目录。 [缓存策略](../docs/ios-integration.md#持久化与验收)

## 真机离线验收

1. 在 iPhone 和 iPad 上安装项目方签名的普通 Release，记录构建号、完整 SHA、设备型号和系统版本。使用包含当天及下一周的合成 V3 JSON，从文件导入并确认。检查课表周网格、日列表、课程详情及首页今日课程。
2. 切换下一周，尝试导入缺周或格式无效的 JSON，核对上一份课表仍可读。打开飞行模式并关闭 Wi-Fi，结束 App 后重启，再核对首页、切周和离线通讯录。
3. 添加个人日程和一项待办，授权通知并设置未来提醒。在待办编辑中更改提醒时间，确认只在新时间收到提醒。再验证完成待办、关闭提醒或删除待办后，原时间无通知。检查重启后的个人记录和专注状态。
4. 在同一真机的 Release 构建上记录至少五次完全退出后启动到可响应的时间，记录中位数、构建号和设备型号。将请求计数、提醒及离线重启结果记录到 PR 或测试报告。

首页头图复用 Android UPCPocket 的四张日夜插图。 [授权说明](Sources/AndroidBannerLicense.txt)
