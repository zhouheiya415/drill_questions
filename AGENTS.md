# AGENTS.md — Windows UI 自动化安全规则

## 背景

2026-12-03 09:24，在本项目调试 Flutter 应用 `liti` 时，RaspberryCode 使用 `SetCursorPos` + `mouse_event` 做全局鼠标点击，触发企业微信的“远程操控行为”检测，导致企业微信强制退出登录。

为避免再次发生，所有在本项目工作的 Agent 必须遵守以下规则。

## 硬性规则

1. **禁止使用全局输入 API**：
   - `SetCursorPos`
   - `mouse_event`
   - `SendInput`
   - `keybd_event`
   - 其他会移动真实鼠标、注入全局键盘/鼠标事件的 API。

2. **点击目标窗口必须使用定向窗口消息**：
   - `PostMessage` / `SendMessage`
   - `WM_MOUSEMOVE`、`WM_LBUTTONDOWN`、`WM_LBUTTONUP`
   - 优先使用 `scripts\safe_click.ps1`。

3. **不要用 `SetForegroundWindow` 抢占焦点**：
   - 默认不要激活窗口。
   - 如果目标窗口不在前台，先让用户切换，或使用 `scripts\safe_click.ps1 -Activate` 并确认当前前台窗口不是企业微信。

4. **截图只允许抓目标窗口**：
   - 使用 `PrintWindow` / 窗口 DC；
   - 禁止 `CopyFromScreen` 抓全屏；
   - 禁止捕获 `WXWork.exe` 的窗口；
   - Flutter 窗口如果 `PrintWindow` 返回黑屏，改用 Flutter 自带截图/集成测试，不要退回全屏抓取。

5. **Flutter UI 自动化优先使用框架能力**：
   - `integration_test`
   - `flutter drive`
   - `flutter test` + `WidgetTester`
   - 不要用屏幕坐标点击。

6. **如果必须使用全局输入**：
   - 先退出企业微信，或在虚拟机 / 独立 Windows 桌面 / 未登录企微的会话中执行；
   - 执行前明确告知用户风险。

## 执行前检查

- `Get-Process WXWork -ErrorAction SilentlyContinue` 有结果时，**绝对不要**使用全局输入。
- 能用 `PostMessage` 就不要用 `SendInput`。
- 能用 Flutter 测试就不要用桌面坐标点击。
- 截图前确认只抓 `liti` 窗口，不包含企微。

## 参考

- 事故时间：2026-12-03 09:24
- 触发脚本：`scripts\click_at.ps1`（已删除，使用 `SetCursorPos` + `mouse_event`）
- 修正脚本：`scripts\post_click.ps1`（使用 `PostMessage` 定向点击）
- 安全替代：`scripts\safe_click.ps1`
- 事故会话：`sess_038b49a0-d0b0-44af-a3f2-26fc4a0ed8f4`

## 可见弹窗与桌面窗口规则（用户要求，2026-12-03）

1. 未经用户明确要求，不启动应用 UI、桌面程序、安装器、文件选择/保存对话框或其他可见窗口。
2. 不执行 winget、系统安装器、需要 UAC 的命令或修改系统设置的命令；必要时先说明原因并等待用户安排。
3. 不做任何全局键鼠注入；不切换前台窗口；不抓取全屏截图。
4. 日常验证只使用无界面的 `flutter analyze`、`flutter test`、`flutter build` 等命令。
5. 如果某项工作必须出现可见窗口或交互（例如真机安装、正式签名、首次系统授权），先暂停并向用户说明，等用户方便时再执行。
6. 不留下开发用的 GUI 进程、adb/Gradle 常驻进程或临时窗口。

## 必要可见操作的例外（用户补充，2026-12-03）

如果已经确认没有无界面替代方案，且该操作对完成任务确有必要，可以进行必要的可见操作或弹窗，例如 UAC 授权、系统安装、GUI 验收。执行时遵循：

- 动手前用一句话说明为什么必须这样做、预计会出现什么窗口；
- 尽量缩短窗口存在时间，完成后立即关闭残留进程；
- 只为“必须”而做，不因方便使用可见操作；
- 全局键鼠注入仍然禁止。
