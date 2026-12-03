# 功能对照

## 对照基线

本地 `baseline/kmp` 固定在 `e831a3433f871b2b15eeeed3dcc82369d35e5b32`。源仓库当时的 `origin/main` 是 `5db9493b03f7fb67edad672484dbc1dc189a52d6`，为该提交的祖先。基线包含已在本机提交的图书馆和电量开发。忽略的私有加密组件、构建缓存和本机配置不属于版本化基线。Android 仅通过现有迁移记录和有许可的随包资料查阅。

| 功能 | 基线实现和发布边界 | Swift 迁移位置和验证入口 |
| --- | --- | --- |
| 首页、服务广场、置顶、官方链接、外观 | SwiftUI / UserDefaults，窄窗使用底栏、宽窗使用侧栏 | 保留 HomeView、ServicesView、AppearanceModel，ServiceDirectoryTests、AppearanceTests、离线 UI 测试 |
| V3 文件和剪贴板、离线手动课表 | 原生 SwiftData、导入校验、周索引、日列表与周网格 | 保留 LocalData、ManualTimetable、TimetableImport、TimetableView，TimetableTests、OfflineFlowTests |
| 校园登录、课表索引与周同步、今日课、校历作息 | WebKit + Kotlin 仓库，模拟器试点开关，默认 Release 只保留校方网页入口 | SchoolLoginView、SchoolService、原生校园仓库，CampusModelsTests、SchoolBackendTests，校园真网待验 |
| 空闲教室 | Kotlin 校区/节次表单、校方目录与空闲交集，默认走官方网页 | ClassroomView、ClassroomModel、原生校园仓库，CampusModelsTests、SchoolBackendTests，校园真网待验 |
| 图书馆座位、预约、取消、历史、验证码 | 已有 Swift URLSession / WebKit / Keychain，模拟器试点，默认提供官方入口 | 保留唐岛湾原生 Library 模块，新增古镇口东区与求是馆各自的官方预约页面，真实登录及写入需本人验收 |
| 校园地图、地点检索、步行骑行、入口、当前定位 | SwiftUI Canvas / CoreLocation，Kotlin 数据校验和有向路由，沿用两校区实测覆盖边界 | CampusMapView 和 Swift 路由引擎，CampusMapTests，现场通行和真机定位待验 |
| 办公通讯录 | SwiftUI 查看/拨号/复制，Kotlin 离线解析与筛选 | DirectoryView、CampusDirectory，DirectoryTests |
| 唐岛湾查询、上次房间/读数、古镇口转官方 | 已有 Swift 表单解析、TLS、私有加密扩展，唐岛湾直连仅试点，缺扩展时仅当前会话保留敏感数据 | 保留 Power 目录和开关，公开构建以 CryptoKit 和 Keychain 加密 v2 并保留原 v1 扩展接口，真网与私有扩展待验 |
| 电量手工记录、充值估算 | Kotlin 本机 JSON、整数定点估算 | PowerModel、Swift 手工记录仓库，PowerTests |
| 日程、待办和本地一次性提醒 | SwiftData / UserNotifications，包括旧偏好数据迁移 | 保留 Planner、TaskReminders，PlannerTests、LocalDataTests、OfflineFlowTests |
| 番茄钟、专注历史 | SwiftUI / SwiftData / UserDefaults，重启恢复与结算 | 保留 Focus、Planner，FocusTests、LocalDataTests |
| iPad 与分屏 | 项目支持 iPhone/iPad 及 iOS 17.0，窗口内响应式布局 | 保留宿主设置和视图，iPad 与 iPhone 模拟器套件 |
| WidgetKit、App Intents、独立多窗口协调 | 源码没有组件/快捷指令 target，也没有独立的多窗口协调功能 | 不构造占位能力，保留现有 WindowGroup 与布局 |

原有套件覆盖公开资源、业务协议、磁盘持久化和合成交互。测试源码的存在不能证明本次运行成功，实际结果见同目录的构建和测量记录。

## 构建和依赖审计

- `shared/src/commonMain` 向 Swift 提供课表、教室、地图、通讯录和手工电量。业务网络在 `commonMain/network`，Apple 实现由 Ktor Darwin 驱动，通用测试使用 Ktor MockEngine，JVM 测试另查磁盘恢复和随包目录。
- `shared/build.gradle.kts` 生成静态 UPCPocketKit，包含 arm64 真机及配置中的 arm64/x86_64 模拟器目标。本地已有框架只有 arm64 真机和 arm64 模拟器切片。静态链接必须同时检查符号/链接命令及动态库。
- Swift 桥接集中于 SchoolService、CampusMapView、DirectoryView、PowerModel 和对应测试。其余 SwiftUI、持久化、图书馆和电量查询已经原生。
- AppInfo.plist 保留单域 ATS 例外，project.yml 保留部署下限、设备族、图标/地图资源和校园能力开关。现有 Gradle CI 与签名发布流程可从基线分支查阅。
