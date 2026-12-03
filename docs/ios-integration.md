# UPCPocketKit 接入 SwiftUI

> 本页记录 KMP 基线的宿主接入约定。以下 Gradle 命令在基线工作树中运行，重建方式见 [迁移进度](migration-plan.md#重建对照组)。当前实现参见 [原生 Swift 架构](native-swift-architecture.md)。


`shared/` 使用根目录的 Gradle Wrapper 和版本目录构建 `UPCPocketKit`。`iosApp/` 用 XcodeGen 生成 App 工程，通过 `SchoolKitService` 适配 SwiftUI 需要的状态和页面数据。 [App 构建与试跑](../iosApp/README.md) · [Swift 适配层](../iosApp/Sources/SchoolService.swift)

## 从 GitHub Actions 获取框架

1. 登录 GitHub，在 [KMP CI](https://github.com/UPC-Open-Dev/UPCPocket-iOS/actions/workflows/kmp-ci.yml) 中选中对应提交的成功运行。框架产物在 `main` 推送后生成。PR 上传合成测试报告。
2. 在运行概要的 **Artifacts** 中下载 `UPCPocketKit-xcframework`。产物保存 30 天。解开下载的 ZIP，得到保留框架目录结构和文件权限的 `UPCPocketKit.xcframework.tar.gz`。 [GitHub 下载步骤](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts)
3. 在仓库根目录解包，将 `UPCPocketKit.xcframework` 放入 `iosApp/Frameworks/`。更新产物时，先将上一个框架目录移出 `Frameworks/`，再解包新版本。

```sh
mkdir -p iosApp/Frameworks
tar -xzf ~/Downloads/UPCPocketKit-xcframework/UPCPocketKit.xcframework.tar.gz -C iosApp/Frameworks
```

如解压到其他目录，将命令中的归档路径改为实际位置。CI 的 Release 框架可用于宿主联调，包含 ARM64 真机切片和 ARM64、x86_64 模拟器切片。

## macOS 本地构建

在 macOS 上使用 JDK 17 或更新的 JDK，并通过 `xcodebuild -version` 核对 Xcode。CI 用 Xcode 26.0.1 的 SDK 编译框架，与 Kotlin 2.3.10 的 Xcode 兼容版本一致。宿主编译、iPad 模拟器测试和真机打包使用 `macos-26` 预装的 Xcode 26.2 与 iOS 26.2 平台。 [CI 镜像](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md#xcode) · [KMP 版本兼容表](https://kotlinlang.org/docs/multiplatform/multiplatform-compatibility-guide.html#version-compatibility)

```sh
./gradlew :shared:assembleUPCPocketKitDebugXCFramework
./gradlew :shared:assembleUPCPocketKitReleaseXCFramework
```

产物位于 `shared/build/XCFrameworks/debug/` 或 `shared/build/XCFrameworks/release/`。

## 链接与最低系统版本

在 Xcode 的应用 target 中加入 `iosApp/Frameworks/UPCPocketKit.xcframework` 或本地构建的框架。静态链接时选择 **Do Not Embed**，在 Swift 中使用 `import UPCPocketKit`。同一次构建链接一种配置。导出通过 Kotlin/Native 的 Objective-C 桥接。 [XCFramework 构建](https://kotlinlang.org/docs/multiplatform/multiplatform-build-native-binaries.html) · [Swift 互操作](https://kotlinlang.org/docs/native-objc-interop.html)

当前固定 Kotlin 2.3.10 和 Ktor Darwin 3.4.1。`shared/build.gradle.kts` 将框架下限显式设为 **iOS 15.0**。`iosApp` 使用 Observation 和 SwiftUI，应用 target 的部署下限为 **iOS/iPadOS 17.0**，`TARGETED_DEVICE_FAMILY` 为 `1,2`。 [App 工程配置](../iosApp/project.yml) · [Xcode 系统要求](https://developer.apple.com/xcode/system-requirements/)

```mermaid
flowchart LR
    UI[SwiftUI / @MainActor] --> Kit[UPCPocketKit]
    UI --> Web[独立 WKWebView]
    Web --> CAS[校方 CAS]
    Web -->|课表业务 Cookie| Kit
    Kit -->|Darwin HTTP| App[校方课表和空闲教室]
    Kit --> Cache[iOS Caches 课表快照]
```

## 校园试点的课表登录

Swift 宿主由 `CAMPUS_TIMETABLE_PILOT` 和 `CAMPUS_CLASSROOMS_PILOT` 分别启用两项能力。默认构建和签名离线 TestFlight 均关闭。宿主的 `CampusRepositories` 在 HTTP 层独立限制相应的校园 API。模拟器可用 `UPCPocketCampusPilot` Scheme 进行用户手动测试。以下登录流程适用于课表试点。

1. 用户发起登录后，宿主先撤下旧校园课表并清理快照，再通过 `SchoolKitService` 创建新尝试。保留返回的 `TimetableLogin`，每次尝试创建独立的 `WKWebViewConfiguration`，设置 `websiteDataStore = .nonPersistent()`，加载 `loginUrl`。
2. 在 `WKNavigationDelegate` 中用 `attempt.allowsNavigation(url:)` 判断文档导航，拒绝空 target frame、弹窗及不匹配的 URL，并使用系统默认 TLS 校验。密码和验证步骤均留在校方页面。 [WebKit 临时存储](https://developer.apple.com/documentation/webkit/wkwebsitedatastore/nonpersistent())
3. 主文档加载完成后，用 `attempt.isLandingPage(url:)` 检查课表落地页。从本次 WebView 的 Cookie store 读取 Cookie，向 `completeLogin(login:landingUrl:cookies:)` 传入精确属于 `app.upc.edu.cn` 的项。同一时刻只验证一次，登录页提供手动验证以处理网页脚本延后写入 Cookie 或临时请求失败。 [读取 WebKit Cookie](https://developer.apple.com/documentation/webkit/wkhttpcookiestore/getallcookies(_:))
4. KMP 以已校验的 Cookie 请求课表索引，只有索引读取且新快照落盘成功时才返回 `TimetableIndex`。收起登录视图并释放独立 WebView。各登录入口都自动同步当前教学周，从已有课表的同步操作进入登录时保留有效的选周。已登录后切周先读缓存，缺失时查询该周。用户取消或遇到不可重试的验证错误时，撤销会话并清理快照。会话代次在发布和写入前复核，已取消的请求无法发布结果。 [登录页面](../iosApp/Sources/SchoolLoginView.swift) · [会话状态](../iosApp/Sources/TimetableModel.swift)

接入片段使用 Swift async 导入。导航代理应先持有 `TimetableLogin`，再调用 `webView.load`。

```swift
import UPCPocketKit
import WebKit

@MainActor
func completeTimetableLogin(
    repository: TimetableRepository, attempt: TimetableLogin, webView: WKWebView
) async throws -> PocketResult<TimetableIndex>? {
    guard let landing = webView.url?.absoluteString,
          attempt.isLandingPage(url: landing) else { return nil }

    let webCookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
    guard webView.url?.absoluteString == landing, !Task.isCancelled else { return nil }

    let cookies = webCookies.compactMap { cookie -> TimetableWebCookie? in
        let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
        guard domain.lowercased() == "app.upc.edu.cn" else { return nil }
        return TimetableWebCookie(
            name: cookie.name, value: cookie.value, domain: cookie.domain, path: cookie.path,
            expiresAtEpochMillis: cookie.expiresDate.map {
                Int64($0.timeIntervalSince1970 * 1000)
            } ?? Int64.max
        )
    }
    return try await repository.completeLogin(
        login: attempt, landingUrl: landing, cookies: cookies
    )
}
```

## 仓库与状态

`PocketResult<T>` 的 `value` 和 `error` 只有一个有值。业务错误使用 `PocketError`，界面可据此呈现状态。Kotlin 枚举通过 Objective-C 以类导入，Swift `switch` 保留 `default`。可在 `@MainActor` 上调用 suspend 方法的 `async throws` 导入或使用生成的 `completionHandler`。Swift Task 取消与 Kotlin 协程取消应分别处理。视图切换时可以忽略已过期的任务结果，身份切换时调用下列明确的会话操作。 [Swift suspend 导入](https://kotlinlang.org/docs/native-objc-interop.html#suspending-functions)

| 仓库方法 | 行为 |
| --- | --- |
| `timetable.cachedIndex()`、`cachedWeek(year:term:week:)` | 首屏可直接读取本地快照。`CACHE_MISSING` 表示没有匹配的缓存。 |
| `timetable.cachedWeekForDate(date:)` | 读取覆盖该上海校园日期的完整缓存周。有多份匹配时取同步时间最新的一份。首页使用这个入口读取今日课程。 |
| `timetable.refreshIndex()` | 使用当前会话查询学期索引，保留学期信息一致的已同步周。 |
| `timetable.syncWeek(year:term:week:)` | 用索引中的学年和学期标识查询所选教学周。成功空周的 `meetings` 为空，且仍有七天 `dates`。 |
| `timetable.signOut()` | 使当前会话和未完成的登录失效并清除课表缓存。返回 `nil` 表示清除成功。返回 `STORAGE` 时提示重试清除，磁盘清理标记阻止读取此前的课表，宿主会在重启后继续尝试清理。 |
| `classrooms.query(query:)` | 接受 `FreeClassroomQuery`，包含 `Campus`、上海日期、教学楼（全部传 `全部`）和 `1...13` 范围内的节次。返回选楼项、目录和 `availableRooms`。 |
| `UpcPocket.shared.power.cached()`、`save(building:room:kwh:)`、`clear()` | 读取、提交或清除手工记录。楼号、房间号、读数和 Unix 毫秒记录时间一起原子保存，`CACHE_MISSING` 表示尚无记录。 |
| `UpcPocket.shared.power.estimate(amount:unitPrice:)` | 以元和元/度的十进制字符串计算预计电量，分别支持两位和四位小数，结果按四舍五入保留两位小数。无效金额或无效、为零的单价返回 `INVALID_INPUT`。 |
| `CampusDirectory.companion.parse(raw:)` | 校验办公通讯录的 UTF-8 JSON，成功返回可查询的目录，资源损坏或不符合格式时返回 `nil`。 |
| `directory.search(campus:keyword:)` | 校区使用 `tdw` 或 `gzk`。空搜索词列出校区办公窗口，关键词匹配单位、窗口名称、地址、号码与别名。 |

`AUTH_REQUIRED` 表示需要建立新的业务会话，`LOGIN_IN_PROGRESS` 表示登录交接未结束。`SUPERSEDED` 表示该调用所属的会话或尝试已被替换，界面丢弃对应结果。`TIMEOUT`、`NETWORK`、`UPSTREAM` 可提示稍后重试。`PROTOCOL`、`RESPONSE_TOO_LARGE` 表示学校返回无法使用。`INVALID_INPUT` 表示调用参数越界，`STORAGE` 表示本地读写失败。换号或退出时，宿主也应清空页面已持有的个人数据。

课表日期使用上海校园日期的 `yyyy-MM-dd`。`isoWeekday` 周一为 1、周日为 7。`fetchedAtEpochMillis` 是 Unix 毫秒时间戳，缓存里的 `currentWeek` 是当时学校报告的周次。可用 `TimetableBellSchedule.shared.timeForPeriod(period:)` 取得第 1 至 12 节的学校作息。第 13 和 14 节返回 `nil`。Kotlin `Int` 在函数参数中通常导入为 `Int32`，可空 `Int` 和列表中的 `Int` 使用 `KotlinInt`。

## 校园通讯录与服务入口

XcodeGen 将 `DirectoryData.json` 加入 App bundle。SwiftUI 从 bundle 加载该资源，KMP 负责解析、校验和筛选。资料只收录学校公开的办公电话、办事地点和官网来源，离线可用。校园通讯录走原生页面。普通构建的空闲教室页面提供校方网页。启用校园能力时，服务目录中的课表和空闲教室走各自的原生页面。官网条目交由系统浏览器打开。唐岛湾电费沿用校方微信授权入口，古镇口由独立官网处理，TLS 校验由系统执行。 [SwiftUI 通讯录](../iosApp/Sources/DirectoryView.swift) · [KMP 目录](https://github.com/UPC-Open-Dev/UPCPocketiOS_Swift/blob/e831a3433f871b2b15eeeed3dcc82369d35e5b32/shared/src/commonMain/kotlin/com/upcpocket/shared/directory/CampusDirectory.kt) · [资料许可](../iosApp/Sources/DirectoryLicense.txt)

## 图书馆原生预约

图书馆使用独立的 `CAMPUS_LIBRARY_PILOT` 开关和 libseat 专用会话。学校认证只在非持久化 WebKit 中进行。Swift 传输层限定图书馆 HTTPS 主机并拒绝重定向，兑换或复核后才发布本人会话。用户可选择在本设备钥匙串保存该会话。密码始终由学校页面处理。

房间、座位、时段及预约状态使用 libseat 的服务端标识；座位图与座号模式使用同一布局数据。预约确认后复查座位、时段和验证码设置。取消前重读当前预约。写请求结果未知时刷新官方列表，并在当前 App 进程内阻止重复提交相同操作。「我的预约」以学校分页历史为准并按记录 id 合并当前在座状态；预约提交后同时核对当前与历史，避免未来日期的预约只出现在历史接口时被显示成空列表。模拟器验证使用合成响应；校方登录页和真实写入的验证分别记录。

## 宿舍电量

唐岛湾使用校方原始入口。本人按网页提示在微信完成授权，房间选择和读数查询由校方页面处理。可通过系统分享菜单将校方链接发到微信打开。KMP 的 `PowerRepository` 在 `Library/Application Support/UPCPocketKit` 保存最新一条手工记录，读数为非负十进制字符串，最多三位小数。保存时校验楼号和房号，读写失败返回 `STORAGE`。估算只使用本人输入的金额和单价。古镇口入口继续由独立校方页面处理。 [SwiftUI 电量页](../iosApp/Sources/PowerView.swift) · [KMP 仓库](https://github.com/UPC-Open-Dev/UPCPocketiOS_Swift/blob/e831a3433f871b2b15eeeed3dcc82369d35e5b32/shared/src/commonMain/kotlin/com/upcpocket/shared/power/PowerRepository.kt)

XcodeGen 从 `project.yml` 生成 `Info.plist`。ATS 的 HTTP 例外仅限 `dfcz.upc.edu.cn`，其他域名使用系统默认策略。CI 检查 IPA 中实际生成的 `NSExceptionDomains`。 [App 工程配置](../iosApp/project.yml) · [Apple ATS 域名例外](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsexceptiondomains)

## 校园地图

XcodeGen 将 `CampusMapResources/` 加入 App bundle。SwiftUI 加载其中的 `campus_map.json`，绘制底图和路线，并在用户点按后请求一次系统前台位置。地点检索和路线规划均在 KMP 本机完成。 [SwiftUI 地图页](../iosApp/Sources/CampusMapView.swift) · [KMP 地图](https://github.com/UPC-Open-Dev/UPCPocketiOS_Swift/blob/e831a3433f871b2b15eeeed3dcc82369d35e5b32/shared/src/commonMain/kotlin/com/upcpocket/shared/campusmap/CampusMap.kt) · [定位用途配置](../iosApp/project.yml)

| 方法 | 行为 |
| --- | --- |
| `CampusMap.companion.parse(raw:)` | 校验两校区的地图资源。无效 JSON 或无效路网返回 `PROTOCOL`。 |
| `map.search(campus:query:)` | 校区为 `tdw` 或 `gzk`。按名称、别名、类别和片区检索带坐标地点，空关键词返回空列表。 |
| `map.routePlaces(campus:startPlaceId:startPoint:endPlaceId:bike:)` | 起点传地点 ID 或 `MapPoint(lon:lat:)`，二选一。终点传地点 ID。坐标使用经纬度，路线优先采用可接路的已核对入口。 |
| `map.route(campus:start:end:bike:)` | 起点与终点均传经纬度，返回有向路网中的步行或骑行路线。 |

`MapRoute` 提供路径坐标、距离（米）、预计耗时（秒）和可用的终点入口名称。骑行路线可沿已有步道走到可骑路段，`bikeFromIndex` 标记上车位置，`walkFromIndex` 标记下车转步行的位置。索引从零开始，`-1` 表示该段不存在。路由参数无效返回 `INVALID_INPUT`，地点缺少接路或路网不连通返回 `CACHE_MISSING`，骑行失败时界面提供步行选项。

地图数据以 ODbL 1.0 分发。随包数据、来源记录和完整许可在同一目录，地图页显示 OpenStreetMap 署名。唐岛湾楼门实际开放情况和古镇口西区路网覆盖仍按现场情况判断。 [地图数据与许可](../iosApp/Sources/CampusMapResources/) · [OpenStreetMap 许可](https://www.openstreetmap.org/copyright)

## 持久化与验收

iOS 在 `Library/Caches/UPCPocketCampusTimetable` 用原子写入和 `NSFileProtectionComplete` 保存校园索引及已同步周。目录由系统排除在设备备份之外，并可由系统回收。迁入前的 `Library/Caches/UPCPocketKit` 缓存清理后重新同步。Cookie 只存在内存。清理时作废会话、撤下显示，再删除磁盘快照；删除前写入清理标记，成功后移除。Swift 宿主也保留清理待完成状态，启动优先重试。 [Apple 文件目录约定](https://developer.apple.com/documentation/foundation/using-the-file-system-effectively) · [Apple 文件保护选项](https://developer.apple.com/documentation/foundation/nsdata/writingoptions/completefileprotection)

SwiftData 存储手动导入、日程和待办，CloudKit 关闭。手动课表只在恢复或导入时解码，按教学周和上海日期索引。番茄钟保存截止时间或暂停余量，前台恢复时核对是否完成。课程、日程和专注均按上海日期归集。

SwiftUI 使用本机持久化保存置顶服务、外观和视图偏好。`AppearanceModel` 通过 SwiftUI 环境传播显示模式、材质和配色。番茄钟保存截止时间或暂停余量，前台恢复时核对是否完成，以截止时间记录专注归属日。课程、日程和专注均使用上海校园日期。 [外观设置](../iosApp/Sources/AppearanceModel.swift) · [本机日程与专注](../iosApp/Sources/PlannerModel.swift)

CI 运行合成测试和真机目标编译。真机设备、项目方签名、校园课表会话和空闲教室传输的验收证据分别记录。 [离线试跑](../iosApp/README.md#真机离线验收)
