# FlightLog Native

使用 Xcode 26 或更新版本、Node.js 和 macOS 14+。在仓库根目录运行以下命令。

```sh
./mac/build.sh
open "dist/FlightLog Native.app"
./mac/test.sh
swift test --package-path ios
```

应用按当前 Mac 架构构建，仅作本机签名。使用 SwiftUI 浮动玻璃侧栏、AppKit 指针事件、Metal 离线地球和 MapKit 在线地图，与 iOS 共享 FlightStore 和 Core。运行 `./mac/package.sh` 生成原生 DMG 和 ZIP。

在线地图通过 MapKit 处理平移、缩放和坐标投影，使用 macOS 自带的 libcurl 请求 Esri World Street Map 和 World Imagery。切换至在线地图会向 Esri 发送当前地图区域的瓦片坐标。图片仅在内存中缓存。网络不可用时可切换到离线地球。

第一次运行会在原生版没有航班文件时尝试复制现有 flightlog.json。依次查找 ~/Documents/FlightLog/data、~/Library/Application Support/flightlog/data 和 ~/Library/Application Support/航迹/data。只复制通过校验的航班文件。原生版在 ~/Library/Application Support/FlightLog Native 下独立写入，不会持续读取旧版变更。同步需重新配置。测试时可通过 FLIGHTLOG_DATA_DIR 指定单独的数据目录，设置后跳过首次复制。

单击侧栏顶部把手或向下拖动可收起面板。向上拖动或点击搜索框重新展开，列表保留滚动位置。在侧栏搜索或按年份、航空公司筛选。点航线查看往返航班，点机场查看进出港。点登机牌聚焦航班，点航线或重播按钮时，按当前筛选结果的航班时间依次显示柔光，每段航班按实际方向移动一次。点登机牌只播放该航班，按 Esc 清除选择。拖动或双指滑动旋转地球，滚轮或捏合缩放。按 ⇧⌘N 录入航班，⌘I 查看筛选结果的统计，⌘, 打开设置。切换语言后重新启动应用。

可用 ./mac/test.sh data/flightlog.json 额外检查本地航班和删除记录往返解码。此检查只读取指定文件，测试内容不会上传。
