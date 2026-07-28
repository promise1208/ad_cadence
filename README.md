# Allegro / Altium PCB 一键转换器

这个工具在 Windows 上完成单个 PCB 文件的双向转换：

- Cadence Allegro `.brd` 转 Altium Designer `.PcbDoc` 和 `.PrjPcb`
- Altium Designer `.PcbDoc` 转 Cadence Allegro `.brd`

已经在 Altium Designer 20.0.13 和 Cadence SPB 16.6 上完成真实板卡验证。程序会在每台电脑上重新检测安装路径和版本，不依赖开发电脑的固定路径。

## 使用方法

双击 `Convert-PCB.cmd` 后选择一个 `.brd` 或 `.PcbDoc` 文件，也可以把文件直接拖到 `Convert-PCB.cmd` 上。

命令行用法：

```powershell
.\Convert-PCB.cmd "D:\PCB\main.brd"
.\Convert-PCB.cmd "D:\PCB\main.PcbDoc"
```

首次使用或修复助手文件：

```powershell
.\Install-Helpers.cmd
```

程序会自动选择受支持的兼容配置，并把本项目编写的 Altium 脚本模板和配置安装到：

```text
%LOCALAPPDATA%\AdCadenceConverter\<兼容配置编号>\
```

不会向 Altium 或 Cadence 安装目录复制文件，也不会复制厂商 DLL、EXE、许可证或安装包。

反向转换会校验 Windows 的 `DXPProcess` 注册处理程序必须指向所选 Altium 版本。多版本电脑如果默认 DXP 处理程序指向另一个版本，程序会停止并给出两个路径，而不会让其他版本静默执行。

## 软件要求

当前已验证组合：

- Altium Designer 20，包含 Allegro 导入器、Output Job 适配器和 IPC-2581 扩展
- Cadence Allegro SPB 16.6，包含 `allegro.exe`、`extracta.exe` 和 `ipc2581_in.exe`
- Windows PowerShell 5.1

不需要安装 PADS。本工具不能自动安装或授权 Altium/Cadence 商业软件；如果电脑上缺少软件或厂商转换组件，会报告准确的缺失项，需要通过正版安装程序或公司软件中心安装/修复。

Altium Designer 20 是当前完成真实板卡验证的版本。Altium Designer 21 及以上版本在所需组件完整、Cadence 版本仍为 16.6 时会按实验性兼容模式运行，并显示未经实际验证的警告；必须在目标软件中执行 DRC 并核对转换结果。Altium Designer 19 及以下版本不会使用该兼容配置。

安装路径也可以显式指定：

```powershell
.\Convert-PCB.ps1 "D:\PCB\main.brd" -AltiumPath "C:\EDA\Altium\AD20" -CadencePath "D:\EDA\Cadence\SPB_16.6"
```

也可以填写 `config\settings.json` 中的 `AltiumPath` 和 `CadencePath`。

## 输出文件

每次转换都会新建目录，绝不覆盖源文件：

```text
<源文件目录>\Converted\<源文件名>-<时间>\
  转换后的 PCB 文件
  conversion.log
  conversion-report.json
  work\
    中间文件和 Altium 导出状态报告
```

报告记录源文件和输出文件的 SHA-256、软件版本与路径、兼容配置、中间文件、警告和失败阶段。转换结束时还会重新计算源文件哈希，源文件发生变化就不会报告成功。

## 转换路线和限制

`.brd` 到 Altium 使用 Cadence `extracta.exe` 生成 Allegro ASCII 视图，再调用 Altium Allegro 导入向导。

`.PcbDoc` 到 Allegro 使用 Altium Output Job 生成 IPC-2581 Revision B，再由 Cadence `ipc2581_in.exe` 导入。IPC-2581 能携带层叠、网络、元件和铜皮等制造数据，但不同 EDA 的专有约束、差分规则、阻抗规则或特殊对象不保证完全等价。

为避免导出 Altium 会话中尚未保存的编辑，程序先对磁盘源文件创建并校验任务副本，再通过 ASCII 暂存路径驱动旧版 DelphiScript；IPC 和诊断文件随后复制回任务目录。Cadence 输出必须包含完成标记，并通过 `extracta` 再解析；Altium 输出也会由所选版本重新打开。

所有转换结果都必须在目标软件中执行 DRC，并重点比较层叠、网络、元件数量、铜皮、过孔、差分对和约束。Cadence 16.6 对某些零长度线段会记录警告，程序会保留完整日志并在报告中汇总数量。

## 退出码

- `0`：转换成功
- `1`：转换阶段失败
- `2`：软件环境或厂商组件不满足要求
- `3`：已有另一个转换任务运行

## 测试

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-Tests.ps1
```
