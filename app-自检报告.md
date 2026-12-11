# WB2API 独立 App 第 4 轮自检报告

2026-12-12，`standalone-app`。审查范围为 `6a757ce` 的全部文件、`2f3da23` 的 PiP 补丁，以及它们通往面板、C 导出层和调度器的调用路径。

**结论**：能从代码确定的一条 PiP 失败路径是，恢复「画中画已开」偏好后，内嵌视频会在前台等待 15 秒，随后自行报错并被销毁。本轮修了这条路径，也修了手机配置表单误提交和关闭任务后仍可能派发旧排程的问题。Go 构建、vet、Swift 语法和定向回归已通过。本轮尚无 iOS 编译或真机运行结果。

## 逐文件检查

| 第 3 轮文件 | 原有改动与本轮检查 | 发现与处理 |
| --- | --- | --- |
| `app-设计构思.md` | 逐项对照设计中的 PiP、七个任务开关、配置持久化和 CI 验收。 | 原文是设计目标。第 3 轮实际缺内嵌自动转场、返回内嵌播放分支、配置重启冒烟。本轮补齐代码和检查。 |
| `cmd/carchive/schedule.go` | 检查默认值、旧配置补全、固定字段迁移、类型和范围校验，再沿 `apply` 追到调度器。 | 缺字段和显式 false 能正确区分，三项固定值的启动迁移与在线拒绝逻辑成立。本轮加真实文件读写测试，详见下节。 |
| `cmd/carchive/main.go` | 从启动配置、GET/POST 的共用锁，追到校验、写盘、密钥回滚、热应用和停机。复核监听常量及面板、聊天 handler 的装配。 | 原先排程能读带 BOM 的文件、遇损坏能读备份，功能开关和启动黑名单却直接读原文件。已让二者共用 safefile 读出的启动配置，并把服务取消信号接到清扫执行体。 |
| `app/Sources/BackgroundKeepAlive.swift` | 核对首次偏好、网关由未就绪到就绪、用户点开关、前后台通知和偏好状态回显。 | 网关就绪恢复偏好与前台点击正确传入不同的启动意图。故障在下游对这两个意图采用同一超时处理。首次安装仍仅开启静音音频。 |
| `app/Sources/MediaKeepAlive.swift` | 从宿主窗口、音频会话、首帧、AVKit 就绪检查一路读到暂停、恢复、停止回调和释放。 | 修复偏好恢复超时、内嵌转场、还原与关闭混用，补了渲染层要求 flush 的恢复处理。设备级判定见 PiP 一节。 |
| `internal/panel/config.go` | GET 返回有效配置和 `mobile_schedule`，POST 转交对应的保存闭包。 | 服务端标记正确，缺口在消费标记的前端。配置拒绝会返回 400。 |
| `internal/panel/panel.go` | 检查手机模式注入、面板鉴权以及 Cockpit 的 POST 路由注册。 | 手机专用模式由 C 入口显式设置。导入端点仍为 `/panel/api/import/cockpit`，面板共用原鉴权入口。 |
| `internal/panel/index.html` | 核对七个开关、时点输入、固定字段与手机提示。 | 原提示把已实现的核对和成长任务写成「暂不可用」，部分有效时点却标为桌面专用。已修正文案、标签和时点可见性。 |
| `internal/panel/taskjobs.go` | 跟踪新账号、每日作业、恢复作业、手动作业，以及取出排队后最新凭据的分支。 | 手机自动作业按服务端任务进度处理。排队期间凭据可能已换成不支持成长的账号类型，执行前现已复核该条件。停机中的进度核对会记为中断，可按原恢复规则处理。 |
| `internal/panel/tasksweep.go` | 检查账号门控、共用账号锁、两份列表、同码去重、部分错误返回。 | 原本即使网关开始停机，进行中的一轮仍会继续处理后续账号。手机入口现在传入 context，在账号和上游操作之间检查取消；已有无参入口仍可调用。 |
| `internal/scheduler/mobile_activity.go` | 检查两个开关独立、逐账号读取开关、禁用与账号类型过滤、请求内容。 | 连登读取服务端天数，国际版网页读取会话列表首页。日志里的条数仅代表首页，不能作为当日已活跃的证明。 |
| `internal/scheduler/scheduler.go` | 检查仅开网页核对时的选槽、重排通知、启动补跑和迟到宽限。 | 开关条件正确；原循环可能在宽限结束后仍派发已关闭的任务。现有新配置通知时重新核对时点和任务族，并加了启动宽限内关闭的回归测试。 |
| `internal/scheduler/sweep.go` | 沿零间隔、启用、改间隔、定时器到期、取消路径检查原子间隔和缓冲通知。 | 等待环本身成立，零间隔不会启动定时器，相同间隔不会重置截止时间。补了可控时钟回归并重复运行 20 次；本轮修复位于实际执行清扫的面板层。 |
| `internal/scheduler/travel.go` | 核对普通巡检和按账号执行共用的 `travelOne`。 | 手机查询不到宠物即返回，已有宠物沿用原巡检动作。没有真账号旅行实测。 |
| `.github/workflows/build.yml` | 读 Linux vet、测试、C 接口冒烟，macOS 的 iOS arm64 归档、链接、plist/符号和 IPA 校验，以及标签发布条件。 | 工作流已调用冒烟脚本，原脚本仅覆盖密钥和网关等基础路径。本轮在同一脚本增加配置保存、拒绝非法值、旧配置迁移和重启读回。 |
| `.gitignore` | 对照通配的 Markdown 忽略规则和两份交付物的实际文件名。 | 原规则已放行 README，但只放行「自检记录」。本轮补上「自检报告」。 |
| 根目录 `carchive` | 用 `file` 核对已跟踪二进制，用 Git blob 核对本地构建前后的原件。 | 它是 macOS arm64 可执行文件，CI 另从源码构建 iOS 归档。本机按要求构建后已恢复原件，没有把本机产物混进改动。 |

