# 航迹 FlightLog

[English](README.md) · 简体中文

在离线地球上回看飞过的航线，用登机牌记录每一段旅程，按年查看飞行里程、时长和准点率。航班保存在本机，也可以通过自己的 GitHub 私有仓库在电脑、手机和平板之间同步。

[官方网站](https://flightlog.henry.cn.eu.org/) · [下载 v3.0.1](https://github.com/henry-ji/flightlog/releases/tag/v3.0.1) · [安装说明](#下载与安装) · [PC 版](#pc-版) · [iOS 版](#ios-版) · [Android](android/README.md)

## 3.0.1 更新

修复了拖动离线地球时海岸线忽明忽暗的问题。按下和松手时，海岸线保持可见。各端也改进了纹理采样，减少球体边缘和国际日期变更线附近的闪烁。

## PC 版

![PC 深色离线地球，按航司颜色显示跨洲航线](docs/screenshot-map.png)

点击机场查看进出港记录，点击航线查看往返航班。侧栏打开时仍可拖动和缩放地图，点击侧栏外即可收起。

| 飞行日志 | 数据总结 |
| --- | --- |
| ![PC 飞行日志，按日期排列的航班和到达时间偏差](docs/screenshot-log.png) | ![PC 数据总结，展示总里程、年度航迹和国内外航段分布](docs/screenshot-stats.png) |

## iOS 版

| 离线地球 | 航线卡片 | 飞行日志 | 飞行总结 |
| :---: | :---: | :---: | :---: |
| ![iPhone 浅色离线地球](docs/screenshot-ios-map.png) | ![iPhone 深色地图上的京沪往返航班](docs/screenshot-ios-drawer.png) | ![iPhone 登机牌式飞行日志](docs/screenshot-ios-log.png) | ![iPhone 飞行里程、航线数量与年度趋势](docs/screenshot-ios-stats.png) |

iPad 和展开的 iPhone Duo 在宽窗口下与 Mac 共用地图和飞行统计。拖动侧栏把手可展开或收起列表，轻点登机牌可聚焦航班并重播航迹。窗口变窄时自动切换到单栏布局。

轻点航线打开半屏卡片，上滑展开。列表或详情滚到顶部后继续下拉，松手即可回到半屏。

> 中文截图来自 FlightLog v2.1.0。两端使用同一组虚构的 34 段航班，点击图片可查看大图。

## Android 版

支持 Android 10 及以上版本。轻点机场或航线查看相关航班，上滑面板展开详情。也可以切换到日志或按年查看飞行总结。备份和同步设置见 [Android 使用说明](android/README.md)。

## 界面语言

支持简体中文和英文，默认跟随系统，未匹配到支持的语言时使用英文。

- **Android** 在航迹设置中选择语言。
- **Windows、PC 浏览器和 macOS** 在「设置与数据 → 语言」选择跟随系统、简体中文或 English。选择保存在当前浏览器或应用中。
- **iPhone 和 iPad** 在航迹设置中轻点「语言」前往系统设置，选择应用语言。iOS 会记住选择。

语言偏好不参与跨设备同步。

## 功能

- **航线地图**：大圆航线 + 屏幕空间弧度；相同起降的重叠航线合并为一条线、按各航司航班数比例交替配色；每航司至多两个主题色，双色呈现为紧挨的平行双线；默认使用航迹地球 · 离线，也可切换至暗色航图 / 卫星影像 / 街道地图；在线平面地图在低缩放时航线在每个世界副本中重复绘制；触控板跟手 / 滚动两种平移方向可切换；悬停弹出 tiled 航班卡片（含机型简称与延误pill）。
- **飞行日志**：航班号 / 机场 / 城市 / 机型 / 机号搜索，航司 / 年份筛选，日期 / 时长 / 距离排序；计划与实际起降时刻分离记录，自动计算跨天与延误；座位、舱位、备注。
- **数据总结**：总里程 / 时长 / 航班数、航司与机型排行、机型档案树（波音 / 空客 → 系列 → 型号）、机场吞吐、年度趋势、准点率与延误分布。
- **航班查询**：默认飞常准 VariFlight MCP（覆盖一年前历史航班），额度耗尽自动回退 AeroDataBox（近一年）；返回计划 / 实际时刻、机型、机号、航站楼；未收录机场自动调用飞常准预填名称与经纬度；航司 logo 自动抓取缓存。
- **自定义收录**：未收录航司 / 机场可在表单内直接收录与事后编辑；航司主题色取色器实时生效。
- **跨设备同步**：以 GitHub **私有仓库**为后端，航班按 id + 更新时间合并、删除跨设备生效、字典字段整表合并、冲突自动重试；查询 Key 与 GitHub PAT **仅存本机**，绝不进入仓库。
- **跨端兼容**。iOS 使用 SwiftUI 和 UIKit，macOS 提供原生版，Windows 使用 Tauri 2，浏览器可配合本地服务运行。各端共用航班 JSON 格式和同步协议。
- **本机备份**。航班记录原子写入本机磁盘，自动轮换保留最近 40 份备份。iOS 支持在设置里恢复历史版本、导入和导出 JSON、导出 Excel 行程。

## iOS 操作与数据迁移

底栏切换地图、日志和总结。地图默认显示离线地球，支持拖动旋转、捏合缩放、双击放大。轻点机场或航线查看关联航班，长按展开后的航司标签可单独显示该航司。底图菜单还提供 MapKit 的暗色航图、卫星影像和街道地图。

日志按登机牌样式展示航程。详情页列出当地计划和实际时刻、跨日与延误，可直接定位到地图。总结页支持按年筛选和查看排名对应的航班。界面适配浅色、深色和系统“减弱动态效果”，iOS 26 起使用系统玻璃效果。

原生版沿用旧版沙盒中的 `Application Support/FlightLog/`。升级前建议导出 JSON，尤其是更换签名或应用标识时。新安装可通过“设置 → 导入、导出与备份”恢复。网页缓存中的外观偏好不会迁移，首次运行默认跟随系统。

## 下载与安装

见 [Releases](https://github.com/henry-ji/flightlog/releases/latest)。

| 平台 | 附件 | 说明 |
| --- | --- | --- |
| macOS 14+ Apple Silicon | [FlightLog-3.0.1-mac-arm64.dmg](https://github.com/henry-ji/flightlog/releases/download/v3.0.1/FlightLog-3.0.1-mac-arm64.dmg) / [FlightLog-3.0.1-mac-arm64.zip](https://github.com/henry-ji/flightlog/releases/download/v3.0.1/FlightLog-3.0.1-mac-arm64.zip) | 打开 DMG 或解压 ZIP，拖入 Applications |
| Windows 10/11 x64 | [FlightLog-3.0.1-windows-x64-setup.exe](https://github.com/henry-ji/flightlog/releases/download/v3.0.1/FlightLog-3.0.1-windows-x64-setup.exe) | Tauri NSIS 安装程序，未签名，需要 Microsoft Edge WebView2 |
| Android 10+ | [FlightLog-3.0.1-android.apk](https://github.com/henry-ji/flightlog/releases/download/v3.0.1/FlightLog-3.0.1-android.apk) | 下载已签名的 APK 安装。调试版用户请先导出 JSON 备份，再卸载调试版。 |
| iOS 17+ | [FlightLog-3.0.1-ios.ipa](https://github.com/henry-ji/flightlog/releases/download/v3.0.1/FlightLog-3.0.1-ios.ipa) | **未签名**，需自签后安装（见下） |
| PC 浏览器 | [FlightLog-3.0.1-pc-browser.zip](https://github.com/henry-ji/flightlog/releases/download/v3.0.1/FlightLog-3.0.1-pc-browser.zip) | 解压后用 Python 3 运行 `serve.py`，详见包内说明 |

Windows 客户端使用 Tauri 2、Rust 和 WebView2。运行 `npm.cmd run dist:windows` 生成 NSIS 安装包，详见 [Windows 构建与测试](windows/README.md)。旧版 v1.0.0 的 exe 为历史版本。

安装包均未做商业代码签名：macOS 首次打开若被 Gatekeeper 拦截，请右键 → 打开。

### iOS 安装

ipa 未签名（个人免费开发者账号的签名包仅对已注册设备有效，故不随 Release 分发）。任选其一：

1. **AltStore / Sideloadly**：电脑安装 AltServer 或 Sideloadly，用你自己的 Apple ID 对 ipa 重签名后安装到 iPhone（免费账号每 7 天需续签）。
2. **Xcode 源码构建**。使用 Xcode 26 或更高版本打开 `ios/FlightLog.xcodeproj`，在 Signing & Capabilities 选择 Team，连接 iPhone 或 iPad 运行。

## 浏览器模式（PC）

![PC 浅色离线地球与京沪航线侧栏，卡片显示时长、距离、机号和机型](docs/screenshot-drawer.png)

点击地图上的机场，右侧液态玻璃侧栏会列出该机场的进出港航班。点击航线可查看两地之间的往返航班。两种列表都按时间从新到旧排列，遵循地图航司筛选，独立于日志搜索。地图和日志共用同一套航班详情卡片。点击航班查看详情，按 Esc 返回原列表位置，再按一次关闭侧栏。离线地球和三种在线底图均支持这一操作。

```bash
python3 serve.py          # 仅绑定 127.0.0.1:8321
# 打开 http://127.0.0.1:8321
```

serve.py 提供静态页面与磁盘持久化 API（`/api/data`、`/api/settings`、`/api/local`），以及飞常准 / logo 抓取代理。Windows、macOS、Android 与 iOS 客户端均可独立运行。

## 跨设备同步配置

设置 → GitHub 跨设备同步：粘贴 `repo` 权限的 Personal Access Token → 连接 → 创建私有仓库（默认 `flightlog-data`）→ 启用自动同步。修改后 2.5 秒推送、启动时拉取合并、离线每 15 秒重试。每台设备各自填写飞常准 / AeroDataBox Key。

## 从源码构建

```bash
# 桌面端（依赖走 npmmirror 镜像可选）
npm ci
npm test
npm run test:ui           # 需要 Microsoft Edge
npm start                 # 启动浏览器版本地服务
./mac/package.sh          # 原生 macOS DMG + ZIP
./mac/build.sh            # 原生 macOS 应用
# Windows 上执行 npm.cmd run dist:windows

# 一键打包（mac dmg/zip + iOS 未签名 ipa，产物在 dist/）
./package.sh              # 按 package.json 当前版本
./package.sh 1.2.0        # 先 bump 版本号（同步 iOS 工程）再打包

# iOS
open ios/FlightLog.xcodeproj   # Xcode 26+，部署目标 iOS 17+
swift test --package-path ios # 在 Mac 上运行核心逻辑测试
node ios/Tools/catalog.cjs    # 仅在更新桌面端内置机场和航司后重新生成 Catalog.json
```

## 目录结构

```
index.html / styles.css      桌面端和浏览器界面
js/                          airports 数据库 / 数据与存储 / 统计 / GitHub 同步 / 应用逻辑
vendor/                      Leaflet 1.9.4 与航司 logo
mac/                         原生 macOS SwiftUI 界面
src-tauri/ / windows/        Windows Tauri 后端、桥接及界面
ios/FlightLog/               原生应用、导航、状态管理与打包资源
ios/FlightLog/Views/         SwiftUI 界面、Metal 地球、MapKit 航线与 Swift Charts 图表
ios/FlightLog/Core/          本机存储、统计、航线几何、查询、同步与 Excel 导出
ios/Tests/                   Swift Package 单元测试
ios/Tools/                   开发时生成离线地理数据和内置资料库
serve.py                     PC 浏览器模式本地服务
build/                       桌面端图标资源
docs/                        README 截图（演示数据）
```

## 隐私

- 航班记录默认保存在本机。离线地球在 iOS、macOS、Windows 与浏览器共用本地海陆纹理，不请求在线地图瓦片。切换在线地图、在线查询航班或机场、获取航司图标时，应用会向相应服务商请求地图数据或发送查询所需的日期、航班号或代码。
- 启用同步后，航班、自定义资料和共享偏好进入你指定的 GitHub 私有仓库。查询密钥和 GitHub 令牌不随航班导出或同步。iOS 将新保存的凭据写入本机钥匙串，旧版文件中的凭据会在重新保存对应设置时迁移。
- 无遥测、无账号体系。

## 致谢与第三方

- 桌面和网页的在线平面底图使用 [Leaflet](https://leafletjs.com/)（BSD-2-Clause），在线底图由 Esri 提供，数据署名见地图右下角。
- 各端离线地球的海陆轮廓来自 [Natural Earth 公共领域数据](https://www.naturalearthdata.com/about/terms-of-use/)。生成方式见 `ios/Tools/LandMask.swift`，输入为 [1:50m Land](https://github.com/nvkelso/natural-earth-vector/blob/master/geojson/ne_50m_land.geojson)。
- 航班数据：飞常准 VariFlight MCP、AeroDataBox（RapidAPI），按各自条款计费使用。
- `vendor/airlines/` 内航司 logo 抓取自 Kiwi CDN，商标与版权归各航空公司所有，仅用于个人日志展示。

## License

MIT（不含第三方资源与航司商标）。
