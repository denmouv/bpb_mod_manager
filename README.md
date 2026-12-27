---
title: 背包乱斗 Windows Mod 管理器
type: norm
updated: 2026-12-27
summary: 单文件安装游戏内市场，导入独立 Mod，恢复原版并核验发布包
stale: false
---

# 背包乱斗 Mod 管理器 1.0.0

[社区网站](https://bpb.iotun.com/) · [Mod 工坊](https://bpb.iotun.com/mods) · [下载 Windows 安装器](https://bpb.iotun.com/mods/files/BPB-Mods.exe) · [作者模板](https://github.com/denmouv/bpb_mod_template)

社区维护 Mod 目录和可公开检查的文件清单。这个仓库提供一种 Windows 客户端实现。其他客户端可直接读取[接口说明](https://bpb.iotun.com/llms.txt)、[安装目录与仓库发现](https://bpb.iotun.com/api/market)和[纯发现目录](https://bpb.iotun.com/api/mods/discovery)。发现条目只用于跳转浏览。安装前请核对来源、版本和文件，脚本可使用游戏进程的权限。

> 读者路径：玩家参阅安装与恢复步骤。维护者参阅构建和签名步骤。通过 GitHub 提交客户端问题时，请勿上传游戏文件、存档或个人信息。

## 接入社区

可替换的客户端应以 `bpb.market.v1` 的 `mods` 作为安装目录，以 `discovery` 作为只读仓库索引。确认版本的 `source_tree` 和 `source_files`，再校验相应下载项。运行时包和作者发布附件各有自己的 SHA-256。不得把外链项目当作安装包。下载地址相对于社区站点，来源仓库只允许 GitHub 项目页。

作者应将可直接阅读的入口与资源提交到 `files/mods/<id>/`，通过 `mod.json` 登记每项新增文件。新插件继承 Godot 3.6 的 Node。可选实现 `bpb_configure()` 打开设置。支持热卸载的插件需实现 `bpb_can_unload()` 和 `bpb_unload()`，并在退出时自行释放信号、节点和其他资源。管理器只会回滚它维护的状态。

## 源码导览

- `Window.cs` 与 `Installer.cs` 管理安装、备份及恢复，`Mod.cs` 校验本地包，`Pck.cs` 在玩家本机组合公开格式的资源索引和新增文件。
- `runtime/market_runtime.gd` 与 `market_store.gd` 管理暂存、版本、缓存和提交。其余三个脚本负责游戏原生界面及重启确认。所有原版样式均从玩家自己的游戏中读取。
- `build.ps1`、`common.ps1`、`test.ps1` 和 `TestHost.cs` 提供独立构建与测试。构建客户端无需游戏文件，验证安装与恢复需要本机提供原版 PCK。

## 玩家使用

适用 Windows x64、系统 .NET Framework 4.8 和《背包乱斗》原版 1.1.10。只需下载 BPB-Mods.exe，或解压 manager.zip 后打开其中唯一的 EXE。

1. 退出所有游戏窗口。确认自动识别的游戏目录，或选择含 BackpackBattles.exe 和 BackpackBattles.pck 的目录。
2. 点 **安装游戏内市场**。管理器在游戏目录的 .bpb-win-v1 文件夹创建经过校验的原版备份，再从本机原版生成新的游戏文件。
3. 打开游戏设置，从“制作名单”旁进入 **Mod 管理器**。也可以关闭游戏后在桌面程序中点 **导入 Mod ZIP**，核对来源后导入。脚本会在游戏里执行，请只使用可信来源的包。
4. 要移除市场与本地导入的 Mod，请退出游戏后点 **恢复原版**。个人设置、缓存和备份保留。游戏升级前建议先恢复原版。

在游戏内，启停、安装、切换版本和卸载会暂存。点击「保存更改」提交，点击纸页外也会尝试保存并关闭。若无法热加载，选择「保存并重启」或「放弃变更」。单独的词库编辑器仍使用自己的保存按钮。GitHub 发现项目只有仓库链接，请先核实安装要求。

当前桌面工具仅识别准确匹配的原版或本工具记录的安装。游戏运行中、备份损坏、基线不匹配时拒绝改写。若曾使用其他管理器安装，请先用原工具恢复至原版。备份文件与安装记录请保留在原位置。

导入包应采用 bpb.modpack.v1，根目录包含 mod.json 和 files。入口脚本及所有资源都限定在自己的 Mod ID 目录，只接受新增文件。单个 ZIP 与解压总量各不超过 16 MiB，最多 256 项。合计最多导入 32 个本地包，共计不超过 64 MiB。重复 ID 的导入会替换该 ID 的本地包。

## 开发与验证

源码包内含五份市场运行时脚本和构建所需文件。使用 Windows PowerShell 5.1、系统 .NET Framework 4.8 的 x64 C# 编译器。以下命令适用于本机允许执行的源码目录。若安全策略要求脚本签名，应通过可信的构建或签名流程验证来源。

```powershell
.\build.ps1 -OutDir .\dist
.\test.ps1 -OriginalPck 'D:\Games\Backpack Battles\BackpackBattles.pck' -OutDir .\dist\tests
```

可通过 -RuntimeDir 提供包含 market_runtime.gd、market_store.gd、market_ui.gd、market_dialog.gd 和 market_widgets.gd 的目录。也支持前两份文件在 mod_manager 内，后三份文件在 market_panel 内的目录布局。测试可选 -ExampleZip 额外核验某个规范示例。请提供已知纯净的原版 PCK 作为只读输入。测试宿主仅操作测试输出位置下随机生成的夹具目录。它验证进程活动时拒绝写入、损坏文件、资源索引、Mod ZIP 校验、安装和恢复，并输出可用于隔离验证的 MARKET_PCK 路径。测试生成的 PCK 不应公开分发。

发布文件为 BPB-Mods.exe、manager.zip、manager-source.zip。构建脚本只将指定的运行时和编译后的程序或源码白名单打包，不包含原版资源、测试生成的 PCK 或本地导入的包。编译器会生成构建标识，签名时间戳也会变化，复建 EXE 的哈希可能与发布件不同。请以实际发布件的 SHA-256 核对下载。

## 开源许可

客户端代码按 [MIT 许可证](LICENSE) 发布。游戏本体、原版资源和第三方 Mod 各自保留原有权利。提交改动时只提交源码与测试。请勿提交原版游戏、运行目录、签名凭据或构建产物。

## 签名发布

默认构建会明确标记未签名。签名发布需要已安装且受信任的代码签名证书、有权使用对应私钥的账户以及 Windows SDK SignTool。使用证书存储区中的指纹，无需导出私钥。

```powershell
.\build.ps1 -OutDir .\signed -CertificateThumbprint $thumbprint -SignToolPath $signTool -TimestampUrl $rfc3161Url
```

默认证书存储区为 CurrentUser 下的 My，需要机器级证书时加 -Store LocalMachine。脚本通过指纹定位证书，使用 SHA-256 为程序签名并获取 SHA-256 RFC 3161 时间戳。只有 SignTool 和 Windows Authenticode 都验证通过，且时间戳证书、签名者指纹均符合预期，才会生成签名发布包。签名失败会停止，输出目录内既有文件并非新产物。

微软说明 [SignTool 签名及验证](https://learn.microsoft.com/en-us/windows/win32/seccrypto/signtool) 和 [SmartScreen 信誉机制](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/smartscreen-reputation) 介绍了两者的区别。有效签名可验证发布者，首次发布的新文件仍可能有信誉提醒。请保持系统安全检查开启。
