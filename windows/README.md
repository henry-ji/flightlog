# FlightLog Windows

Windows 10/11，WebView2，Node.js 22+，Rust stable MSVC，Visual Studio Build Tools 的 C++ 桌面工作负载及 Windows SDK。在仓库根目录运行以下命令。首次构建需要联网获取 Tauri CLI、Rust 依赖和 NSIS。

| 命令 | 用途 |
| --- | --- |
| `npm.cmd run test:windows` | 准备前端资源，运行资源、桥接和筛选测试 |
| `node windows/preview.cjs` | 用三条模拟记录在本机浏览器检查界面。标题显示 PASS 表示自测通过，Ctrl+C 退出 |
| `cargo test --manifest-path src-tauri/Cargo.toml` | 准备资源后测试文件读写、校验和备份轮换 |
| `npm.cmd run windows:dev` | 启动 Tauri 调试版。前端变化后重新运行 |
| `npm.cmd run dist:windows` | 创建程序及中英文 NSIS 安装包 |

安装包位于 `src-tauri/target/release/bundle/nsis/`。使用 GitHub Actions 时可手动运行 FlightLog Windows 工作流。构建产物未签名。

系统盘空间不足时，可在当前 PowerShell 会话中将 `$env:CARGO_TARGET_DIR` 设置到其他分区，安装包随之移到该目录的 `release/bundle/nsis/` 下。使用 GNU 工具链时，需在同一会话中把 x64 Rust GNU 及 MinGW-w64 的 bin 目录放到 PATH 前端。先运行 `rustc -vV` 确认 host 为 `x86_64-pc-windows-gnu`，再用 `where.exe dlltool` 和 `where.exe windres` 确认两项工具均可用。

## 本机数据

默认目录为 `%LOCALAPPDATA%\com.henryji.flightlog\data`，可用环境变量 `FLIGHTLOG_DATA_DIR` 覆盖文件目录。WebView2 的缓存和设备偏好独立于此变量。隔离测试可同时将 `WEBVIEW2_USER_DATA_FOLDER` 指向空的测试目录，或使用浏览器模拟预览。首次使用请从设置导入旧版 JSON，或重新配置 GitHub 同步。导入会在确认后替换当前记录。

- `flightlog.json` 保持现有记录 ID、时间戳、删除标记和自定义字典格式。内容变动时保留最近 40 份旧副本。
- `settings.json` 和 `local.json` 可能包含查询密钥、GitHub 令牌，沿用现有本地明文格式。请勿分享这些文件、WebView2 配置目录或整个数据目录。
- 打包只复制前端文件和地球纹理。不要把数据放在 js 或 vendor 目录。

地图左侧可搜索、按年份或航司筛选，点把手或上下拖动收放面板。点登机牌聚焦单段，点击票底或按回车进入详情，点航线查看往返，点机场查看相关航班，点 ↻ 按时间播放当前筛选结果。Ctrl+F 搜索，Ctrl+Shift+N 新建，Ctrl+I 统计，Ctrl+, 设置，Esc 退出详情或停止回放。开启减少动态效果时关闭光点回放。

## 首次启动与磁盘空间

Windows 原生安装包未签名，需要 Microsoft Edge WebView2 Runtime。请在系统盘及安装盘保留充足空间。若系统盘空间严重不足，WebView2 可能无法建立用户配置并出现空白窗口。可先退出应用、清理足够磁盘空间，或在 PowerShell 当前进程为该程序指定其他有空间的持久缓存路径，例如：

```powershell
$env:WEBVIEW2_USER_DATA_FOLDER = "D:\FlightLog-WebView2"
Start-Process -FilePath "C:\Path\To\flightlog.exe"
```

请替换为本机实际存在、可写的路径。该变量仅指定浏览器缓存，不移动航班数据，不要求修改全局系统设置。不要同时以多个实例写入同一数据目录。
