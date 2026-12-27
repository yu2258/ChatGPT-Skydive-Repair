# ChatGPT / Skydive 一键检测修复工具 V1.0

中文 Windows 10 / 11 PowerShell 工具，用于排查 ChatGPT 桌面程序及 Skydive UIAccess 相关问题。

## 下载与使用

1. [下载完整 ZIP 压缩包](https://github.com/yu2258/ChatGPT-Skydive-Repair/raw/refs/heads/main/ChatGPT-Skydive-Repair.zip)。
2. 解压到同一文件夹，双击 `Start-Repair.bat`。
3. 输入 **1** 一键检测并修复，按需确认管理员权限。输入 **2** 可只读检测。
4. 修复完成后保存工作，按提示重启电脑，再测试 ChatGPT / Skydive。

## 功能

- 检测 ChatGPT、OpenAI.Codex 与相关进程的安装路径，判断是否位于 C 盘。
- 检查 UAC、UIAccess 安全路径、管理员提权提示和安全桌面策略。
- 修复前自动备份，修复后逐项验证，保存日志；手动确认后可回退。
- 内置 Administrator 账户策略仅检测、不擅自修改。
- 不移动程序、不关闭安全防护、不自动重启、不联网。

## 注意事项

此工具不是 OpenAI 官方产品。它只检查 Windows 中与 UIAccess 有关的策略；C 盘并非获取 UIAccess 的充分条件。工具尚未在实际 Windows 设备上完成端到端测试，BAT 会先调用 Windows PowerShell 原生解析器进行语法检查，失败则不运行。恢复原值可能降低系统安全性，请仅在需要时手动确认。单位或受管理设备请先确认授权。

详见 [中文使用说明](./使用说明.txt)。

## 参考

- [Microsoft Learn：UAC 设置与配置](https://learn.microsoft.com/en-us/windows/security/application-security/application-control/user-account-control/settings-and-configuration)
- [Microsoft Learn：UIAccess 安全要求](https://learn.microsoft.com/en-us/windows/win32/winauto/uiauto-securityoverview)
