# 武外茶馆 Android

原生 Kotlin、Jetpack Compose 和 Material 3。最低 Android 8.0（API 26），目标 Android 15（API 35）。应用 ID 为 com.wflswiki.teahouse。

## 本机构建

在本目录使用 JDK 21 和 Android SDK 35。通过 ANDROID_HOME 或未纳入版本管理的 local.properties 指定 SDK。项目自带 Gradle Wrapper。

    ./gradlew :app:testDebugUnitTest :app:lintDebug
    ./gradlew :app:connectedDebugAndroidTest
    ./gradlew :app:assemblePreview :app:assembleRelease

可安装的本地测试包位于 app/build/outputs/apk/preview/app-preview.apk，关闭调试并使用本机 Android 调试证书。仅用于试用。未签名的 app/build/outputs/apk/release/app-release-unsigned.apk 需用发布密钥签名后才能安装。换签名后无法直接覆盖安装旧版本。

## 功能与验证范围

- 茶馆提供板块、搜索、关注、发帖、回复、附件、投票和按权限显示的帖子操作。首页按筛选条件在内存中缓存两分钟，手动刷新、账号切换或内容变更会使缓存失效。
- 说书人使用茶馆登录态，支持流式回答、Markdown、行内与独立 LaTeX、附件、历史对话和用量显示。
- 消息页分为私信和通知。支持聊天气泡、查看历史、发信、已读、删除和前台实时更新。未接入系统后台推送。
- 我的页面提供登录、注册、认证、资料、偏好和账号安全设置。审核员可以处理授权范围内的认证和举报。管理员有论坛管理与说书人管理入口，包括权限、扩展、审计和教材。各扩展可用项以服务器配置为准。

本地单元测试和界面测试使用模拟接口。Android 15 模拟器还运行共享界面测试及软键盘测试。发帖、后台配置写入、举报操作和教材索引重建等流程使用模拟接口验证，避免对线上内容产生影响。

真实服务联调由 `LiveServiceTest` 控制。默认跳过，只有调试版私有文件目录里存在 `files/android-live-fixture.json` 才运行。需要准备五个可清理的临时账号，角色为 member、student、peer、moderator 和 admin。凭据仅注入测试设备，不纳入源码或安装包。测试覆盖登录、Keystore 续登、权限、说书人授权、临时账号间的私信和 WebSocket 实时送达，以及说书人的附件、流式回答和历史操作。测试后应删除设备上的凭据、临时账号和测试数据。
