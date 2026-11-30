# C 盘清理 Skill

供 Windows 台式机员工使用。输入「扫描一下 C 盘」，查看清理方案、预计释放量和清理后预计剩余量。回复「选 2」即可确认对应方案。

## 安装

- **Codex（Windows 本机）**。将本仓库整体下载解压，作为 `windows-cache-cleanup` 文件夹放入 `%USERPROFILE%\.agents\skills\`，然后在 Codex 新对话中调用 `$windows-cache-cleanup`。如果未显示技能，重启客户端后再试。
- **WorkBuddy（这台电脑）**。将 `SKILL.md`、`cleanup.ps1`、`CacheFiles.cs` 打包为 ZIP，三个文件位于 ZIP 根目录。在「技能 → 添加技能 → 上传技能」中导入，然后在本机任务里调用。企业集中分发时按管理员使用的 WorkBuddy 打包规范操作。
- 也可在 Windows PowerShell 中评估覆盖范围。仓库根目录内运行 `powershell.exe -NoProfile -File .\cleanup.ps1 -Mode Scan`。

使用 Windows 10 或 11 的普通账户、本机 NTFS C 盘和 `C:\Users\…\AppData\Local` 下的标准用户目录。Windows PowerShell 5.1 和公司策略须允许加载随附的 Win32 辅助代码。已有企业权限设置继续生效。

## 清理范围

| 方案 | 新增的清理项目 |
| --- | --- |
| 1 · 基础清理 | 用户临时目录顶层至少 14 天未修改的 `.tmp` 文件、Windows 缩略图缓存 |
| 2 · 日常清理 | 已关闭的 Edge 和 Chrome 的网页缓存 |
| 3 · 尽量腾空间 | 已关闭的 Edge 和 Chrome 的代码缓存及图形缓存 |

更高方案累计包含较低方案已列出的项目。只显示此次扫描确实新增可清理项目的档位，编号沿用上表。缓存可能随正常使用重建。

程序使用固定目录和文件名规则。桌面、文档、图片、视频、下载目录、可识别的 OneDrive 目录及业务数据均在保护范围内。浏览器登录信息、Cookie、扩展、站点离线数据、回收站、更新缓存与系统回退文件均保留。检测到链接、重解析点、正在占用的文件或身份变化会跳过。脚本只输出分类和容量，扫描与执行通过同一份候选清单校验，执行后读取磁盘实际空闲量。

Codex 技能与 WorkBuddy 个人版安装说明见 [Codex 技能文档](https://learn.chatgpt.com/docs/build-skills) 和 [WorkBuddy 技能文档](https://www.codebuddy.cn/docs/workbuddy/From-Beginner-to-Expert-Guide/Function-Description/Skills-Market)。
