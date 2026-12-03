# Clash TUN Guard v0.3 候选版

在 Windows 上，Mihomo 显示 Up 时，Windows 仍可能把 Codex 的 Fake-IP 发往以太网。此时显式代理访问同一目标能返回 HTTP 401，直接 HTTPS 却会超时。401 在这里表示未带凭据的请求已经通过 TLS 到达目标。Guard 用现有的三分钟无窗口任务处理这个特定故障。

## 适用范围与证据

候选基于 v0.2.0-preview。支持 Clash Verge Rev、唯一的 Mihomo 接口、运行核心的本地命名管道，以及本机 7897 代理。每次检查比对 TUN 配置、核心运行状态、接口、下一跳、Windows 解析和对 TUN DNS 的实时 A 查询。缺少原生 HTTPS 成功记录时，先等待自然健康样本。旧版记录可参与重新核验。两次故障采样至少相隔 35 秒，最长 11 分钟。

修复仅向 ActiveStore 添加目标 /32，有效期约十五分钟。每小时最多尝试新建两次。每轮验证 HTTPS 和路由归属，剩余十分钟以内才尝试续期，续期尝试间隔至少五分钟。回执记录接口、精确键、路由度量、实例标识及到期时间。Windows 的路由标识按键生成，无法识别逐字段复制且到期时间相同的替换。原生恢复探测先排除 Guard 的路由，按最长前缀、路由度量加接口度量选出唯一候选，撤销后再次检查实际选路及 HTTPS。

本版已通过 Windows PowerShell 5.1 内存模拟，以及隔离的 wscript → Run-Quiet → Repair 启动链测试。可运行 Test-Launcher.ps1 复查。已在一台 Windows 工位通过原计划任务完成备份升级，并在自然故障中验证自动新建、直接 HTTPS 401 和跨五分钟续期。首个回执有效期约十五分钟，第一次续期延长了到期时间，新建次数保持为一。一小时连续运行和原生恢复撤销尚无现场验证。候选包仅包含通用文件。

## 安装与迁移

解压完整 ZIP。在包目录运行 Windows PowerShell。先执行 `.\ClashTunGuard.ps1 -Mode SelfTest`。只读巡检入口为 `.\ClashTunGuard.ps1 -Mode Preview`。在独立目录巡检会使用该目录自己的状态，因此可能显示缺少基线。

已有 v0.2 工位在**以管理员身份运行**的 Windows PowerShell 中执行 `.\Upgrade.ps1`。它先核对原任务入口，保存任务 XML、脚本、日志和状态到安装目录的 `backup-before-v03`，短暂暂停触发以避免与任务并发，核对备份后替换脚本，恢复原任务并运行只读巡检。备份含本机数据，应留在本机。任务使用原来的用户身份，请用同一账户提升权限。

新机器须独立安装 Clash Verge Rev，启用 TUN，并先确认原生网络健康。以管理员身份运行 `.\Setup.ps1 -Mode Install`，随后检查输出以及安装目录中的 `repair.log`。迁移只复制分发 ZIP，各机器独立采集基线。安装目录为 `%ProgramFiles%\ClashTunGuard`，任务名为 `Clash TUN Guard-<当前用户 SID>`。任务每三分钟运行一次，登录、唤醒后延迟三十秒触发。

## 日志、卸载与回退

`native-route-https-401` 表示原生 TUN 路由和 HTTPS 正常。`guard-created-https-401` 和 `guard-renewed-https-401` 分别表示窄路由新建、续期并通过 HTTPS 验证。`tun-route-https-failed` 和 `proxy-https-failed` 分别定位直接链路、显式代理。`external-or-unconfirmed-host-route` 表示现有精确路由归属无法确认。关闭 TUN 后停止修复，临时路由靠自身期限到期。

回退脚本请用同一管理员账户运行 `.\Upgrade.ps1 -Rollback`。它恢复备份的脚本并保留现场记录。卸载任务运行 `.\Setup.ps1 -Mode Uninstall`。卸载后有限期路由自然过期，安装目录及本地记录保留供检查。
