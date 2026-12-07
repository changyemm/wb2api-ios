# WB2API 独立 App 设计构思

本轮从 `standalone-app` 的 `65fafd7` 续做。已有 IPA 在用户手机上通过静音音频、本机对话和局域网导入验证。此次验收对象是修订后的包。工作在独立 App 工作区进行，保留数据目录、Bundle ID 和 C ABI，以便覆盖安装后继续使用原有账号和密钥。

## 进程与文件

```text
本机 OpenMinis ───┐
局域网客户端 ────┼── TCP 0.0.0.0:7863 ── Go 网关 / 面板 API ── 账号池
App 内 WKWebView ─┘                          │
       │ 本机面板专用 WKContentWorld          └── Library/WBPanel/config.json → scheduler
       └── BackgroundKeepAliveManager → UserDefaults、AVKit、BackgroundTasks
```

| 文件 | 职责与检查重点 |
| --- | --- |
| app/Sources/AppDelegate.swift | 启动时注册后台任务并启动网关。Scene 建立窗口、挂载面板，将前后台事件送给保活管理器。 |
| app/Sources/Gateway.swift | 在串行队列向 WBStart 传入沙盒的 Library/WBPanel，检测监听结果、端口冲突、重试和退出。WBJSON、WBAPIKey 等返回值由 WBFree 释放。 |
| app/Sources/PanelViewController.swift | 用 UIKit 承载复用的 Go 面板。沿用 tweak/ui.m 的本机 URL、密钥注入与 WebContent 终止后的恢复逻辑，用来源、主框架与 WebView 实例校验原生桥接消息。 |
| app/Sources/BackgroundKeepAlive.swift | 管理四项用户偏好，首次只有 audio 为真。把用户切换、网关就绪与系统状态传给执行器，向面板分别回显用户选择和当前状态。 |
| app/Sources/MediaKeepAlive.swift | 管理共享的播放会话、无声 WAV 播放器、动态帧和 PiP 控制器。 |
| app/Sources/ScheduledKeepAlive.swift | 注册、提交、取消和结束后台刷新和持续处理窗口，汇报排队、运行、失败及完成结果。 |
| app/Resources/PanelSettings.js | 在 App 内嵌面板的设置区显示四项原生开关，通过隔离的 WK 消息桥读写。 |
| cmd/carchive、internal/scheduler、internal/panel | 复用服务和桌面面板，补齐手机端排程默认值、回显、验证、落盘与运行态更新。 |
| app/project.yml、app/Info.plist、app/WB2API-Bridging-Header.h | XcodeGen 工程、后台标识和 C 函数声明。 |
| .github/workflows/build.yml、app/ci/smoke.py | 编译、无账号冒烟、产物校验及未签名 IPA 打包。README-APP.md 和自检记录随源码交接。 |

## 后台保活

| 手段 | 默认 | 打开和关闭时的实际动作 |
| --- | --- | --- |
| 静音音频 | 开 | 保留已实测的 AVAudioSession playback / mixWithOthers 和单声道无声 WAV 循环。关闭时停止播放器。PiP 与音频共用会话，最后一个使用者退出后释放。 |
| 画中画 | 关 | 将可见的 AVSampleBufferDisplayLayer 放在已连接窗口内，提交带 host-clock 时间戳的动态时钟首帧，随后每秒一帧。观察系统可启动状态，显式打开时请求起窗，恢复偏好时准备内嵌视频。启用系统从内嵌播放切入 PiP，处理返回面板、用户关闭、中断和需要 flush 的渲染层。关闭时使观察、计时器和过期回调失效。 |
| 后台刷新 | 关 | 开启后登记 BGAppRefreshTaskRequest。音频中断时请求提前刷新，并尝试申请一个很短的 UIKit 执行窗口。关闭时取消待处理请求、停止当次检查、归还窗口。 |
| 持续处理 | 关 | iOS 26+ 在用户前台操作时提交 BGContinuedProcessingTaskRequest，监测本机网关并报告实际进度。恢复偏好后等待下一次用户操作。系统拒绝、到期、取消或版本不支持时显示原因。 |

