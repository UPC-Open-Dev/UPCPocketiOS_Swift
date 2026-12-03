# UPCPocket Swift 开发与试跑

在 macOS 用 Xcode 26.2 或更新工具链和 iOS 模拟器运行时。已在 Xcode 27.2 实跑，Apple Silicon 与 iOS 17.0 以上目标保持兼容。项目生成器固定为 XcodeGen 2.49.0，脚本对下载 ZIP 校验 SHA-256。XcodeGen 只在生成工程时使用。

```sh
iosApp/generate-project.sh
xcodebuild -project iosApp/UPCPocket.xcodeproj -scheme UPCPocket -showdestinations
xcrun simctl list devices available
```

从仓库根目录执行，替换命令中的模拟器 UUID。Release 测试使用独立合成数据。跑 iPhone 和 iPad 各一轮。

```sh
xcodebuild test -project iosApp/UPCPocket.xcodeproj -scheme UPCPocket \
  -configuration Release -destination 'platform=iOS Simulator,id=<UUID>' \
  -parallel-testing-enabled NO -derivedDataPath .artifacts/simulator \
  ENABLE_TESTABILITY=YES SWIFT_ACTIVE_COMPILATION_CONDITIONS=OFFLINE_UI_TESTING
```

无签名真机构建及链接校验。

```sh
xcodebuild build -project iosApp/UPCPocket.xcodeproj -scheme UPCPocket \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath .artifacts/device CODE_SIGNING_ALLOWED=NO SWIFT_ACTIVE_COMPILATION_CONDITIONS=""
scripts/verify-release.sh .artifacts/device/Build/Products/Release-iphoneos/UPCPocket.app
```

## 校园服务开关

- 正式 Release 的用户可以离线导入课表，或打开校方网页办理校园业务。原生课表、空闲教室、图书馆和电量直连保持关闭。
- 本地模拟器的 `UPCPocketCampusPilot` 使用单独的 Bundle ID 和现有四项开关，便于在授权条件下试跑。Debug 模拟器保留原课表、教室、图书馆、电量测试开关。
- 典型离线验收流程从首页进入课表，导入或粘贴 V3 数据，切换教学周，在手机上核对周网格同屏七天和第 1–12 节，再重启检查同一学期。服务页可选择校区并走学校官方查询入口。
- 获得授权后，可在独立校园试点环境用本人账号验证 CAS、同步一周和切换校区查询。唐岛湾的原生座位图可缩放和拖动，密集布局默认放大座号。预约及取消按确认界面逐项核对。
- 图书馆选馆页提供唐岛湾、古镇口东区和求是馆。后两馆使用各自的超星官方预约页面，由系统浏览器视图提供登录、选座、预约和核验。App 的唐岛湾业务会话不传给超星。实验 CI 只构建无签名包和合成测试结果。

更换已安装的签名版本前需保留容器中的个人数据。使用相同 Bundle ID 与合适的签名身份才能验证覆盖升级。对照构建与回退见 [迁移进度](../docs/migration-plan.md)。
