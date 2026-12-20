# AGENTS.md —— 给接手 AI 的交接说明

这个仓库放两个互不相干的项目。先读本文件，再动手。改哪个项目只动哪个文件夹，不要跨项目引用代码。

## 仓库结构

```
.
├── README.md                 双项目总说明（给人看）
├── AGENTS.md                 本文件（给 AI 看）
├── workbuddy/                项目一：WorkBuddy 反代插件（iOS）
├── dd-remote/                项目二：DD远程静默改版（安卓被控端）
└── .github/workflows/
    ├── workbuddy.yml         项目一的云端编译（只在 workbuddy/ 改动时触发）
    └── dd-remote-host.yml    项目二的云端编译（只在 dd-remote/ 改动时触发）
```

仓库名 `wb2api-ios` 是历史遗留（原为项目一专用仓），改名需仓库管理权限，现有令牌没有，不要试图改名。

## 项目一：workbuddy/

- 用途：把 WorkBuddy 账号反代成 OpenAI 兼容接口的 iOS 插件（dylib 注入 OpenMinis），含 Go 面板与独立 App 版（`app/`，Swift + Go c-archive，BundleID `com.wb2api.app`，监听 0.0.0.0:7863）。
- 技术栈：Go（`cmd/`、`internal/`、`go.mod`）、Objective-C tweak（`tweak/`）、Swift（`app/Sources/`）。
- 原仓库根目录全部内容原样迁入此文件夹（含 `carchive`、`wb2api-ios.dylib` 等预编译产物，不要删）。
- 说明文件：`workbuddy/README.md`、`workbuddy/README-iOS.md`、`workbuddy/AGENTS.md`（项目一自己的交接说明，以它为准）。
- 编译：`.github/workflows/workbuddy.yml`，jobs 为 gateway（ubuntu，go vet/test + C API 冒烟）与 ipa（macos-26，XcodeGen + xcodebuild 出未签名 IPA）；run 步骤默认工作目录已设为 `workbuddy`，`go-version-file` 指向 `workbuddy/go.mod`。push 触发路径 `workbuddy/**`，也可手动触发。

## 项目二：dd-remote/

- 用途：开源项目 DD-Remote（ybblab，Apache-2.0）v0.3.2 的静默改版，安卓被控端，为 iQOO 13（OriginOS 6/7）适配。手机建独立虚拟屏跑白名单 App，控制端（官方 Mac/iPhone 等）远程操作，实体屏可同时正常使用。
- 技术栈：Kotlin/Compose 被控端（`host/android/`）、Go tsnet 助手（`host/android/tsnet/`）、C++ 引擎、控制端源码（`controller/`，本改版未改协议，官方控制端照常可用）。
- 目录地图：`host/android/app/src/main/java/com/ybblab/ddremote/` 被控端主代码；`engine/` 虚拟屏引擎；`ui/` 设置界面；`update/` 应用内更新；`scripts/build-tsnet.sh` 编 tsnet 助手；`VERSION` 当前 `0.3.2-silent`，versionCode 9。
- 改版说明与安装步骤：`dd-remote/SILENT-EDITION.md`（与本文件互相引用，改动细节以它为准）。

### 相对官方 v0.3.2 的改动及原因（15 个文件）

1. **取消访问密码**（`AccessLock.kt`、`RemoteHttpServer.kt`、`RemoteService.kt`、`MainActivity.kt`、`ui/PasswordScreen.kt`）：机主只接受首次配对码。配对后凭配对令牌（尾网路线另需同 Tailscale 账号）直接进；`/api/lock` 返回 `required:false`，官方控制端自动跳过锁屏页，协议未改。撤销访问 = 在设备列表移除设备。
2. **全程静默**（`NotificationGate.kt`、`SecurityAlerts.kt`、`RemoteService.kt`、字符串资源）：机主前台打游戏/刷抖音不能被弹窗打扰。四通知频道全为最低重要性、无声无震无角标、锁屏保密；`NotificationGate.ready()` 恒真，关通知/撤权限不停远程；连接/断开/安全/相机麦克风提醒一律不发，只留本地加密日志；前台服务常驻通知只剩固定文字「系统通知栏」，无连接者、无按钮、锁屏不显示、划掉不回来。关通知权限时该通知不进通知栏（安卓规则，OriginOS 真机待实测）。例外：首次无线调试配对输码通知只在配对过程出现，未改。相机/麦克风绿点是安卓系统强制，改不掉。
3. **关闭应用内更新**（`update/HostUpdates.kt`）：防止被官方新版覆盖回带密码带弹窗的版本。检查恒返回已最新、不联网，下载恒失败。
4. **OriginOS 6/7 适配引导**（`ui/SetupFlow.kt`、字符串资源）：向导页给出 iQOO 菜单路径——通知全静默（悬浮/锁屏关、可整关）、自启动、允许后台高耗电、多任务卡片加锁、后台弹出界面、重启后恢复无线调试。音频核查：`engine/AudioStreamer.java` 只抓虚拟屏播放传控制端、本应用不申请音频焦点，未改代码；虚拟屏 App 自己抢焦点仍可能压低前台声音，未做强制静音。

### 编译与签名

- 云端：`.github/workflows/dd-remote-host.yml`，ubuntu + JDK 17 + Android SDK 35 + NDK 28.2.13676358 + CMake 3.22.1 + Go（版本取 `dd-remote/host/android/tsnet/go.mod`）；先 `scripts/build-tsnet.sh` 再 `host/android/gradlew :app:assembleRelease`；产物 artifact `dd-remote-host-apk`，文件名为 `DD-Remote-Host-<VERSION>-android.apk`。
- 签名：优先仓库 secrets `DD_KEYSTORE_BASE64`/`DD_KEYSTORE_PASSWORD`/`DD_KEY_ALIAS`/`DD_KEY_PASSWORD` 固定 keystore；未配置则 workflow 临时生成，签名每次变、装新版须先卸载旧版。要长期可覆盖升级，先配固定 secrets。
- 改版签名与官方不同：装前必须卸载官方版，配对与设置重做一次。
- 本地编译需自备 JDK17/Android SDK/NDK/Go；无工具链时走云端。

## 已知坑与待真机实测（未验证，不要当已验证）

- 关通知权限后通知栏是否真不出现那一条（OriginOS 6 与 7 分别测）、锁屏是否完全无痕。
- OriginOS 6/7 保活：自启动+高耗电+卡片加锁后锁屏长时间是否掉线；重启后无线调试恢复流程。
- 前台打游戏/刷抖音零弹窗零震动、虚拟屏音频是否压前台、输入法切换是否闪。
- 官方控制端配对后是否真直进不问密码。
- 通知频道重要性在已装旧版的手机上不会被代码降级（安卓规则）；本改版需卸载官方版全新安装，频道才会按最低重要性创建。
- 同一个 App 在虚拟屏与实体屏是同一份数据，单实例 App 可能互相拉起，这是 DD 本身的限制。

## 令牌与权限

- 维护令牌只限本仓库，权限为 Contents / Workflows / Actions 读写；令牌值不进仓库、不进聊天、不进日志。推送时用环境变量 + credential helper 临时认证，不要把令牌写进 remote 地址。
- 密钥、令牌不进仓库；编译签名走 GitHub secrets。
