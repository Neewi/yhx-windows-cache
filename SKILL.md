---
name: windows-cache-cleanup
description: 在 Windows 本机检查 C 盘空间，生成按实际占用估算的清理方案，员工选一个编号后执行。用于“C 盘满了”“扫描 C 盘”“清理电脑缓存”等请求。
---

# C 盘清理

## 检查并给出方案

在员工的 Windows 本机、普通账户下运行本技能目录内的 `cleanup.ps1`。使用 PowerShell 和脚本的绝对路径：

```powershell
powershell.exe -NoProfile -File "技能目录\cleanup.ps1" -Mode Scan
```

脚本仅在本机运行。遇到沙箱、执行策略或文件访问限制时，保留公司权限设置，说明当前受限的操作。员工可以选择通过 Windows「设置 → 系统 → 存储」查看占用。脚本返回 `unsupported_environment`、`unsupported_drive` 或 `unsupported_profile` 时，说明自动清理需要本机 C 盘上的标准 Windows 用户环境。

读取脚本的 JSON。用同一单位展示 C 盘总容量、已用和剩余空间，以及每个实际扫描到的方案。每行显示原编号、清理项目、预计释放和清理后预计剩余。把字节换算为 GiB（除以 1,073,741,824），小值使用 MiB。方案 1 为基础清理，方案 2 加网页缓存，方案 3 加浏览器代码和图形缓存。较高方案已包含脚本列出的较低档项目。推荐一个达到员工目标的最小方案。没有给出容量目标时，优先推荐方案 2，缺少方案 2 时推荐最小可用方案。让员工回复「选 2」这样的编号，一次确认整套清单。

分类与员工看到的名称：

- `old_root_temp_files` → 用户临时目录顶层、至少 14 天未修改的临时文件
- `windows_thumbnails` → Windows 缩略图缓存
- `msedge_http_cache`、`chrome_http_cache` → Edge、Chrome 网页缓存
- 以 `_code_cache` 或 `_gpu_cache` 结尾的分类 → 对应浏览器的代码缓存或图形缓存

涉及浏览器缓存时说明部分网页首次加载可能稍慢。若 `runningBrowsersSkipped` 非空，说明哪些浏览器仍在运行，关闭后可以重扫。若 `plans` 为空，说明本次扫描未找到当前规则允许清理的项目。可打开 Windows「设置 → 系统 → 存储」查看更完整的占用分布。

## 执行员工选定的方案

首次请求「清理 C 盘」只触发扫描。员工从本次结果中选定编号后，使用该编号和同一行的 `token` 执行。例如：

```powershell
powershell.exe -NoProfile -File "技能目录\cleanup.ps1" -Mode Apply -Plan 2 -PlanToken "<方案 2 的 token>"
```

如果返回 `plan_changed`，重新扫描并展示新方案，等待员工再次选择。没有脚本返回的有效方案时，使用只读诊断。所有清理通过本技能的脚本执行，保持其固定清理范围和普通账户权限。

`apply_complete` 后使用 `freeBeforeBytes`、`freeAfterBytes` 和 `freeSpaceChangeBytes` 报告实测 C 盘空闲量与变化。数字可能受系统同时写入的影响。若有 `skippedFiles`，报告跳过的数量。遇到执行错误且结果不明时，只读重扫以核对剩余量。
