# 航迹 FlightLog

个人飞行日志桌面 / 移动客户端：把每一段航程记成人生航线上的一枚坐标。

航线地图 · 飞行日志 · 数据总结 · 跨设备同步 · 全本地数据

![航线地图](docs/screenshot-map.png)

| 飞行日志 | 数据总结 |
| --- | --- |
| ![飞行日志](docs/screenshot-log.png) | ![数据总结](docs/screenshot-stats.png) |

> 截图为演示数据。

## 功能

- **航线地图**：大圆航线 + 屏幕空间弧度；相同起降的重叠航线合并为一条线、按各航司航班数比例交替配色；每航司至多两个主题色，双色呈现为紧挨的平行双线；暗色航图 / 卫星影像 / 街道地图三种底图；低缩放时航线在每个世界副本中重复绘制；触控板跟手 / 滚动两种平移方向可切换；悬停弹出 tiled 航班卡片（含机型简称与延误pill）。
- **飞行日志**：航班号 / 机场 / 城市 / 机型 / 机号搜索，航司 / 年份筛选，日期 / 时长 / 距离排序；计划与实际起降时刻分离记录，自动计算跨天与延误；座位、舱位、备注。
- **数据总结**：总里程 / 时长 / 航班数、航司与机型排行、机型档案树（波音 / 空客 → 系列 → 型号）、机场吞吐、年度趋势、准点率与延误分布。
- **航班查询**：默认飞常准 VariFlight MCP（覆盖一年前历史航班），额度耗尽自动回退 AeroDataBox（近一年）；返回计划 / 实际时刻、机型、机号、航站楼；未收录机场自动调用飞常准预填名称与经纬度；航司 logo 自动抓取缓存。
- **自定义收录**：未收录航司 / 机场可在表单内直接收录与事后编辑；航司主题色取色器实时生效。
- **跨设备同步**：以 GitHub **私有仓库**为后端，航班按 id + 更新时间合并、删除跨设备生效、字典字段整表合并、冲突自动重试；查询 Key 与 GitHub PAT **仅存本机**，绝不进入仓库。
- **多端同源代码**：macOS / Windows 为 Electron 壳，iOS 为原生 Swift + WKWebView 壳，PC 亦可直接浏览器 + 本地服务运行；网页层只有一份。
- **数据可靠落盘**：所有记录原子写入本机磁盘文件并自动轮换备份（保留 40 份），浏览器 / WebView 缓存仅作离线镜像。

## 下载与安装（v1.0.0）

见 [Releases](../../releases/latest)。

| 平台 | 附件 | 说明 |
| --- | --- | --- |
| Windows 10+ x64 | `FlightLog-1.0.0-win-x64.exe` | NSIS 安装包，可选安装目录；无菜单栏 |
| macOS 10.15+ Apple Silicon | `FlightLog-1.0.0-mac-arm64.dmg` / `.zip` | dmg 拖入 Applications；zip 解压即用 |
| iOS 16+ | `FlightLog-1.0.0-ios.ipa` | **未签名**，需自签后安装（见下） |

安装包均未做商业代码签名：macOS 首次打开若被 Gatekeeper 拦截，请右键 → 打开；Windows 若出现 SmartScreen 提示，选择「仍要运行」。

### iOS 安装

ipa 未签名（个人免费开发者账号的签名包仅对已注册设备有效，故不随 Release 分发）。任选其一：

1. **AltStore / Sideloadly**：电脑安装 AltServer 或 Sideloadly，用你自己的 Apple ID 对 ipa 重签名后安装到 iPhone（免费账号每 7 天需续签）。
2. **Xcode 源码构建**：克隆本仓库 → 打开 `ios/FlightLog.xcodeproj` → Signing & Capabilities 选择你的 Team → 连接 iPhone 运行。网页资源直接引用仓库根目录，无需拷贝。

## 浏览器模式（PC）

```bash
python3 serve.py          # 仅绑定 127.0.0.1:8321
# 打开 http://127.0.0.1:8321
```

serve.py 提供静态页面与磁盘持久化 API（`/api/data`、`/api/settings`、`/api/local`），以及飞常准 / logo 抓取代理。Electron 与 iOS 壳不依赖它。

## 跨设备同步配置

设置 → GitHub 跨设备同步：粘贴 `repo` 权限的 Personal Access Token → 连接 → 创建私有仓库（默认 `flightlog-data`）→ 启用自动同步。修改后 2.5 秒推送、启动时拉取合并、离线每 15 秒重试。每台设备各自填写飞常准 / AeroDataBox Key。

## 从源码构建

```bash
# 桌面端（依赖走 npmmirror 镜像可选）
npm install
npm start                 # 开发运行
npm run dist:mac          # macOS dmg + zip (arm64)
npm run dist:win          # Windows nsis (x64)

# iOS
open ios/FlightLog.xcodeproj   # Xcode 15+，选择 Team 后运行
```

## 目录结构

```
index.html / styles.css      网页层（唯一一份前端）
js/                          airports 数据库 / 数据与存储 / 统计 / GitHub 同步 / 应用逻辑
vendor/                      Leaflet 1.9.4 与航司 logo
electron/                    Electron 主进程与 preload（磁盘桥 + 白名单代理）
ios/                         Swift + WKWebView 壳工程
serve.py                     PC 浏览器模式本地服务
build/                       桌面端图标资源
docs/                        README 截图（演示数据）
```

## 隐私

- 航班数据只写本机磁盘（Electron / iOS 为 App 沙盒目录，浏览器模式为 `data/flightlog.json`），不上传任何第三方服务器。
- 启用同步时仅航班与偏好进入你自己的 GitHub 私有仓库；API Key 与 PAT 永不进入仓库或导出文件。
- 无遥测、无账号体系。

## 致谢与第三方

- [Leaflet](https://leafletjs.com/)（BSD-2-Clause）；底图 © OpenStreetMap contributors / CARTO。
- 航班数据：飞常准 VariFlight MCP、AeroDataBox（RapidAPI），按各自条款计费使用。
- `vendor/airlines/` 内航司 logo 抓取自 Kiwi CDN，商标与版权归各航空公司所有，仅用于个人日志展示。

## License

MIT（不含第三方资源与航司商标）。