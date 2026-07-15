# C 盘清理经验

## 2026-07-15 实际案例

一次 80 GB 的系统盘在上次清理后曾有约 21.3 GB 空闲，随后又降到 3.5 GB。扫描确认主要增长来自应用缓存，而不是 Windows 核心文件：

| 来源 | 约占用 | 处理 |
| --- | ---: | --- |
| Chrome 本地优化/AI 模型与缓存 | 4.5 GB | 可删除，会按需重新下载 |
| npm/pnpm 下载与包存储缓存 | 3.5 GB | 可删除，后续安装依赖时重建 |
| 用户临时目录 | 2.5 GB | 删除未被进程锁定的内容 |
| Codex/n8n 运行时缓存 | 1.5 GB | 可删除，后续按需重建 |
| 飞书更新下载与图形缓存 | 0.4 GB | 可删除更新残留，不删程序本体 |
| 罗技、Windows 更新与系统组件残留 | 约 2 GB | 需要管理员权限和服务协调 |

清理后空闲空间从约 3.5 GB 增加到 17.9 GB，共释放约 14.4 GB。

## 判断方法

1. 先记录磁盘总量、已用和空闲空间，避免只看目录统计。
2. 将 `AppData\Local`、`AppData\Roaming`、用户缓存和 `ProgramData` 分开统计。
3. 检查最近 14 天新增且超过 500 MB 的文件，用来判断突然回涨来源。
4. 将目录分成三类：可重建缓存、需要管理员权限的系统缓存、必须保留的数据或程序。
5. 清理后再次读取磁盘真实空闲空间，不只依赖文件大小求和；硬链接、稀疏文件和后台写入会造成统计偏差。

## 可以反复清理

- 用户和 Windows 临时目录中的未锁定文件。
- Chrome/Edge 的 Cache、Code Cache、GPUCache 和 Service Worker CacheStorage。
- Chrome 的 `OptGuideOnDeviceModel` 等可重新下载模型。
- npm-cache、pnpm-cache 和 pnpm store。
- `.cache\codex-runtimes`、`.cache\n8n`、`.codex\.tmp` 与 `.codex\cache`。
- 飞书更新下载、RoxyBrowser 缓存、OpenCode 更新缓存、崩溃转储。
- Windows Update 下载缓存、Delivery Optimization 缓存、WER 报告和 DISM 组件残留。

## 默认保留

- `AppData\Roaming\npm\node_modules`：全局安装的 Codex、n8n、Playwright 等工具，不是下载缓存。
- `AppData\Roaming\Godot\export_templates`：Godot 导出模板，删除后会影响导出并需要重装。
- `AppData\Local\Microsoft\WinGet\Packages`：WinGet 管理的已安装软件。
- 飞书 `app` 和版本号目录：可能分别是当前版本和待应用更新，不能按重复文件直接删除。
- 浏览器的 Default/Profile 资料目录：其中包含账号、Cookie、扩展和站点数据，只清指定缓存子目录。
- `pagefile.sys`、还原点、WinSxS、Installer 和系统核心文件。

## 管理员阶段

- 暂停 Windows Update、Delivery Optimization 和罗技更新相关服务。
- 清除被服务锁定的白名单缓存。
- 使用 `DISM /Online /Cleanup-Image /StartComponentCleanup /NoRestart`。
- 恢复原本正在运行的服务，并重新启动罗技托盘程序。
- 休眠默认不修改；只有用户明确要求时才执行 `powercfg /hibernate off`。

## 防止再次写满

- Chrome 的本地模型、npm/pnpm 缓存和 Codex 运行时会在使用后重新生成，这是容量回涨的首要观察对象。
- 保持至少 12-16 GB 系统盘空闲。低于 8 GB 时应立即扫描，低于 5 GB 时先停止大型下载或构建任务。
- 缓存迁移到 D 盘属于单独操作，应先确认软件支持的配置变量；不要在清理流程中自动建立目录联接。
