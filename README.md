# 双项目仓库说明

这个仓库放两个互不相干的项目，分文件夹存放，编译也分开。改哪个项目只动哪个文件夹。

## workbuddy/ —— WorkBuddy 反代插件（iOS）

把 WorkBuddy 账号反代成 OpenAI 兼容接口的 iOS 插件（dylib 注入 OpenMinis 用），含 Go 面板与独立 App 版。
原仓库根目录的全部内容原样迁入此文件夹，功能与历史说明见 `workbuddy/README.md`、`workbuddy/README-iOS.md`。
编译：`.github/workflows/workbuddy.yml`（只在 `workbuddy/` 有改动时触发）。

## dd-remote/ —— DD远程静默改版（安卓被控端）

基于开源项目 DD-Remote v0.3.2（ybblab，Apache-2.0）的改版，为 iQOO 13（OriginOS 6/7）适配：
取消访问密码（配对一次直接进）、全程静默通知（只剩一条写着「系统通知栏」的静默通知，可关通知权限）、
关闭应用内更新、OriginOS 保活引导。控制端不用改，官方控制端照常可用。
改动与安装说明见 `dd-remote/SILENT-EDITION.md`，上游说明见 `dd-remote/README.md`。
编译：`.github/workflows/dd-remote-host.yml`（只在 `dd-remote/` 有改动时触发），产物为被控端 APK。
注意改版签名与官方不同，装前先卸载官方版。

## 约定

- 两个项目不要互相引用对方的代码；根目录只放本说明和 `.github/workflows/`。
- 密钥、令牌不进仓库；编译签名走 GitHub secrets。

给接手 AI 的交接说明见根目录 `AGENTS.md`。
