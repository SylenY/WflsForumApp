# 武外茶馆 App

武汉外国语学校学生论坛「武外茶馆」（[forum.wflswiki.com](https://forum.wflswiki.com)）的原生客户端，iOS / macOS / Android 三端，全部原生技术栈，**无 WebView**。

- **iOS / macOS**：SwiftUI，零第三方依赖（`TeaHouse/` + `TeaHouse.xcodeproj`）
- **Android**：Kotlin + Jetpack Compose + Material 3（`Android/`，详见 [Android/README.md](Android/README.md)）

## 功能

- 讨论列表（排序 / 板块筛选 / 搜索）、帖子详情、发帖与回复、Markdown 编辑、图片与附件上传
- 点赞、投票（含投票帖创建与参与）、关注、举报、帖子管理（按权限显示）
- 匿名板块「猜猜我是谁」原生别名显示
- 私信与通知、实时更新（前台）
- 登录 / 注册、学生认证提交、个人资料与徽章、排行榜、用户目录
- 茶馆说书人 AI 助手（流式回答、Markdown / LaTeX、历史对话）
- 管理员功能（认证审核、举报处理、论坛管理等，按权限显示）

## 构建

### iOS / macOS

用 Xcode 打开 `TeaHouse.xcodeproj` 即可。打包未签名 IPA + macOS App：

```bash
./Scripts/release.sh
```

产物为仓库根目录的 `武外茶馆.ipa`（未签名）与 `武外茶馆.app`（macOS，ad-hoc 签名）。

### Android

```bash
cd Android
./gradlew :app:assemblePreview :app:assembleRelease
```

需要 JDK 21 与 Android SDK 35，SDK 路径通过 `ANDROID_HOME` 或 `local.properties` 指定。

## 安装

- **iOS**：Release 里的 IPA 未签名，需用 AltStore / SideStore 或自己的证书重签后安装。
- **macOS**：`武外茶馆.app` 为 ad-hoc 签名，首次打开如被拦截，在「系统设置 → 隐私与安全性」中允许。
- **Android**：APK 使用调试证书签名，可直接安装；换签名版本无法覆盖安装，需先卸载旧版。

## 已知限制

- 未接入系统后台推送（APNs / FCM），实时更新仅在前台有效。
- 未签名 IPA 无法直接安装，必须重签。

## 下载

最新版安装包见 [GitHub Releases](https://github.com/SylenY/WflsForumApp/releases/latest)：iOS 未签名 IPA、Android APK、macOS App。

## 版本历史

见 [CHANGELOG.md](CHANGELOG.md)。

## 相关站点

- 论坛：https://forum.wflswiki.com
- 武外梗百科：https://wflswiki.com