另外读了 `SceneDelegate`、`Gateway.swift`、`PanelViewController.swift` 和 `PanelSettings.js`，核实「配置 → 后台保活」从 WKWebView 主框架的用户操作进入原生管理器。核对 `ScheduledKeepAlive.swift`、`project.yml` 和 `Info.plist` 以确认系统版本、后台模式及重签说明。操作步骤已写入 [README-APP.md](README-APP.md)。

## 配置合并与清扫唤醒

- **首次安装与覆盖升级**。默认七个任务开关均写成 false。已有对象按键补缺，其他段、未知键、显式布尔值和合法的零点时段均保留。读取使用 `json.Number`。测试用大于 JavaScript 安全整数上限的未知字段验证了 Go 端的精确保留。升级只修复固定的余额刷新、五分钟间隔、额度窗口探针三项。
- **保存失败**。在线修改先合并再校验。测试覆盖三项固定值冲突、开关 null、小时项 null 和分钟数溢出。另用无法写入的备份路径模拟「密钥文件已写、配置文件写失败」，检查配置原文、密钥文件、运行态密钥及成长开关均回到原值。
- **面板保存**。实际回填和组包都在 `internal/panel/app.js`。旧 JS 未消费手机标记，并会把未修改的复选框连同本页其他字段一起发出。现在固定参数只读，手机表单只发有改动的字段，包括从 true 改为 false。本机 Node 表单测试执行了回填和采集，并断言提交体只含所改的一个开关。
- **休眠与取消**。`StartTaskSweep(ctx, 0)` 等待 `rearmSweep` 或取消。启用后从通知起算完整间隔，改间隔时丢弃旧定时器，重新暂停不会补打一轮。间隔与通知分开存储，合并多次通知后仍读取最新值。测试在模拟时间中经历一小时休眠、启用、重复同值、延长、暂停、再启用，最后在休眠中取消并等待 done 关闭。另一个内存 HTTP 测试在首个列表请求中取消，观察到仅一个请求和一个账号进入处理。

## 画中画根因判断与真机验收

**最明确的故障路径**发生在上次已打开 PiP、这次冷启动的场景。第 3 轮正确区分了用户点击和系统恢复，但 `begin` 总会设置 15 秒截止时间。恢复路径没有手动起窗意图，也未设置 AVKit 的内嵌自动起窗属性。只要在前台停留到截止时间，`tick` 就会报启动失败、移除预览，管理器还会阻止后续自动重建。另一处问题是所有系统停止回调都按关窗收尾，包括系统要求恢复内嵌播放器的路径。这两处都能解释部分「画中画有问题」的表现。原真机反馈没有操作顺序和 AVKit 错误信息，无法据此认定当时命中的具体分支。

