# Cadence 的运行方式

主窗口由 SwiftUI 和 AppKit 承载。macOS 负责窗口形状、缩放和全屏。主题控制图标栏、强调色、封面圆角和间距，明暗模式独立保存在应用偏好中。横向推荐区按可见列数更新布局，资源尺寸保持稳定。封面通过 ImageIO 在主线程外缩小，同一地址和尺寸的请求合并，解码缓存按内存成本淘汰。

浏览层通过 URLSession 请求 YouTube Music 的网页目录。解析器只读取已知的栏目、曲目、专辑和歌单结构。匿名访客标识和续页标识一起保存在内存中。离开页面时取消未完成的翻页请求。已加载页面进入有容量上限的缓存。

账号窗口使用 WebKit 的独立网站数据存储。Google 登录后，只在 YouTube Music 的资料库页面读取可见歌单的链接、标题和封面地址。应用不导出网站凭据。退出时清除此应用的网站数据，保留本地收藏和历史。公开目录请求和播放器不携带网页登录状态。

播放层使用 AVPlayer。队列按出现位置标识曲目，保留重复项。切歌时旧请求、观察者和完成通知失效，避免旧歌曲覆盖新选择。计时状态单独更新，系统媒体键通过 MediaPlayer 接入。历史从播放器进入播放状态时开始记录。

## 参考

界面与交互参考 [Metrolist](https://github.com/MetrolistGroup/Metrolist)。目录和媒体请求参考 [InnerTubeX 的客户端定义](https://github.com/MetrolistGroup/innertubex/blob/96a4731632ef132eee52c8bdfd028c2dd62e194a/src/commonMain/kotlin/com/metrolist/innertubex/models/YouTubeClient.kt)。这些非公开接口可能随服务端变化。

## 验证

```sh
swift test -Xswiftc -warnings-as-errors
./scripts/build.sh
codesign --verify --strict dist/Cadence.app
```

解析测试使用从公开目录响应缩减的样本。网络、账号和系统媒体键需要单独验证。评估布局时固定窗口、目录和构建配置，分别记录调整窗口尺寸的耗时和网络请求时间。离屏布局时间不能直接换算为屏幕帧率。
