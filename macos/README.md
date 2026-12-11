# 星幕原生 macOS

独立 SwiftUI/AppKit 应用，最低 macOS 14。没有复用 iPad 导航，也不更改手机或电视项目。使用独立应用 ID，避免覆盖 iPad 兼容版及其数据。

本阶段验证：Jellyfin 登录、钥匙串保存会话、侧栏媒体库、继续观看读取、搜索、可缩放海报网格、详情、AVFoundation H.264/AAC 兼容播放入口。登录默认走 HTTPS；允许 HTTP 的开关仅用于用户自行指定的不加密局域网服务。请勿在公网上使用 HTTP。暂不提交播放进度。

AVFoundation 是验证桌面入口的临时实现，不视为现有星幕播放功能对齐。正式发布前在 macOS 验证 libmpv 渲染与合规打包，接上弹幕、字幕、音轨、倍速、播放进度、下一集，并以独立 Mac 安装包完成原签名与桌面实播验证。不能用构建成功替代实际启动或播放验证。

开发时运行 `swift test --package-path macos` 和 `swift build --package-path macos`。CI 不发布二进制，不使用个人签名。验证完成前保留现有兼容版。
