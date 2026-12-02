# 智能笔记助手客户端

Flutter 客户端支持本地 Markdown 笔记，并通过 Django 同步 API 在设备间同步。

## 当前功能

- 账号注册、登录、令牌刷新和退出登录。
- 笔记按账号隔离保存在本地 SQLite。
- 新建、编辑、软删除 Markdown 笔记；标题与正文分别存储。
- SQLite outbox 持久保存待发送操作；网络中断或应用重启后可用相同操作 ID 重试。
- 登录后自动尝试同步，也可在笔记页手动同步。
- 按 Django 游标 API 分页拉取变更；本地修改与远端修改冲突时保留两份内容并暂停自动重试。
- 冲突菜单支持明确选择保留本地版本，或采用云端版本。若云端已删除笔记，保留本地内容会另存为新笔记。
- 已登录用户可在编辑器请求 AI 摘要/关键词建议；结果需预览并确认插入，再手动保存笔记。

## 服务端配置

默认 API 地址为 Windows、macOS、Linux 上的 `http://127.0.0.1:8000`，Android 模拟器使用 `http://10.0.2.2:8000`。可通过 `API_BASE_URL` 覆盖：

```powershell
D:\flutter\bin\flutter.bat run --dart-define=API_BASE_URL=http://127.0.0.1:8000
```

AI API 默认连接本机 Spring Boot `http://127.0.0.1:8001`（Android 模拟器为 `http://10.0.2.2:8001`），可通过 `SPRING_API_BASE_URL` 覆盖，例如：

```powershell
D:\flutter\bin\flutter.bat run `
  --dart-define=API_BASE_URL=http://127.0.0.1:8000 `
  --dart-define=SPRING_API_BASE_URL=http://127.0.0.1:8001
```

同步写入仍由 Django 的 `POST /api/v1/sync/push/` 负责，拉取使用 `GET /api/v1/sync/pull/`。Spring Boot 的同步接口仍只读；AI endpoint 单独提供推理适配，不修改笔记或同步数据。当前没有配置真实模型 provider，因此按钮请求会显示“AI 模型尚未配置”；接入真实云端或本地模型后才会生成内容。

## 验证

```powershell
D:\flutter\bin\flutter.bat analyze
D:\flutter\bin\flutter.bat test
```

登录令牌当前仅保存在应用内存中，关闭应用后需要重新登录；本地笔记与待同步操作保存在 SQLite，不会因此丢失。
