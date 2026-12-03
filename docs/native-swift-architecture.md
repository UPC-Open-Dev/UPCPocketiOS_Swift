# UPCPocket 原生 Swift 架构

## 模块与依赖

| 入口或组件 | Swift 实现 | 数据和生命周期 |
| --- | --- | --- |
| App、首页和各功能界面 | SwiftUI、Observation，主线程视图状态 | WindowGroup、现有窄窗/宽窗导航，应用级服务实例 |
| 课表模型、校园登录 | TimetableModel、NativeSchoolService、SchoolLoginView | 非持久 WKWebView，会话和页面状态隔离 |
| 校园课表和教室业务 | NativeTimetableRepository、SchoolTimetable、SchoolClassrooms | Actor 管课表缓存和会话，可取消的串行课表请求，独立公开教室查询 |
| 校园传输 | SchoolHTTP、SchoolLoginPolicy、SchoolDocument | 延迟创建的 ephemeral URLSession，固定 HTTPS 地址、限制返回体积、Codable |
| 手动课表、日程和专注 | LocalData、ManualTimetable、LocalPlanner、TaskReminders | 原 SwiftData 和 UserDefaults 名称，UserNotifications 本机提醒 |
| 地图、通讯录 | CampusMap、CampusDirectory | App 的公开随包资源。地图支持分类浏览、路线预览和前台导航，路线在后台计算，离开页面时取消未完成的任务。 |
| 图书馆 | 原生 LibraryModel、LibraryRepository、LibraryLoginView | 唐岛湾使用独立 HTTPS 客户端与 Keychain，古镇口东区及求是馆在系统浏览器视图内使用各自官方预约页 |
| 电量 | 原生 ElectricityService、PowerQueryModel、ManualPowerStore | 校方链接和直连开关保持，手工 JSON 兼容，查询快照设备端加密 |

原 KMP 宿主通过静态 UPCPocketKit 桥接五项业务。实验 App 移除框架条目、桥接导入、Gradle 复制步骤和桥接错误转换。Xcode 工程的 Swift 入口与测试直接依赖 Apple SDK，参照用 Kotlin 源码不进入编译目标。

## 数据兼容

- 校园课表以原 `Library/Caches/UPCPocketCampusTimetable/timetable.json` 的 v1 字段和 Unix 毫秒读写，写回明确保留供 KMP 解码的空字段。以前的 Caches/UPCPocketKit 继续按原策略清理。Release 关闭直连时仍执行原宿主的校园缓存清理。
- 手工电量沿用 `Application Support/UPCPocketKit/power.json` 和定点估算规则，新文件采用原子写入与完整文件保护。库目录名称保留用于已有设备数据兼容。
- V3、SwiftData、偏好、原图书馆钥匙串键值和提醒标识维持原格式。覆盖升级与真机回装需用相同签名身份实测。
- 查询电量密文在原私有扩展存在时沿用原 v1。独立公开版本使用分开的 v2 文件和 Keychain 设备密钥，既有 v1 文件仍可交给原扩展读取。两种格式可以各自回滚到相应的构建。

## 性能设计

课表周网格按可用宽度平分七天，显示第 1–12 节。新入站课表校验节次上限，旧快照仍可解码，呈现时排除原先超出范围的记录。保留课表导入与首页交互。校园传输按需初始化，读和网络工作在业务 actor，文件 I/O 按 16 MiB 上限处理。地图解析与路线离开主线程，地图坐标一次解码，路径用优先队列遍历有向状态图。地图数据和路由约束由合成图与同一份随包资源核对。启动与内存改进幅度由 [对照数据](benchmark-results.md) 判断。
