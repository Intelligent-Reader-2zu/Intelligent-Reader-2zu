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
- 好友页支持发现设置、用户名/邮箱搜索、好友申请、好友管理和屏蔽。
- 消息页支持一对一文字聊天、REST 历史补拉、未读数量和经 JWT 鉴权的 WebSocket 实时送达。
- 笔记菜单可将已同步笔记分享给好友；“分享给我的”只读显示所有者最新版本、更新时间及 30 天授权状态，revision 更新后提示接收方。分享笔记不会写入个人笔记 SQLite 或 outbox。

好友、聊天与分享 API 由 Spring Boot 提供，客户端仍使用 Django access token；运行前需启动 Django、Spring Boot 和共享 PostgreSQL。社交数据只存在服务端 `social` schema，客户端目前不持久化社交缓存。关闭应用后需要重新登录；WebSocket 握手不自动刷新已过期 access token，需重新登录后重连。

## 服务端配置

默认 API 地址为桌面端/iOS 上的 `http://127.0.0.1:8000`，Android 模拟器使用 `http://10.0.2.2:8000`。实体手机的 `127.0.0.1` 指向手机自身，需用服务端局域网 IP 覆盖。Spring API 地址同理。可通过 `API_BASE_URL` 与 `SPRING_API_BASE_URL` 覆盖：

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

双机局域网运行时，构建必须显式设置两项服务地址，并将完整 Release 目录（而非单个 exe）复制到另一台 Windows 主机：

```powershell
D:\flutter\bin\flutter.bat build windows --release `
  --dart-define=API_BASE_URL=http://<服务端局域网IP>:8000 `
  --dart-define=SPRING_API_BASE_URL=http://<服务端局域网IP>:8001
```

## 验证

```powershell
D:\flutter\bin\flutter.bat analyze
D:\flutter\bin\flutter.bat test
D:\flutter\bin\flutter.bat build windows --release
```

登录令牌当前仅保存在应用内存中，关闭应用后需要重新登录；本地笔记与待同步操作保存在 SQLite，不会因此丢失。

## 各平台准备

- **Windows**：Flutter SDK、Visual Studio 2022 的 Desktop development with C++ 和 Windows SDK。本机已有 Windows Release 构建基础。
- **Android**：Android Studio、Android SDK Platform/Build Tools、Platform Tools（ADB）及模拟器或实体设备。本机 Flutter doctor 已检测到 Android SDK 36 和 JDK；尚未连接 Android 设备。Debug 构建允许本地 HTTP，Release 应配置 HTTPS。实体设备使用服务端 IP，例如：

```powershell
D:\flutter\bin\flutter.bat run -d <device-id> `
  --dart-define=API_BASE_URL=http://<服务端局域网IP>:8000 `
  --dart-define=SPRING_API_BASE_URL=http://<服务端局域网IP>:8001
```

- **iOS 与 macOS**：需要 macOS 主机、Xcode（含 Command Line Tools）和 CocoaPods。项目已补充 Podfile；iOS 文件选择使用 Apple UTI，Markdown 导出通过系统分享菜单，可选择“存储到文件”。局域网明文 HTTP 例外仅限本地网络；正式发布应使用 HTTPS。实体 iPhone/iPad 还需要 Apple 开发者签名与 provisioning profile。
- **Linux**：需要 Linux 主机及 Flutter Linux 桌面依赖。Ubuntu/Debian 可安装 `clang cmake ninja-build pkg-config libgtk-3-dev`，再运行 `flutter doctor` 和 Linux 构建。GTK 3 是桌面 runner 的系统依赖。

本机当前没有 Xcode/CocoaPods 或 Linux 编译工具，因此不能在 Windows 上验证 iOS、macOS 和 Linux 构建；Android SDK 已安装，但仍需准备/连接设备。Android/iOS 导出的 Markdown 会调起系统分享面板，文件可交给 Files/其他目标保存；桌面端仍使用原生保存对话框。
