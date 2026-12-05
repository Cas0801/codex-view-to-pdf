---
name: codex-view-to-pdf
description: Export the visible macOS Codex chat interface to an image-based PDF, preserving rendered math, bubbles, font, spacing, theme, and expanded or collapsed state. Use when asked for 原样导出 Codex 聊天界面, 聊天窗口转 PDF, or a scrolling screenshot PDF.
---

# Codex 界面原样导出

使用随附的 [scripts/export.sh](scripts/export.sh) 捕获聊天滚动区并生成图片型 PDF。消息、公式及控件均来自原始画面。开始前等聊天生成结束，设置好展开状态、主题和窗口宽度。

## macOS 菜单栏快捷键

如果当前副本包含菜单栏源码，可在本目录用 `scripts/build-menu-app.sh` 编译，再打开生成的「Codex PDF.app」。首次运行，在菜单栏图标的「检查权限」里查看状态，为「Codex PDF」打开录屏和自动滚动权限。授权后退出并重新打开 App。

切到目标 Codex 聊天，等它停止生成，再按 **Control + Option + Command + P**。首次用鼠标拖出聊天正文区。保持同一 App 和窗口尺寸时，之后按快捷键会使用上次框选的窗口相对位置。布局或缩放变动时，可从菜单选择「重新框选并导出」。

默认写入「文稿/Codex PDF」，也可以在菜单更改导出文件夹。完成后使用「打开最近的 PDF」，或开启「允许导出完成通知」。菜单栏会显示当前导出进度。录制期间让 Codex 窗口保持前台和原尺寸。

## 自动捕获

需要 macOS、可用的 Swift 命令行工具，以及启动命令的终端拥有录屏及模拟滚动所需的系统权限。若 Codex 的运行环境没有这些权限，用已获授权的终端启动下列命令。执行前把两个路径换成实际绝对路径。

```sh
/path/to/codex-view-to-pdf/scripts/export.sh capture /path/to/聊天.pdf
```

可先运行 `export.sh permissions` 查看两项权限。在「系统设置 → 隐私与安全」的「录屏与系统录音」和「设备控制和数据访问」（部分版本称「无障碍」）中，授权实际运行命令的终端 App，完全退出并重新打开该终端后复查。

输出目录须存在。如果文件名已存在，脚本会自动换用带编号的文件名。启动后切回主显示器上的目标聊天，按终端倒计时依次将光标停在滚动区的左上角、右下角，无需点击。选区避开固定的页眉、输入框、浮动按钮及滚动条，并包含聊天内容两侧。捕获期间保持窗口位置和展开状态，脚本先滚到顶部，再向下捕获。选区中心应落在聊天消息上。如果聊天确实只有一屏，可在输出路径后加 `--single-screen`。

## 有序截图拼接

自动滚动受权限或界面限制时，可用 macOS 截图快捷键手动截取同一滚动区域。保持选区和窗口尺寸，每次向下滚动约三分之一屏，等画面稳定再截。

```sh
/path/to/codex-view-to-pdf/scripts/export.sh stitch /path/to/聊天.pdf /path/to/01.png /path/to/02.png /path/to/03.png
```

工具要求接缝的重叠画面存在唯一的像素匹配。出现接缝错误时，检查选区内是否有固定控件、滚动条、悬停效果、动画或重复内容，并用较小步长重截。成功后查看首尾及页间接缝。PDF 保持选区宽高比例并优先在空白处断页，连续的大段内容可能跨页。PDF 内容是图片。

自动捕获遇到接缝问题会尝试缩短滚动步长。如果仍无法确认，终端会显示失败的段号和已验证截图的目录。目录中的四位数字文件名按顺序排列，可用 `export.sh stitch` 导出已验证的部分。临时目录可能被系统清理，需要保留时请及时复制。
