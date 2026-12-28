<img src="AppScope/resources/base/media/novel_forge_icon.png" width="88" alt="NovelForge">

# NovelForge

NovelForge 是一个面向 Android 和 HarmonyOS 的中文 AI 小说创作工具。可以直接聊天，也可以导入 TXT、人物卡和世界卡，从同一部小说开出多条独立的故事线。

[中文操作手册](docs/usage-guide.md) · [Android 构建与测试](android/README.md) · [人物卡与世界卡示例](cards/generators/使用说明.txt)

## 第一次使用

1. 在「设置 → 我的 AI → 添加 AI」选择服务商或自定义兼容接口，填入自己的 API Key 和模型名称，保存并使用。
2. 在「直聊」发送一条消息，确认连接可用。从左上角侧栏可以切换直聊记录。
3. 打开「写故事」，选择人物和叙述视角，或者[导入 TXT 并创建分支](docs/usage-guide.md#guide-7)。不同分支各自保存剧情进度。

故事中可以检索原文、查看记忆和资料来源、调整文风，或从指定消息重写和回退。应用内的「设置 → 操作手册」可以离线查看。

**数据与费用**：小说、卡片和会话保存在设备上。使用联网生成、资料整理或生图时，应用会把对应的请求内容（可能包括选取的原文和历史对话）发给你配置的服务商。服务商可能按用量计费。仓库不提供 API Key、模型权重或小说正文。

## 从源码构建

请获取整个仓库。Android 构建会读取 `entry/` 下的页面、业务逻辑与资源；只下载 `android/` 不能完成构建。

### Android 11 及以上

准备 JDK 17、Node.js 24、Android SDK Platform 35 和 Build Tools 35.0.0，配置 `ANDROID_HOME`。在仓库根目录用 PowerShell 执行：

```powershell
cd android
npm.cmd ci
.\gradlew.bat :app:assembleDebug
```

输出为 `android/app/build/outputs/apk/debug/app-debug.apk`，用于本地调试。Android 版由 Kotlin 托管 WebView，构建时将共享页面转换为 Vue 3 资源，无需安装 DevEco Studio。详见 [Android 说明](android/README.md)。

### HarmonyOS 6.1.1（API 24）

使用 DevEco Studio 打开仓库根目录，安装对应 SDK 和原生工具链，完成依赖同步。选择 `entry` 模块，按本地环境配置调试签名后运行。不要提交签名配置、证书或密码。

默认构建不需要模型文件。可选的 GGUF 实验模块在缺少 llama.cpp 源码时使用占位实现。需要编译该模块时，在根目录执行 `python tools/prepare-edge-llama.py` 下载并校验指定版本的源码，再重新构建。参见[第三方声明](entry/src/main/resources/rawfile/third-party/gguf-notices.txt)。

## 参与开发

- `entry/src/main/ets/`：页面、故事逻辑、模型连接与资料检索。改动共享页面后请同时检查 Android 适配。
- `android/web/` 和 `android/app/src/`：页面转换、WebView 适配和 Android 平台实现。
- [本地上下文桥接工具](tools/novelforge-context-bridge/README.md) 是独立的可选工具，两端应用均不依赖它启动。

在 `android/` 下执行 `npm.cmd run build` 和 `npm.cmd test -- --routes`，可用模拟回包在浏览器中验证主要流程和页面，无需真实模型密钥。测试不能替代真机验证。

报告问题时请提供系统版本、复现步骤、预期和实际结果。使用虚构的短文本复现，提交前检查截图与日志，移除密钥、个人资料和私有对话。

## 许可证

NovelForge 采用 [MIT 许可证](LICENSE)。第三方组件遵循各自的许可证，详见[第三方声明](entry/src/main/resources/rawfile/third-party/gguf-notices.txt)。