本轮将 15 秒超时限定在用户显式发起的前台起窗请求。恢复偏好时保留内嵌帧源；系统转场由 AVKit 处理。收到 didStart 才报告「运行中」。AVKit 要求还原界面且窗口仍挂载时，返回面板继续内嵌播放。正常关闭或失败则停止送帧、移除预览；显式关闭时还会撤销自动转场资格。共享音频会话只在播放器与 PiP 对象都已释放后停用。[Apple 内嵌自动转场](https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller/canstartpictureinpictureautomaticallyfrominline) · [Apple 界面恢复回调](https://developer.apple.com/documentation/avkit/avpictureinpicturecontrollerdelegate/pictureinpicturecontroller(_:restoreuserinterfaceforpictureinpicturestopwithcompletionhandler:))

| 待用新版真机执行 | 通过时应看到的结果 |
| --- | --- |
| 前台打开动态画中画，等浮窗出现；分别切后台、锁屏再回来 | 浮窗显示变化的时钟，面板状态随回调更新。锁屏后核对恢复情况，并记录 iOS 版本与系统 PiP 设置。 |
| 保留开关，冷启动后停留前台超过 15 秒，再回桌面 | 内嵌时钟仍在更新，没有虚假的超时报错；系统允许自动 PiP 时能转入浮窗。 |
| 分别点击浮窗的「返回 App」和「关闭」 | 返回 App 后能继续内嵌播放并再次转场。关闭后时钟浮窗消失，前后台来回不会立即弹回，手动重开可恢复。 |
| 首帧后立即回桌面、等待起窗时关开、暂停再播放 | 至多一个浮窗，状态与当前一轮一致。设备拒绝时，保留面板显示的具体错误。 |
| 分别只开 PiP、只开静音音频、两者都开；模拟音频中断 | 中断和恢复后核对时钟、音频状态；关闭 PiP 后，仍开启的静音音频继续工作。在另一台设备用 Bearer key 访问面板 API 核实后台连通性。 |

## 已执行的验证

| 检查 | 本机结果 |
| --- | --- |
| `go build ./cmd/carchive/`、`go vet ./cmd/carchive/` | 均退出 0。另以 c-shared 模式生成了 macOS 测试库。 |
| `swiftc -parse app/Sources/*.swift` | 退出 0。本机为 Command Line Tools，未安装 Xcode，未使用 iPhoneOS SDK 做类型检查、链接或签名。 |
| `go test ./...` | 退出 1。8 个包的测试在 `httptest` 绑定回环端口时遇到 `bind: operation not permitted`，这些包没有跑完。申请沙箱外重跑返回 `approval request failed`。 |
| 定向 Go、Node 与 race | 配置合并、写盘失败回滚、手机表单、清扫取消、休眠唤醒、补跑宽限内重排均通过；这组六项另以 `-race` 运行通过。导入预览、多文件正式写入、模型 Bearer 鉴权、状态鉴权及已有面板前端定向测试通过。 |
| `node --check internal/panel/app.js`、`python3 -m py_compile app/ci/smoke.py` | 通过。新增的 C/HTTP 集成断言已接入原 CI 脚本。本机执行在 `WBStart` 绑定 `0.0.0.0:7863` 时被沙箱拒绝，未到达 HTTP 断言；沙箱外运行申请也未获准。 |

本轮新增或扩充的回归用例位于 `cmd/carchive/schedule_test.go`、`internal/scheduler/sweep_test.go`、`internal/scheduler/scheduler_wait_test.go`、`internal/panel/tasksweep_test.go`、`internal/panel/frontend_test.go` 和 `app/ci/smoke.py`。Go 测试使用临时目录、内存传输或可控时钟；没有使用真实账号凭证。

## 仍未解决或未验证

1. 用户提供的绿灯 CI `47747341003` 属于 `2f3da23`。本轮尚无新 CI 的全量测试、iOS SDK 编译和 IPA 产物结果。
2. 关闭排程影响后续派发，已经进入执行体的一轮可继续。服务停机时清扫会在上游操作之间检查取消，已发出的 HTTP 操作仍可能超过 teardown 的两秒等待窗口。两文件保存的普通错误回滚已测，密钥与配置两次写入之间突然杀进程的掉电一致性也未验证。
3. 新版的旧机覆盖安装、签名标识、PiP 自动转场和音频中断恢复均需真机。任务书中「后台静音仍可连、局域网导入、OpenMinis 对话、LAN Bearer 管理」属于旧版真机基线。本机的 handler 测试覆盖部分逻辑，尚缺新版后台 Wi-Fi 实连和一次实际模型回复。

**本轮未完成**：全量 Go/C-HTTP 验证、本轮提交、iOS CI 编译与真机验收。当前权限将 `.git` 设为只读；为本轮文件申请执行 `git add` 和本地 `git commit` 时，审批工具返回 `Rejected("approval request failed")`。改动已写到工作区，HEAD 仍为 `2f3da23`，本次没有触发新的 CI。
