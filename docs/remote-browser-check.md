# 主机浏览器复验

桌面端优先用源码版本 `1.4.214` 对应的 Orca 构建联调。本次核对了移动版 `0.0.73` 所在提交 `3e030a6` 和功能审计提交 `8fc0b6e`。手机以桌面 `status.get` 返回的 `browser.screencast.v1` 判定入口是否可用。两个提交的版本号相同，联调记录需要同时保留提交或发行包标识。 [0.0.73 源码][mobile] [功能审计基线][desktop]

## 离线复验

在工作区根目录运行以下命令。测试用 `127.0.0.1` 和临时端口启动模拟主机，密钥仅存在于测试进程。

```powershell
Set-Location tests
npm ci --ignore-scripts --no-audit --no-fund
node --import ./register.mjs --test --test-concurrency=1 browser.test.mjs
```

测试走项目实际使用的 LAN WebSocket、配对鉴权和 RPC，独立生成 PNG 并核对解密后的像素和缩放映射。覆盖帧确认、缺少确认能力的旧主机、页面操作和弹窗参数、迟到的 `ready`、退出释放、跨标签和跨主机隔离，以及重新鉴权后旧画面和旧输入失效。HarmonyOS 上的图片解码、组件布局和窗口生命周期由联调步骤验证。

## 桌面与 HarmonyOS 联调

使用专门配对的测试桌面和测试工作区。在桌面上启动临时网页服务，结束时按 `Ctrl+C`。

```powershell
node -e 'require("node:http").createServer((req,res)=>{ res.setHeader("Content-Type","text/html; charset=utf-8"); res.end(`<!doctype html><meta charset=utf-8><h1>Browser fixture ${req.url === "/second" ? "B" : "A"}</h1><input placeholder="Type here"><a href=/second>Go to page B</a><button onclick="alert(123)">Dialog</button><button onclick="document.title = prompt(321) || document.title">Prompt</button><div style="height:160vh"></div><h2>End of page</h2>`); }).listen(8765,"127.0.0.1");'
```

1. 在电脑 Orca 的测试工作区内置浏览器打开 `http://127.0.0.1:8765/`。手机进入同一工作区，从「会话标签」选中该网页，再点「打开远程画面」。页面地址由电脑浏览器解析。
2. 点击输入框，从「键盘」发一段中文，再按退格、Tab、回车。手指向上滑到页底。在 `150%` 和 `200%` 下各点一次画面内的控件，并检查黑边点击。打开网页弹窗，分别手动确认或取消。
3. 点击链接进入 B 页，使用手机工具栏后退、前进、刷新。通过地址栏回到 A 页。若需要验权限或 HTTP 登录，请使用专门的测试网页及临时凭据。
4. 点「退出」后观察电脑是否交还该页的操作权。重复打开时切到另一个标签、另一个工作区或电脑，确认旧画面、弹窗和待发输入已清除。退到系统后台、回前台后再切断并恢复配对链路，确认当前网页恢复画面，先前输入没有重发。
5. 从「会话标签」点「新建网页标签」。电脑应发布一个空白标签，手机选中它后可以手动开画面并输入测试地址。旧桌面若没有浏览器能力，网页标签应显示明确提示。官方 Relay 可在同一隔离测试环境下复跑以上步骤。

## 覆盖范围

- 手机接收主机的 JPEG/PNG 二进制帧。兼容解析上游移动 Web Shell 文档化的 Base64 字段结构，测试用模拟主机送入该结构。官方桌面直连流仍以二进制为主。确认序列号来自画面帧，退出以 `ready.subscriptionId` 释放。超时且无法确认释放时，关闭当前连接，由现有逻辑恢复配对链路。 [帧协议][frame] [兼容封装][bridge] [主机方法][rpc]
- 手机保留主机网页布局，提供居中画面缩放、单指滚动和固定按键。权限处理覆盖 JavaScript 弹窗、网站允许或阻止、HTTP 登录与取消外部应用请求。「允许并记住」和「阻止并记住」由桌面保存。证书异常显示校验失败，用户可导航到其他网页。
- 外部应用启动、文件选择、下载转存、网页音频和其他桌面设备托管的标签交给对应的电脑处理。若发现连接或渲染差异，请记录桌面提交、LAN 或 Relay、浏览器入口文案与复现步骤。

[mobile]: https://github.com/stablyai/orca/commit/3e030a6995190d6cd5ac5dd28f9485a5dd0739a7
[desktop]: https://github.com/stablyai/orca/commit/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db
[frame]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/shared/browser/screencast/browser-screencast-protocol.ts
[bridge]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/mobile/src/mobile-web-shell/bridge/screencast/bridge-screencast-encoder.ts
[rpc]: https://github.com/stablyai/orca/blob/8fc0b6ee2fe5ee559959a41541b233b6ff7e32db/src/main/runtime/rpc/methods/browser/browser-screencast.ts
