## Whitespace 融合版 v0.1.0 · 白板年历与节日订阅

这是整合 Whitespace 与 Big Desktop Calendar 后的首个独立版本，版本号从 v0.1.0 开始。

**macOS 14 或更高版本 · Apple Silicon · 0.1.0 (8)**

[查看中文界面和操作指南](https://github.com/Evan23-LG/whitespace/blob/main/README.md) · [English](https://github.com/Evan23-LG/whitespace/blob/main/README.en.md) · [日本語](https://github.com/Evan23-LG/whitespace/blob/main/README.ja.md) · [한국어](https://github.com/Evan23-LG/whitespace/blob/main/README.ko.md)

### 选一个安装包

| 文件 | 字体 |
| --- | --- |
| `Whitespace-Xiaolai-0.1.0.dmg` | 推荐中英文混写。内置小赖字体和 Excalifont。 |
| `Whitespace-Lite-0.1.0.dmg` | 内置 Excalifont，中日韩文字默认使用系统回退字体。可在应用内下载小赖字体。 |

两版功能相同，均使用临时签名，未经 Apple 公证，macOS 可能阻止打开。用 `shasum -a 256 文件名.dmg` 核对同页的 `SHA256SUMS.txt`，再打开磁盘映像，将 Whitespace 拖到「应用程序」。

**升级前**请退出应用，备份 `~/Library/Application Support/Whitespace/`。预览版和正式版共用原来的工作区。旧版保存白板时可能丢失日历内容。应用内「检查更新」仍连接上游 Sparkle，建议从本仓库的 Releases 获取本分支更新。

### 在白板上安排一年

- 点顶部日历图标添加年历。拖动调整位置，拖边角等比缩放。双击或选中后按 Return 编辑，点击日期写备注，横拖创建跨天日程。
- 按住 Shift 悬停预览安排。按 Esc 或点日历外结束编辑，顶部工具栏和「桌面」按钮会隐藏。导出 PNG 可保留日历外观。
- 按需显示未来七天、倒计时、年度进度和便签。可对齐周末，或用热力图查看忙碌程度。
- 右键打开设置，选择 8 套主题、调整透明度。自动文字颜色会考虑背景与壁纸亮度，也可手动指定深色或浅色。

### 节日与界面语言分开设置

- 保留美国原版贴纸。每张年历可独立选用 Apple 中国大陆、美国、日本、韩国节日源，或订阅公开的 HTTPS / webcal ICS 链接。切换中、英、日、韩界面时，节日名称保留来源语言。
- 加载时检查缓存，超过 24 小时尝试更新，也可手动刷新。断网时保留上次同步结果。节日和调休以来源公布的数据为准。
- 自定义源支持全天事件和常见按年重复规则。同一台 Mac 共用一个自定义链接，请勿填写含私人凭证的链接。

### 白板编辑改进

恢复中英文手写体，减少输入法组字、换行时的文字跳动和残影。缩放和平移期间复用日历快照。拖动年历时保持原有内容和字色，松手后再根据新位置检查背景亮度，减少重复扫描白板造成的停顿。预览版和正式版互斥运行，避免并发写入同一工作区。

---

## Editable year calendars and holiday feeds

This fork starts its own version series at v0.1.0, bringing Big Desktop Calendar into Whitespace.

**Apple Silicon · macOS 14+**. Choose Xiaolai for bundled Chinese handwriting or Lite for a smaller download with optional Xiaolai installation. Both include Excalifont. These ad hoc signed builds are not notarized. Check your DMG against `SHA256SUMS.txt` before installing.

- Add a calendar from the toolbar. Double-click to edit notes and drag across dates to plan multi-day events. Hold Shift to preview a day. Esc hides the editing controls. Export as PNG to preserve the layout.
- Customize eight themes, opacity, adaptive text contrast, upcoming events, countdowns, sticky notes, year progress and the activity heatmap.
- Keep the original US stickers or select an Apple holiday feed for China mainland, the US, Japan or South Korea. Interface language changes leave holiday names intact. Public ICS subscriptions support all-day events and common yearly rules. Custom calendars share one URL per Mac. Cached holidays stay available offline.
- Smoother zooming, more stable multilingual text entry and improved handwriting support.

Quit and back up `~/Library/Application Support/Whitespace/` before upgrading. The preview and regular app share one workspace. Older builds may discard calendars on save. Sparkle still points upstream. Use this fork’s Releases for updates.