PiP 运行以 AVKit 的 didStart 为准。返回内嵌播放后允许下次切后台再次起窗，用户关闭浮窗后停止喂帧。快速开关、在首帧提交后立即回桌面、暂停再恢复，以及仅开启 PiP 的情况需单独验证。WorkBuddyLocal 报告中的动态帧是实现参考。Apple 定义的直播时间范围使用正无穷时长。[Apple 自定义播放器画中画](https://developer.apple.com/documentation/avkit/adopting-picture-in-picture-in-a-custom-player)

## 定时任务

沿用上游设置页的字段名和前端保存流程。本机和局域网通过同一组经鉴权的配置 GET/POST 读写。手机新配置显式写入七个 false，对已有配置按字段合并并保留其他设置。余额刷新初始每五分钟一次，额度窗口探针继续按已有逻辑启动。配置校验和落盘成功后，持锁更新有效配置，调用 Scheduler.Reconfigure 重新计算小时排程。补领清扫需要能从休眠状态唤醒的循环，首次安装时传零会直接返回是现实现的缺口。

普通签到、已有宠物的旅行、Token 续期、服务端已达标的补领均可复用现有执行器。审查中发现上游部分活跃和成长执行器会上报未发生的动作，旅行首次领养也会触发这种上报。已向用户确认活跃、网页活跃、成长三项的交付口径，可选实现为核对真实记录和处理服务端确认的进度。面板应说明实际行为，并对无法执行的选项给出可见反馈。

## 链接、构建与核验

1. Actions 的 Linux 任务做 Go vet、测试、构建 c-shared 测试库。在独立临时数据目录验证 C 导出、HTTP 鉴权、配置默认值及重启保存。
2. macOS runner 使用 iPhoneOS SDK 的 clang 包装器，设置 arm64 和 iOS 16 最低目标。以 GOOS=ios、CGO_ENABLED=1、buildmode=c-archive 生成 app/Generated/libwb2api.a 与同名头文件。
3. XcodeGen 根据 project.yml 生成工程；桥接头引入生成头，链接器用 -force_load 将归档链接进 WB2API。xcodebuild 关闭签名。Info.plist 声明 audio、fetch、局域网用途以及与 Bundle ID 对应的后台任务标识。
4. 检查 Mach-O 的 iOS 平台和 arm64、包内 JS、plist、签名和描述文件后，打包 Payload/WB2API.app 成 WB2API-unsigned.ipa。分支提交用于验证，正式发布从上海时间标签取号。
5. 本地只做源码检查与语法解析。自检记录需分别注明已执行的命令、CI 的提交/产物、旧版真机基线和需要在新版手机上复测的步骤，交由主会话独立复核。

## 设计复核与风险

- Apple 将音频后台模式定义为播放场景。当前可核实的官方资料没有承诺 iOS 27.0.1 的静音循环能让网关无限期驻留。沿用用户已测配置，继续观察中断、锁屏和耗电；系统决定后台刷新与持续处理的窗口。[Apple 后台执行模式](https://developer.apple.com/documentation/xcode/configuring-background-execution-modes) · [Apple 持续处理任务](https://developer.apple.com/documentation/backgroundtasks/performing-long-running-tasks-on-ios-and-ipados)
- 手机重签可能改动 Bundle ID，导致数据容器、覆盖安装和后台标识失配。默认沿用 com.wb2api.app。
- 当前只有「画中画有问题」的实测描述，必须将可定位的生命周期问题与设备上的最终结果分别记录。音频、导入和聊天使用旧版实测作为回归基线。
- 运行中提交到上游的请求可能先行完成。热更新需保证后续调度读取新值，非法值、失败保存、重复修改和重启都有一致的配置。
