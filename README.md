# manage-the-sogou-to-regularly

清理搜狗 PDF「PDF编辑转换器」（捆绑安装的流氓软件）并防止其复活，同时把保留下来的**搜狗输入法**调成干净模式：关闭数据上传、云输入、广告推送和自动更新。

Clear out Sogou PDF (a nagware/telemetry-laden component that gets bundled with
Sogou Input Method) and stop it from coming back — while keeping the IME working,
just without the data collection, ads and silent auto-updates.

Windows 10 / 11 · PowerShell 5.1+ · 需要管理员权限

---

## 它到底干了什么

这类软件的行为不是"卸载一次就好"：

| 行为 | 表现 |
|---|---|
| **自重建** | 删掉 `AppData\Local\sogoupdf` 后，输入法的组件管理器会在几分钟内重新创建配置和关联 |
| **抢文件关联** | 静默改写 `.pdf` `.epub` `.mobi` `.caj` `.azw3` `.ofd` 的默认程序 |
| **装 shell 预览器** | 注册 `{54849B2B-...}` PDF 预览处理器，资源管理器里预览 PDF 时加载它的 DLL |
| **留后台守护** | `SGTool.exe -daemon`、`SogouCloud.exe -daemon` 常驻，监听本地端口 |
| **捆绑组件** | 附带看图（`kfastpic_sogou`）、智能助手、桌宠、游戏中心等 34MB+ 的独立目录 |

所以"卸载"必须同时处理**文件、注册表、ACL、防火墙、服务**五层，只删文件必然复发。

## 脚本在做什么

| 步骤 | 脚本 | 内容 |
|---|---|---|
| 010 | `step010_backup.ps1` | 备份所有相关注册表键 + 配置文件到 `backups\` |
| 020 | `step020_remove_pdf.ps1` | 结束进程、删除目录、卸载项、COM/预览处理器、ProgID、Windows 应用元数据 |
| 030 | `step030_tame_ime.ps1` | 输入法：关遥测/云输入/词库上传/广告/资讯推送/自动更新/捆绑组件 |
| 040 | `step040_block_reinstall.ps1` | 防复活：目录 Deny 写入 ACL、`pdfsdk.exe` Deny 执行、更新器防火墙阻断、`SogouSvc` 禁用 |
| 050 | `step050_pdf_association.ps1` | 解除抢走的文件关联，`.pdf` 指向你选定的阅读器 |
| 060 | `step060_verify.ps1` | 24 项逐条核对，输出 `reports\` 下的报告 |

## 用法

```powershell
# 全部跑一遍（会弹三次 UAC）
powershell -ExecutionPolicy Bypass -File .\run-all.ps1

# 指定 PDF 默认程序（默认自动探测 ZoteroReader / Edge / Acrobat / SumatraPDF）
.\run-all.ps1 -Handler ZoteroReader.pdf

# 保留 fastpdf_sogou / xpdf 数据目录
.\run-all.ps1 -KeepUserData
```

也可以单步运行，`step020` / `step040` 会自己请求提权：

```powershell
.\step020_remove_pdf.ps1
.\step040_block_reinstall.ps1
```

**回滚**：`.\restore.ps1`（默认用最新一次的 step010 备份；先 `-WhatIf` 看一遍再执行）。

## 输入法被改了什么

以下键写在 `%USERPROFILE%\AppData\LocalLow\SogouPY\env.ini`，并且**同时写进 `[SyncMode]` 段**——搜狗会用云端配置覆盖本地值，只在上面写 `=0` 是不够的，`SyncMode` 里那行 `AutoUpdate=remote` 才是真正的开关。

| 类别 | 键 | 值 |
|---|---|---|
| 数据上传 | `SendUserExperience` `LearnNewWord` `LearnFreq` `EnglishInput_LearnNewWord` | 0 |
| 云输入 | `CloudSwitch` `EnableCloudRequest` `EnableCloudProcessProtect` | 0 |
| 云端处理阻断 | `CloudProcessDam` | **1**（取的是反值） |
| 广告/推广 | `EnableAdsDispatch` `ShowRecomandTipIcon` `RecomandAppCnt` `EnableStatusSkinPop` `EnableImePop` | 0 |
| 附加功能 | `EnableAiPicComp` `CandWangzaiSwitch` `ShowVoiceBtn` `ShowSearchBtn` `EnableHolidayTip` `EnableAddressSearch` | 0 |
| 自动更新 | `AutoUpdate` `AutoUpdateNewVersion` `UpdateTimesToday` | 0 |

注册表 `HKCU\Software\SogouInput.store.user` 里另外关掉：`pdf_enable`、`aivoice_*`、
`ichatenable`、`gamecenterenable`、`petautorun`、`systoast_enable` 以及一批 `*statistics` 打点。

**注意**：脚本不碰输入法本身的词库和你的自定义短语，打字功能完全不受影响。

## 防复活的三层

1. **目录 ACL** — `%LOCALAPPDATA%\sogoupdf` 和 `fastpdf_sogou` 建成空目录后拒绝写入，组件管理器重建时直接被拒
2. **Deny Execute** — `Components\...\pdf\pdfsdk.exe` 禁止执行，跑不起来就无法重新注册关联
3. **防火墙 + 服务** — `PinyinUp.exe` / `SGDownload.exe` / `Install64.exe` 出站阻断且文件拒绝写入；`SogouSvc` 设为 Disabled

想撤销防护但不恢复软件：删掉 `netsh advfirewall firewall delete rule name="Block Sogou Update - ..."`，再用 `icacls` 去掉对应 Deny 项。

## 已知限制

- **`.pdf` 的 `UserChoice` 删不掉**。Windows 对 `FileExts\.pdf\UserChoice` 加了 Deny ACL 并在删除后立刻重建，ProgId 会回落成 `MSEdgePDF`。本脚本的处理是**清空其值**并把默认程序写到 `HKCU\Software\Classes\.pdf`，这是 shell 的回落路径。首次双击 PDF 时可能仍会弹一次"选择打开方式"。
- **被占用的 DLL**。看图组件的 `PicPreviewhandler.dll` 常被 `explorer.exe` 加载，删不掉时脚本会改名并登记 `PendingFileRenameOperations`，**重启后自动清除**。
- **加密的 `ComponentConfig.ini`**。安装目录里那份是加密的，脚本只改 `LocalLow` 下那份明文配置。

## 免责

脚本会修改注册表、文件 ACL、防火墙规则和服务启动类型。`step010` 会先备份，`restore.ps1` 可回滚，但仍建议你先看一眼代码再跑。仅针对 Windows 上的搜狗 PDF/输入法，不适用于其他产品。

## License

MIT
