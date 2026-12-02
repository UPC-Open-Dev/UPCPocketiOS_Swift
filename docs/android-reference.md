# Android 原版调查

课表与空闲教室协议以 Android `d17cfdf8d2c928619925f74af273cd45850a30a0` 为首轮调查基准。导航、视觉与第二批模块复核了 `93c4bb709599a5e97e7b0434f4148e1a4a343df9` 的实现。 [接口契约](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/API.md) · [架构](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/ARCHITECTURE.md) · [协议来源与许可](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/docs/third-party/UPC-MCP.md)

宿舍电量、校园地图与外观复核了 Android `ac232ff3d7308f30d180b3cc60e80db6108bad4d`。Salvation7 的 iOS 版用于核对功能覆盖，其仓库未声明可复用源码的许可证。 [Android 许可](https://github.com/dlam12138/UPCPocket/blob/ac232ff3d7308f30d180b3cc60e80db6108bad4d/LICENSE) · [iOS 功能对照](https://github.com/Salvation7/UPCPocket-iOS/blob/main/ANDROID_PARITY.md)

## 模块与数据所有权

| Android 功能 | 接口与数据 | iOS 状态 |
| --- | --- | --- |
| 基础设施 `account`、`account-api`、`upc-auth` | Android 保存一份加密账密，按账号代次协调业务会话及私有数据的清理。密码只交受控认证层。插件与宿主管理导航和生命周期。 | 课表使用临时 WebKit 会话。KMP 持有登录尝试、业务 Cookie、缓存和失效状态。 |
| 移动课表 `timetable` | CAS 交接到校园 App，读取学期索引、指定周日期和课程。已同步周离线保存，记录与账号及时间关联。 | 启用校园能力时，App 内完成校方登录并自动读取当前教学周，切周缺缓存时按需查询。支持节次拆分和离线缓存。 |
| 空闲教室 `classroom` | 公开查询按校区、日期、教学楼和节次提交。`all` 是教室目录，`js` 是所选节次都空闲的教室集合。 | 启用校园能力时，两校区原生查询支持校区、日期、楼栋、上午/下午/晚上快捷组和手动选节次。 |
| 成绩及教务 `grades`、`jwxt` | 移动成绩按学期查询并使用加密缓存。教务通过独立 SSO，先核对学籍页学号，再按需读取成绩、考试、学业进度、课表、选课、教室、学籍与通知。教务首版结果保存在内存。 | 待接入。 |
| 校园卡 `card` | 余额按受控本人学号查询。本人流水独立登录、分页并常驻内存。余额快照和月度汇总按账号缓存。微信充值保存加密待查订单，支付与查单有独立状态。 | 服务广场提供校方入口，原生余额和交易能力待接入。 |
| 宿舍电量 `power` | 唐岛湾是带微信授权的旧校方网页。Android 按寝室保存上次电量读数。古镇口使用独立学校网页。 | 唐岛湾从 App 打开校方入口，由本人完成授权查询。KMP 校验和保存手工记录的寝室及电量，按输入的电价和金额做本机充值估算。古镇口继续使用校方网页。 |
| 宿舍电量 `power` | 唐岛湾旧查询使用明文 HTTP 表单，古镇口使用独立学校网页。 | 两校区保留官方网页入口。唐岛湾需微信授权，两站点本轮 HTTPS 探测均遇到证书问题。 |
| 图书馆 `library` | libseat、超星 seat、seatengine 各有会话和本人核验，座位布局、时间窗、预约及取消协议各异。隐藏座位属于设备偏好。 | 模拟器校园测试构建已接入唐岛湾 libseat 的学校登录、本人会话、座号及布局选座、预约、当前及历史记录与取消。古镇口超星 seat/seatengine 独立协议待接入，真实写操作待本人验收。 |
| 石光 `shiguang`、e站通 `service-portal` | 独立认证及只读个人数据，分别查询活动、学分学时或办事目录、本人事项。 | 待接入。 |
| 校园通讯录 `directory` | 办事窗口和教师名录分别维护随包数据和来源。 | KMP 解析公开办公电话，按校区及关键词筛选。SwiftUI 展示办事地址、官网来源与拨号或复制操作。 |
| 校园地图 `campusmap` | 唐岛湾和古镇口随包地点、底图和有向步骑路网。骑行可在接点转入步行；部分古镇口西区地点无法接路。 | 服务广场提供两校区离线浏览、地点检索、步骑路线预览与按需前台定位。保留 OpenStreetMap 署名与 ODbL 1.0 许可。 |
| 卓越楼、培养方案 | `floorplan`、`curriculum` 使用随包楼层资源或学校公开页面。 | 待接入。 |
| 待办、日程、专注 `todo`、`focus` | Room 持有任务、截止时间、提醒 revision、个人日程和专注活动与历史。校区、外观、首页布局等使用 DataStore。 | SwiftUI 宿主持有本机待办、日程、番茄钟状态和专注记录。首页、课表和专注共用同一份状态。 |
| 宿主与 PWA | Android 宿主含系统组件、提醒、诊断及 APK 更新。PWA 用 IndexedDB 保存 V3 学期导出的所有周及本机事项。 | SwiftUI 宿主提供首页、课表、服务、专注。本机待办支持系统提醒，课表支持 V3 文件和剪贴板导入。WidgetKit 待接入。 |

详见原版的业务链路、持久化和隐私说明。 [业务会话](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/docs/adr/002-account-generation-and-business-sessions.md) · [数据所有权](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/docs/adr/003-data-ownership-and-schema-compatibility.md) · [隐私说明](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/docs/PRIVACY.md) · [官方入口](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/docs/upc/%E5%AE%98%E6%96%B9%E5%85%A5%E5%8F%A3.md)

## 导航与界面

- 首页、课表、服务、专注沿用 Android 的一级组织。窄窗采用悬浮胶囊，宽窗使用 iPad 侧栏。首页采用校区日夜头图、玻璃卡片及彩色图标，并从本机真实缓存派生教学周与今日课程。 [Android 导航](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/app/src/main/java/com/upcpocket/app/ui/nav/AppNav.kt) · [玻璃卡片](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/core/designsystem/src/main/kotlin/com/upcpocket/app/ui/components/GlassCard.kt)
- 周网格以校方周日期和节次排列。相同课程名经过稳定哈希获得同一色调；有重叠的课程合为可点开的一组，保留每门课程详情。 [Android 配色](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/feature/timetable/src/main/kotlin/com/upcpocket/app/timetable/TimetableCourseColors.kt) · [iOS 网格](../iosApp/Sources/TimetableGrid.swift)
- 服务目录统一处理分类、搜索和置顶。常用校方与学习平台地址参考 Android 目录，启用校园能力时，课表和空闲教室走应用内页面。其余官网条目交由系统浏览器打开。 [官方网页](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/app/src/main/java/com/upcpocket/app/ui/official/OfficialWebLinks.kt) · [学习平台](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/app/src/main/java/com/upcpocket/app/ui/learning/LearningPlatforms.kt)

- 外观设置支持跟随系统、浅色和深色，以及卡片材质和主题配色。SwiftUI 通过环境将设置传给各页面，开启系统减弱透明度时采用实色背景。 [Android 设计系统](https://github.com/dlam12138/UPCPocket/tree/ac232ff3d7308f30d180b3cc60e80db6108bad4d/core/designsystem)

## 离线地图数据

两校区地点、道路、建筑轮廓和入口来自原版 `campus_map.json`。该资源内记录 OpenStreetMap 请求范围与唐岛湾补充点位来源。App 和仓库同包分发数据及 ODbL 1.0 许可，地图页显示 © OpenStreetMap contributors。入口开放情况和实际通行待现场核实。 [原版数据](https://github.com/dlam12138/UPCPocket/blob/ac232ff3d7308f30d180b3cc60e80db6108bad4d/feature/campusmap/src/main/assets/campus_map.json) · [导航设计](https://github.com/dlam12138/UPCPocket/blob/ac232ff3d7308f30d180b3cc60e80db6108bad4d/docs/adr/007-offline-campus-navigation.md) · [OpenStreetMap 许可](https://www.openstreetmap.org/copyright)

## 校方协议

| 操作 | 学校接口 | 主要输入与返回 |
| --- | --- | --- |
| 课表登录 | `cas.upc.edu.cn/cas/login` → `app.upc.edu.cn/a_upc/api/cas/login` → `/site/weekschedule/index` | `service` 绑定课表回调。校方处理密码、验证码和二次验证。KMP 仅采纳业务域 Cookie，以学期索引读取确认会话可用。 |
| 学期索引 | `GET /timetable/wap/default/get-index` | `d.termInfo` 提供学年标识、学期、开学日和周数，`d.params` 提供学校报告的学期与周次。 |
| 指定周课表 | `POST /timetable/wap/default/get-datatmp` | 表单字段 `year`、`term`、`week`、`type=2`。返回 `d.weekdays` 和 `d.classes`，分别决定日期和课程项目。课程节次取自 `lessArr`，非连续节次拆开展示。 |
| 空闲教室 | `POST /freeclass/wap/default/search-all` | 表单字段 `xq`、`date`、`lh`，每一节提交一个 `jc[]`。返回 `d.listLh`、`d.all`、`d.js`。 |

业务请求走学校 HTTPS。课表遇到校方登录跳转、登录表单或业务码 `10013` 时请求重新授权。学校课表索引没有可核对的学号，新会话成功时会替换上一次的缓存，避免把上一会话的课程归给本次登录。失败的按周查询保留旧快照，完整七天均无课程才表示该周已同步且无课。 [课表认证源码](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/core/upc-auth/src/main/kotlin/com/upcpocket/app/upcauth/UpcTimetableAuthenticator.kt) · [课表解析源码](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/feature/timetable/src/main/kotlin/com/upcpocket/app/timetable/TimetableProtocol.kt) · [空闲教室源码](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/feature/classroom/src/main/kotlin/com/upcpocket/app/data/classroom/FreeClassroomRepository.kt)

唐岛湾电量直查依赖旧校方站点的 Web Forms 会话与微信授权。Android 实现利用未校验的授权参数取得查询表单。iOS 从学校入口打开网页，由校方处理微信授权、候选房间和读数。旧站点仍使用 HTTP，App 的 ATS 例外仅限该电量域名。 [iOS 电量契约](ios-integration.md#宿舍电量)
