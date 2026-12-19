原作者 / Original author · Zach Powers

本分支的修改使用 OpenAI Codex 完成。The changes in this fork were made using OpenAI Codex.

## 选择下载 · Choose one

| DMG | 内容 · Contents | MB |
| --- | --- | ---: |
| Whitespace-Original-0.7.dmg | 原版 · [Upstream v0.7](https://github.com/zpphxd/whitespace/releases/tag/v0.7), identical SHA-256 | 3.6 |
| Whitespace-Lite-0.7.1.dmg | 四语轻量版 · Excalifont + system fallback | 2.9 |
| Whitespace-Xiaolai-0.7.1.dmg | 四语手写版 · Excalifont + Xiaolai v3.126 | 19.7 |

**Apple Silicon · macOS 13+** · [简体中文](https://github.com/Evan23-LG/whitespace/blob/v0.7.1/README.md) · [English](https://github.com/Evan23-LG/whitespace/blob/v0.7.1/README.en.md) · [日本語](https://github.com/Evan23-LG/whitespace/blob/v0.7.1/README.ja.md) · [한국어](https://github.com/Evan23-LG/whitespace/blob/v0.7.1/README.ko.md)

## 简体中文

原版只改了下载文件名，保留上游签名。以下改动仅适用于基于 [d45c1d9](https://github.com/zpphxd/whitespace/commit/d45c1d968a411874036b0f600cb13fb3fb15a479) 的两份翻译版。

- 左侧齿轮菜单底部和菜单栏可切换简体中文、English、日本語、한국어。选择会保存，不改写白板文字。
- 轻量版在未安装时提供“字体 → 下载小赖字体…”。用“字体册”安装 [Xiaolai-Regular.ttf](https://github.com/lxgw/kose-font/releases/download/v3.126/Xiaolai-Regular.ttf) 后重启。字体版可直接混排 Excalifont 与小赖字体。
- 修复拼音预编辑、删除时的旧文字重影，以及改色后多行选框缩成一行的问题。兼容旧版保存的异常选框。
- 长文本末尾超出窗口时，光标落在双击处。首次申请焦点失败后会重试一次。修复设置菜单勾选滞后。
- 翻译版使用临时签名，未经 Apple 公证，macOS 可能阻止打开。“检查更新”使用上游 Sparkle 更新源，安装更新可能覆盖本分支的改动。三个版本共享白板和设置，请先退出并备份再切换。

## English

Lite and Xiaolai add four interface languages, live settings checkmarks, fixes for overlapping IME text and collapsed multiline selections, and better caret placement and focus recovery. Lite offers a font download in the Font menu. Install it in Font Book and restart. Both fork builds use ad hoc signatures, have no Apple notarization and check the upstream Sparkle feed. Updates may replace fork features. Quit and back up shared boards before switching. Original is the unchanged upstream DMG.

## 日本語

翻訳版は 4 言語に対応し、変換中の文字の重なり、色変更後の選択枠、カーソル位置、入力フォーカス、設定のチェック表示を修正しました。軽量版では「フォント」から Xiaolai をダウンロードし、Font Book でインストール後に再起動してください。翻訳版はアドホック署名・Apple 未公証で、開発元の Sparkle 更新を適用すると独自機能が失われる場合があります。切り替え前に終了して共有ボードをバックアップしてください。原版は開発元の DMG です。

## 한국어

번역판은 4개 언어를 지원하며 글자 조합 중 겹침, 색상 변경 후 선택 영역 축소, 커서 위치, 입력 포커스와 설정 체크 표시를 개선했습니다. 경량판에서는 글꼴 메뉴에서 Xiaolai를 받아 서체 관리자로 설치한 후 다시 시작하세요. 두 번역판은 임시 서명되었으며 Apple 공증을 받지 않았습니다. 원본 Sparkle 업데이트를 설치하면 포크 기능이 사라질 수 있습니다. 전환 전에 앱을 종료하고 공유 보드를 백업하세요. 원본은 변경하지 않은 상위 프로젝트의 DMG입니다.
