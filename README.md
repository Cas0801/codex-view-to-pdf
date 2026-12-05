# Codex PDF

把 macOS 上的 Codex 聊天界面保存成图片型 PDF，保留数学公式、气泡、排版和展开状态。

![左侧是虚构学习对话的示意画面，右侧是同一屏经 Codex PDF 导出后渲染的页面。](assets/chat-to-pdf.png)

[下载 Codex PDF](https://github.com/Cas0801/codex-view-to-pdf/releases/latest) · [从源码构建](#从源码构建)

## 快速上手

1. 解压 Release 的 ZIP，打开 **Codex PDF.app**。点菜单栏的文档图标，选择 **检查权限…**，按提示授权。
2. 切到 Codex 并等聊天生成结束。按 **⌃⌥⌘P**（Control + Option + Command + P），首次拖选聊天正文，松开即可开始。
3. 导出完成后，从菜单点 **打开最近的 PDF**。默认保存在 **文稿 → Codex PDF**，也可以在菜单里更改导出文件夹或开启完成通知。

![三步操作示意：按快捷键，首次框选聊天正文，打开导出的 PDF。](assets/quick-start.png)

聊天和框选画面使用虚构学习对话示意。PDF 预览由本项目实际生成。真实桌面画面待补，见[截图清单](docs/capture-checklist.md)。

## 权限与选区

- 在「系统设置 → 隐私与安全」为 **Codex PDF** 开启**录屏与系统录音**和**设备控制和数据访问**（部分版本称**无障碍**）。授权后退出再重新打开 App。
- 把 Codex 窗口完整放在主显示器上。选区中心应落在正文，边缘避开固定页眉、输入框、浮动按钮和滚动条。捕获期间保持 Codex 在前台。
- 同一 App 的窗口尺寸相同时，快捷键会沿用上次选区。更换布局或缩放后，可选 **重新框选并导出**。
- PDF 保存截图像素，正文无法直接选中。接缝失败会缩小步长重试。若仍中断，菜单栏版会尝试把已确认的多屏内容保存为带 **未完成** 的 PDF，并在错误提示中给出路径。

## 从源码构建

首发包为 **Apple 芯片（arm64）**，二进制最低版本为 **macOS 27.2**，构建机为 macOS 27.2.1。App 使用临时签名（ad hoc），未使用 Developer ID 签名，也未公证。首次打开时 macOS 可能拦截，可用 Xcode 或 Swift 命令行工具从源码在本机重新构建。

    ./scripts/build-menu-app.sh
    open './Codex PDF.app'

构建脚本接受一个可选的 App 输出路径，默认在仓库根目录生成 App。

## 命令行与 Skill

    ./scripts/export.sh permissions
    ./scripts/export.sh capture "$PWD/聊天.pdf"
    ./scripts/export.sh stitch "$PWD/聊天.pdf" 01.png 02.png 03.png

命令行捕获使用终端的录屏和滚动权限。单屏聊天可在输出路径后加 **--single-screen**。要在 Codex 中用 **$codex-view-to-pdf** 调用，可把 [SKILL.md](SKILL.md) 与 scripts 目录一起安装到 **~/.agents/skills/codex-view-to-pdf**。

## 常见问题

**快捷键没反应？** 从菜单选择「导出当前 Codex 聊天」，并检查是否有其他程序占用 ⌃⌥⌘P。

**为什么先往上滚？** 工具先找到第一条消息，再向下捕获。遇到接缝问题时可能小幅回滚并重试。

**为什么报没有滚动变化？** 确认选区中心在正文。聊天只有一屏时，可以使用命令行的 **--single-screen** 或对单张截图运行 **stitch**。

本项目为独立工具。许可证待维护者确定。
