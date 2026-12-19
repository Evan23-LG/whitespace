# Whitespace v0.1.0 发布指南

本分支由维护者手动发布。工作流只创建草稿，使用临时签名，不调用上游的签名或 Sparkle 发布脚本。

1. 打开 [Actions](https://github.com/Evan23-LG/whitespace/actions)，如果页面提示工作流尚未启用，先启用。
2. 检查 [更新说明](docs/RELEASE-0.1.0.md) 和 [工作流](.github/workflows/calendar-release.yml)。将这两份文件与应用改动一起提交并推送到本仓库的 `main`。推送包含其中任一文件的变更时会触发工作流。
3. 在 Actions 查看 **Prepare Whitespace v0.1.0 draft**。它在 Apple Silicon 上运行测试、打包两份 DMG 并生成校验文件。成功后会为触发此次构建的提交创建草稿。如果错过触发或构建失败，修复后在该工作流选择 **Run workflow**，选择 `main` 重试。
4. 在 [Releases](https://github.com/Evan23-LG/whitespace/releases) 打开草稿，核对目标提交、版本说明、两个安装包和 SHA256SUMS.txt。下载三个附件到同一目录，运行 `shasum -a 256 -c SHA256SUMS.txt`，试装并确认后手动点击 **Publish release**。

已有同版本草稿或正式发布时，工作流会跳过，不会覆盖手工编辑。再次推送代码不会更新已有草稿的附件。若需重新打包，先核对并保存草稿中的手动修改，再处理旧草稿。

本地可在装有 Xcode 26 的 Apple Silicon Mac 上运行 `swift test` 和 `./scripts/package-localized.sh`。产物位于 `releases/v0.1.0/`，无需提交。校验值以对应构建为准。

---

# 上游发布流程存档 · Upstream reference only

以下为原作者的发布环境，仅供参考。上游签名身份、密钥和更新源不属于本分支。

# Releasing Whitespace

Whitespace ships as a Developer ID–signed `.dmg` with a drag-to-Applications
installer, and updates itself in the background via [Sparkle](https://sparkle-project.org).

## One-time setup (already done)

- **Signing** — the app is signed with `Developer ID Application: ZACHARY PHILIP
  POWERS (3Q5YCK6M5B)` and a hardened runtime (`make_dmg.sh`).
- **Sparkle keys** — an EdDSA key pair lives in the login Keychain. The public
  key is baked into `Info.plist` (`SUPublicEDKey`), set by `make_app.sh`.
- **Update feed** — `SUFeedURL` points at
  `https://raw.githubusercontent.com/zpphxd/whitespace/main/appcast.xml`, so the
  committed `appcast.xml` in this repo *is* the live feed.

## Cutting a release

Bump the build number every time (Sparkle compares `CFBundleVersion`):

```sh
WS_VERSION=0.2 WS_BUILD=2 ./make_release.sh
```

This builds a signed `releases/Whitespace-0.2.dmg` and updates `appcast.xml`
(EdDSA-signed enclosure, download URL pointing at the GitHub Release asset).

Then publish — **both** steps, or clients won't see the update:

```sh
gh release create v0.2 releases/Whitespace-0.2.dmg \
  --repo zpphxd/whitespace --title "Whitespace 0.2" --notes "What changed…"

git add appcast.xml && git commit -m "release v0.2" && git push
```

Users on an older build get a Sparkle prompt within a day (or via **Check for
Updates…** in the menu), download the new DMG, and it installs in place.

## Notarization (required for clean downloads)

Developer ID signing alone is NOT enough for downloads: Gatekeeper shows
“Apple could not verify Whitespace is free of malware” for any unnotarized
app that came from the internet. `make_release.sh` notarizes + staples the DMG
automatically **if** a notarytool keychain profile exists.

Set it up once (needs an app-specific password from
appleid.apple.com → Sign-In & Security → App-Specific Passwords):

```sh
xcrun notarytool store-credentials whitespace-notary \
  --apple-id you@example.com --team-id 3Q5YCK6M5B --password <app-specific-pw>
```

After that every `./make_release.sh` run notarizes before generating the
appcast (ordering matters — stapling changes the DMG, so the Sparkle signature
is computed on the final stapled file). If the profile is missing, the script
warns loudly and produces an unnotarized DMG.

## Notes

- The build is currently **arm64-only** (the appcast advertises
  `arm64`). To support Intel Macs, produce a universal binary
  (`swift build --arch arm64 --arch x86_64`) before packaging.
- `appcast.xml` is the only distribution file committed to the repo; DMGs and
  the generated background are git-ignored and live on GitHub Releases.
