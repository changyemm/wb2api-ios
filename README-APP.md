# WB2API 独立 iOS App

WB2API 在 iPhone 或 iPad 上运行网关和管理面板。安装后先打开一次 App，导入账号，再给 OpenMinis 填入本机地址和 API Key。其他设备使用手机的 Wi-Fi 地址连接同一个网关。

## 签名安装

1. 下载 `WB2API-unsigned.ipa`。正式包在对应时间标签的 Release 中，分支测试包在成功的工作流运行页面的 Artifacts 中。设备需运行 iOS 或 iPadOS 16 及以上版本。[Releases](https://github.com/changyemm/wb2api-ios/releases) · [构建记录](https://github.com/changyemm/wb2api-ios/actions/workflows/build.yml)
2. 选择一种签名方式。
   - **已有设备签名证书**。在签名工具里导入自己的证书（如带私钥的 `.p12`）和与证书、设备及 App ID 匹配的描述文件，选中 IPA，执行签名并安装。包的原始 Bundle ID 是 `com.wb2api.app`。给旧版升级时，沿用上次的签名团队和实际 Bundle ID，直接覆盖安装，以便继续使用原容器中的账号和密钥。
   - **使用 AltStore Classic**。在电脑运行 AltServer，连接并信任已解锁的设备，从 AltServer 菜单安装 AltStore。按设备提示信任开发者并打开开发者模式。在手机将 IPA 存到「文件」，打开 AltStore 的 **My Apps → ＋** 选择 IPA，让 AltServer 保持可连接直至安装完成。签名有效期可在 My Apps 查看和刷新。[AltStore 安装指南](https://faq.altstore.io/altstore-classic/how-to-install-altstore-macos) · [Windows 安装指南](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) · [签名刷新](https://faq.altstore.io/altstore-classic/your-altstore)
3. 打开 **WB2API**，等管理面板出现。若提示 7863 被占用，先退出仍在运行旧版网关的宿主，再点「重试」。首次运行会生成密钥。打开 **配置 → 服务 → API 密钥 → 显示**，复制给自己的客户端。

## 开启后台保活

在 **WB2API App 内 → 配置 → 后台保活** 操作。开关立即保存到本机，旁边的文字显示当前运行状态。

| 开关 | 首次安装 | 怎么用 |
| --- | --- | --- |
| 静音音频 | 开 | 确认状态显示「运行中」，按 Home 或上滑回桌面。可从同一 Wi-Fi 下另一台设备访问面板确认后台连通性。 |
| 动态画中画 | 关 | 在前台打开，等待动态时钟浮窗出现。恢复上次偏好时可先看到内嵌时钟，进入后台后由 iOS 决定是否转入 PiP。关闭浮窗后若要重试，在面板将开关关、开一次。 |
| 后台刷新兜底 | 关 | 开启后登记系统后台刷新请求。在 iOS 设置中允许后台 App 刷新，实际执行时间由系统安排。 |
| 持续处理任务（iOS 26+） | 关 | 在前台打开，按状态提示操作。需要再次监测时点「开始一轮服务监测」。 |

「定时任务」里的 **Token 保活** 控制账号凭据续期。要让网关切后台后继续服务，使用上表中的「静音音频」。局域网浏览器可管理网关排程，原生后台保活开关位于手机 App 内。

## 导入账号

在手机面板或局域网面板点 **添加账号（＋）→ 导入 JSON**，选择 Cockpit Tools 导出的账号 JSON，或另一个面板用「导出账号」生成的 JSON。查看预览中的新增、覆盖、跳过数量，确认后点 **确认导入**。回到账号列表检查结果，尤其留意覆盖旧凭证时返回的警告。

通过 API 导入时，使用 `multipart/form-data`，文件字段名是 `file`。下面的终端示例需要预先设置 `WB_KEY` 为面板密钥，并把 IP 和文件路径换成自己的。第一条只预览，第二条写入。

```sh
WB_URL=http://192.168.1.23:7863
curl -sS -H "Authorization: Bearer $WB_KEY" \
  -F 'dryRun=true' -F 'file=@accounts.json' "$WB_URL/panel/api/import/cockpit"
curl -sS -H "Authorization: Bearer $WB_KEY" \
  -F 'file=@accounts.json' "$WB_URL/panel/api/import/cockpit"
```

## 本机聊天和局域网管理

| 使用位置 | 填写的地址 | 密钥 |
| --- | --- | --- |
| 同一台手机的 OpenMinis | 服务地址 `http://127.0.0.1:7863` | 填 WB2API 的 API Key，选择账号可用的模型后发送消息 |
| 同一 Wi-Fi 的浏览器 | `http://<手机IP>:7863/panel/` | 在访问密钥提示框输入同一把 Key |
| 同一 Wi-Fi 的程序 | 例如 `GET http://<手机IP>:7863/panel/api/overview` | 请求头 `Authorization: Bearer <API Key>` |

在 iOS **设置 → Wi-Fi → 当前网络旁的 ⓘ → IP 地址** 查看手机的 IPv4 地址，并允许 WB2API 的「本地网络」权限。网关监听 `0.0.0.0:7863`。如果局域网连不上，先将 WB2API 切回前台，再检查手机 IP、两端 Wi-Fi 和路由器是否启用了客户端隔离。出现 HTTP 401 时，连接已到达服务，请重新核对密钥。面板使用 HTTP，导入文件含账号凭证，适合在受信任的本地网络使用。
