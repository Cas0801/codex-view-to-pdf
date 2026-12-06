## ChatFrame

原 Codex PDF 现以 ChatFrame 发布。菜单栏 App、默认导出文件夹和 Codex Skill 已统一命名。Skill 的调用方式为 **$chatframe**。

- 下载：**ChatFrame.app**，Apple 芯片（arm64），最低 macOS 27.2。
- 签名：ad hoc，未公证。首次运行按菜单栏的「检查权限…」提示开启录屏和自动滚动权限。
- 导出：在 Codex 聊天里按 **⌃⌥⌘P**。首次拖选聊天正文，之后在同尺寸窗口中复用选区。新安装默认保存到「文稿 → ChatFrame」。
- 验证：本机重新构建、签名、ZIP 解压和 SHA-256 校验，以及命令行多屏拼接。真实聊天中的新版授权流程和快捷键仍待实测。

下载后可运行 **shasum -a 256 -c SHA256SUMS-v0.1.1.txt** 校验安装包。
