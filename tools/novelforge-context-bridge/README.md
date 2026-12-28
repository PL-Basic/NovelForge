# NovelForge Context Bridge

这是一个独立运行的本地内容桥接工具。它不绑定任何一家模型服务，也不会自动切换模型、自动重试或加入额外的说教内容。其他软件或网页只需要把请求发送到：

```text
http://127.0.0.1:8787/v1/chat/completions
```

它会把 `novelforge.worldbook`、`novelforge.branch`、`novelforge.selected_context` 和 `novelforge.scene` 整理进 system 消息，再转发到本地配置的上游聊天兼容接口。上游 Key 只读取 `bridge.config.json`，不会从浏览器请求中接收，也不会返回给调用方。

先复制示例配置。`baseUrl` 适合大多数兼容聊天接口；如果服务商给的是完整地址，就填写 `endpoint`。`authHeader` 和 `authPrefix` 可以适配不同的鉴权方式：

```powershell
Copy-Item bridge.config.example.json bridge.config.json
```

然后只在 `bridge.config.json` 填写自己的上游地址、Key 和模型，再运行：

```powershell
npm start
```

请求可以这样写：

```json
{
  "model": "bridge",
  "stream": true,
  "messages": [
    { "role": "user", "content": "继续当前场景。" }
  ],
  "novelforge": {
    "profile_id": "default",
    "worldbook": "世界观与原作资料",
    "branch": "当前分支已经发生的事件",
    "selected_context": ["与本轮相关的人物资料"],
    "scene": "当前场景状态"
  }
}
```

只想检查整理后的请求，可以调用 `POST /v1/prepare`；真正发送时调用 `/v1/chat/completions`。这个路径只是通用的聊天请求格式，不代表必须使用 OpenAI 服务。服务默认只监听 `127.0.0.1`，需要局域网访问时再设置 `NOVELFORGE_BRIDGE_HOST`，并建议同时设置 `NOVELFORGE_BRIDGE_KEY`。
