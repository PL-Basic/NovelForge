# NovelForge Android

Android 11（API 30）及以上，包名 `cn.novelforge.app`。需要可用的 Android System WebView，前端按 Chromium 89 目标构建。APK 自带页面与资源，模型及云端生图需要用户自行配置 HTTPS 服务。Android 有独立的数据目录，安装不会自动带入鸿蒙设备上的小说、会话或密钥。

## 构建与安装

在仓库根目录保留 `entry/` 和 `android/` 两个目录。准备 JDK 17、Node.js 24、Android SDK Platform 35 和 Build Tools 35.0.0。在 Android Studio 打开 `android/` 或配置 `ANDROID_HOME`。在 PowerShell 运行：

```powershell
cd android
npm.cmd ci
.\gradlew.bat :app:assembleDebug :app:lintDebug
adb devices
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

调试包仅用于体验。正式发布需要单独配置签名。首次启动从「添加 AI」设置服务商和密钥，操作说明在「设置 → 操作手册」。

## 移植方式

- Kotlin Activity 托管本地 WebView。`web/build.mjs` 读取鸿蒙 `main_pages.json`，将当前项目用到的 ArkUI 写法转换为 Vue 3 渲染函数。`web/ui.js`、`navigation.js` 处理组件、状态、路由和弹窗。共享业务逻辑仍在 `../entry/src/main/ets/`，不需要运行鸿蒙环境。这个适配器只覆盖本项目使用的语法，新增 ArkUI 控件需同步适配。
- `web/platform.js`、`storage.js`、`keys.js` 连接 Kotlin 的 `ForgeBridge`、`Storage`。数据库使用独立线程上的 Android SQLite，密钥由 Android Keystore 加密，联网使用 OkHttp，导入和导出使用系统文件选择器，朗读依赖系统语音引擎。
- `app/build/port-inventory.json` 为构建生成的页面和依赖清单。当前覆盖 43 个正式页面、239 个 ArkTS 模块。未接入页面的鸿蒙端侧推理实验、基准测试及未引用服务不包含在安卓应用内。

## 验证

```powershell
npm.cmd run build
npm.cmd test -- --routes
.\gradlew.bat :app:testDebugUnitTest
```

浏览器测试默认用 Windows Edge，可设置 `CHROME_PATH` 指向 Chromium 可执行文件。测试用 Node SQLite、模拟文件选择、密钥和模型回包，检查人物与世界卡、故事重开、会话隔离、模型配置、操作手册、TXT 索引、移除后继续整理与恢复记录；逐页检查页面名称和非空首屏。测试用路由访问点仅在本地测试服务器中注入。Robolectric 在 API 30 上验证 SQLite 的参数类型、回滚和重新打开。离线构建可用 `-PtestSdkDir=绝对目录` 指定 Robolectric 预下载的 instrumented SDK JAR 目录。

本次已通过构建、APK 签名校验、上述浏览器与数据库测试。没有连接安卓真机，软件模拟器未能启动。尚未在安卓系统内实测启动、键盘和返回手势、系统选文件、Keystore、朗读及真实模型和生图服务。首屏检查不代表所有按钮都已实测。
