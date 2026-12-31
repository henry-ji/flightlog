# FlightLog 界面约定

所有新建和改动的界面组件默认使用液态玻璃（Liquid Glass），包括侧栏、弹窗、工具栏和内部的小卡片。优先复用项目的玻璃组件，保持文字和图标清晰，折射只作用于背景。

- PC 浏览器和 Windows Tauri 客户端 共用 `styles.css` 与 `js/liquid-glass.js`。浮层使用 `lg lg--thin` 或 `lg lg--thick`，动态侧栏卡片使用 `data-lg-lens` 接入折射。
- iOS 优先使用系统玻璃效果和 `Views/Design.swift` 中的样式，低版本使用原生材质。
- 保留高对比度、降低透明度及减弱动态效果的适配。遵循用户针对具体组件提出的例外要求。
