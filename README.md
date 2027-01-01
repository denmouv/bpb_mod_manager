---
title: 背包乱斗 Windows Mod 管理器
type: norm
updated: 2027-01-01
summary: 安装、更新和回退游戏内管理器，按本机状态清理缓存与恢复原版
stale: false
---

# 背包乱斗 Mod 管理器 1.2.3

[社区网站](https://bpb.iotun.com/) · [Mod 工坊](https://bpb.iotun.com/mods) · [下载 Windows 安装器](https://bpb.iotun.com/mods/files/BPB-Mods.exe) · [作者模板](https://github.com/denmouv/bpb_mod_template)

**Mod 由玩家自行发布，未经人工审核。请核对来源和权限，自行判断是否安全。**

工坊定期刷新 GitHub 索引。作者提交仓库后，符合格式并通过自动校验的项目会在市场展示。刷新只更新目录，不会自动安装或更新插件。这个仓库提供一种 Windows 客户端实现。其他客户端可直接读取[接口说明](https://bpb.iotun.com/llms.txt)、[安装目录与仓库发现](https://bpb.iotun.com/api/market)和[纯发现目录](https://bpb.iotun.com/api/mods/discovery)。发现条目只用于跳转浏览。安装前请核对来源、版本和文件，脚本可使用游戏进程的权限。

> 读者路径：玩家参阅安装与恢复步骤。维护者参阅构建和签名步骤。通过 GitHub 提交客户端问题时，请勿上传游戏文件、存档或个人信息。

## 接入社区

可替换的客户端应以 `bpb.market.v1` 的 `mods` 作为安装目录，以 `discovery` 作为只读仓库索引。确认版本的 `source_tree` 和 `source_files`，再校验相应下载项。运行时包和作者发布附件各有自己的 SHA-256。不得把外链项目当作安装包。下载地址相对于社区站点，来源仓库只允许 GitHub 项目页。

作者应将可直接阅读的入口与资源提交到 `files/mods/<id>/`，通过 `mod.json` 登记每项新增文件。新插件继承 Godot 3.6 的 Node。可选实现 `bpb_configure()` 打开设置。支持热卸载的插件需实现 `bpb_can_unload()` 和 `bpb_unload()`，并在退出时自行释放信号、节点和其他资源。管理器只会回滚它维护的状态。

## 源码导览

- `Window.cs` 与 `Installer.cs` 管理安装、备份及恢复，`Maintenance.cs` 和 `ManagerUpdate.cs` 负责升级与回退。`Mod.cs` 校验本地包，`Pck.cs` 在玩家本机组合公开格式的资源索引和新增文件。
- `runtime/market_runtime.gd` 与 `market_store.gd` 管理暂存、版本与提交。`market_maintenance.gd` 和 `market_cache.gd` 负责管理器检查与缓存回收，`market_transfer.gd` 负责下载与有限重试，`market_order.gd` 负责顺序与启动检查，其余三个脚本负责游戏原生界面及重启确认。所有原版样式均从玩家自己的游戏中读取。
- `build.ps1`、`common.ps1`、`test.ps1` 和 `TestHost.cs` 提供独立构建与测试。构建客户端无需游戏文件，验证安装与恢复需要本机提供原版 PCK。

## 玩家使用

适用 Windows x64、系统 .NET Framework 4.8 和《背包乱斗》原版 1.1.10。只需下载 BPB-Mods.exe，或解压 manager.zip 后打开其中唯一的 EXE。

1. 退出所有游戏窗口。确认自动识别的游戏目录，或选择含 BackpackBattles.exe 和 BackpackBattles.pck 的目录。
2. 点 **安装游戏内管理器**。管理器在游戏目录的 .bpb-win-v1 文件夹创建经过校验的原版备份，再从本机原版生成新的游戏文件。
3. 打开游戏设置，从“制作名单”旁进入 **Mod 管理器**。也可以关闭游戏后在桌面程序中点 **导入 Mod ZIP**，核对来源后导入。脚本会在游戏里执行，请只使用可信来源的包。
4. 卸载插件时，在管理器中点插件右侧的 **卸载**，再次确认后保存。若要清理共享 AI 运行环境，先在 AI 辅助设置中操作，其他游戏目录也可能依赖它。
5. 要移除管理器和桌面导入的 Mod，请退出游戏后打开 BPB-Mods.exe，点 **恢复原版**。个人设置和原版备份保留。游戏升级前建议先恢复。

在市场中，悬停「下载安装」「应用此版本」或「修复此版」可核对来源和版本。权限由作者声明，脚本实际可用的权限可能更广。旧版或缺少声明时，请先到对应的 GitHub 版本查看。

在游戏内，启停、安装、切换版本和卸载会暂存。点击柔和高亮的「保存更改」提交，点击纸页外也会尝试保存并关闭。若无法热加载，选择「保存并重启」或「放弃变更」。单独的词库编辑器仍使用自己的保存按钮。GitHub 发现项目只有仓库链接，请先核实安装要求。

### 加载顺序与故障处理

Mod 按左栏从上到下加载。内置基础组件位置固定。用上移、下移调整其他插件，保存并重启后按新顺序加载。未保存时可以放弃。停用会保留原位置，再次启用或更新版本时沿用。旧安装首次沿用原安装记录的加载顺序。

管理器遇到同名入口节点冲突、缓存损坏、无法挂载或无法启动的入口时，会保留已经成功启动的插件，停止加载后续插件。后续插件仍保留启用选择和设置。可将需要的插件上移到故障项之前，或停用、修复故障项，再保存并重启。

即时启用只能追加在当前运行项之后。插入到已加载项之前或已有插件加载失败时，需要重启。管理器可以核验入口节点是否启动，无法自动发现所有玩法冲突、插件内部错误或启动后的异常。

## 更新和回退

- 首次从 1.0.0 升级，先退出游戏，下载工坊的 BPB-Mods.exe，确认游戏目录后点 **更新游戏内管理器**。无需先恢复原版。
- 升级前请保存或放弃其他更改。点 **检查管理器更新** 可更新管理器本身。右侧的 **检查 Mod 更新** 只刷新插件目录。
- 核对来源和版本后点 **下载更新**。下载完成后点 **重启并应用**，游戏会正常退出，更新成功后自动打开。选择 **稍后再说** 可继续使用当前版本，本次游戏中再点 **管理器更新 · 待应用** 即可继续。
- 旧版管理器请点顶部版本号旁的 **检查更新**。从 1.1.0 到 1.2.2 升级时，下载后会由 Windows 更新程序显示一次 **重启并应用**。先确认没有未保存的变更。若取消或未能正常退出，原安装保持不变。
- 升级只换管理器脚本，保留其他 Mod 的文件、预装信息与启停选择。重新打开游戏时会从原始安装目录启动，不沿用旧的临时资源包。如需回退，请先关闭游戏，在桌面程序中点 **回退管理器**。
- 支持已登记的 Windows 安装和带市场的本机专用组合。本机专用组合只允许升级和回退管理器，导入和恢复请用原管理工具。
  不认识的安装、备份损坏、游戏仍在运行或校验不符均不替换。不要移动安装记录、回退副本或原版备份。

更新插件后，再次打开管理器时可以查看生效情况。需要重启的插件会在重新加载成功后提示。安装记录会保留上次备份，未引用的旧包会自动清理，也可以点「清理缓存」。启用中或备份引用的文件不会被清理。

### 何时联网

市场与管理器下载会在页底显示进度。每次请求限时 120 秒，遇到临时网络或服务故障，分别等待 1 秒、2 秒，最多自动重试两次。文件校验失败时停止安装。

管理器自更新只在点击时请求 [版本清单](https://bpb.iotun.com/api/manager-update)。清单字段如下。
``schema=bpb.manager-update.v1``、三段 version、game 为 1.1.10、指向 denmouv/bpb_mod_manager 对应发行标签的 source、
固定站内 url、bytes 与 sha256。安装器固定从 [工坊](https://bpb.iotun.com/mods/files/BPB-Mods.exe) 下载，拒绝重定向、超出 16 MiB 的文件和摘要不符的内容。
摘要用来核对本次取得的文件，不能替代发布者签名。请只在信任本站及发布者时确认。

### 清理缓存

点 **清理缓存** 可回收当前安装下不再引用的市场 ZIP。启动时也会回收超过一天的此类缓存，
并清理可确认来源的过期会话、暂存和回滚副本以及已核验的管理器更新程序。
当前安装、已停用、已挂载、待保存以及备份清单仍需要的 ZIP 会保留。安装清单异常时停止清理。
不会清理存档、个人设置、用户导入的本机包、共享 AI 运行环境、原版备份或无法确认来源的文件。

### 本地导入

导入包应采用 bpb.modpack.v1，根目录包含 mod.json 和 files。入口脚本及所有资源都限定在自己的 Mod ID 目录，只接受新增文件。单个 ZIP 与解压总量各不超过 16 MiB，最多 256 项。合计最多导入 32 个本地包，共计不超过 64 MiB。重复 ID 的导入会替换该 ID 的本地包。

## 开发与验证

源码包内含九份市场运行时脚本和构建所需文件。使用 PowerShell 7 或 Windows PowerShell 5.1，以及系统 .NET Framework 4.8 的 x64 C# 编译器。以下命令适用于本机允许执行的源码目录。若安全策略要求脚本签名，应通过可信的构建或签名流程验证来源。

```powershell
.\build.ps1 -OutDir .\dist
.\test.ps1 -OriginalPck 'D:\Games\Backpack Battles\BackpackBattles.pck' -OutDir .\dist\tests
```

可通过 -RuntimeDir 提供包含 market_runtime.gd、market_store.gd、market_maintenance.gd、market_cache.gd、market_transfer.gd、market_order.gd、market_ui.gd、market_dialog.gd 和 market_widgets.gd 的目录。也支持前六份文件在 mod_manager 内，后三份文件在 market_panel 内的目录布局。测试可选 -ExampleZip 额外核验某个规范示例。请提供已知纯净的原版 PCK 作为只读输入。测试宿主仅操作测试输出位置下随机生成的夹具目录。它验证进程活动时拒绝写入、损坏文件、资源索引、Mod ZIP 校验、安装和恢复，并输出可用于隔离验证的 MARKET_PCK 路径。测试生成的 PCK 不应公开分发。

对有旧版登记的隔离副本，可在普通测试通过后执行以下额外测试。
测试只读副本中的资源包、当前记录与官方备份，以短时测试进程模拟退出。
它验证拒绝错误调用者、等待进程结束、保留其他资源、重复升级和回退。

```powershell
.\dist\tests\TestHost.exe --upgrade-copy 'D:\Games\ManagerFixture'
```

发布文件为 BPB-Mods.exe、manager.zip、manager-source.zip。构建脚本只将指定的运行时和编译后的程序或明确列出的源码打包，不包含原版资源、测试生成的 PCK 或本地导入的包。编译器会生成构建标识，签名时间戳也会变化，复建 EXE 的哈希可能与发布件不同。请以实际发布件的 SHA-256 核对下载。

## 开源许可

客户端代码按 [MIT 许可证](LICENSE) 发布。游戏本体、原版资源和第三方 Mod 各自保留原有权利。提交改动时只提交源码与测试。请勿提交原版游戏、运行目录、签名凭据或构建产物。

## 签名发布

默认构建会明确标记未签名。签名发布需要已安装且受信任的代码签名证书、有权使用对应私钥的账户以及 Windows SDK SignTool。使用证书存储区中的指纹，无需导出私钥。

```powershell
.\build.ps1 -OutDir .\signed -CertificateThumbprint $thumbprint -SignToolPath $signTool -TimestampUrl $rfc3161Url
```

默认证书存储区为 CurrentUser 下的 My，需要机器级证书时加 -Store LocalMachine。脚本通过指纹定位证书，使用 SHA-256 为程序签名并获取 SHA-256 RFC 3161 时间戳。只有 SignTool 和 Windows Authenticode 都验证通过，且时间戳证书、签名者指纹均符合预期，才会生成签名发布包。签名失败会停止，输出目录内既有文件并非新产物。

微软说明 [SignTool 签名及验证](https://learn.microsoft.com/en-us/windows/win32/seccrypto/signtool) 和 [SmartScreen 信誉机制](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation) 介绍了两者的区别。有效签名可验证发布者，首次发布的新文件仍可能有信誉提醒。请保持系统安全检查开启。
