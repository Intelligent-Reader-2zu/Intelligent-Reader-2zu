# Spring Boot 服务端

Spring Boot 与 Django 共用 PostgreSQL 和 Django 签发的 JWT。Django 继续唯一写入账号、个人笔记和目录同步数据；Spring Boot 提供 AI 接口、只读同步查询，并独占好友、聊天与定向笔记分享的 `social` schema 写入。

## 当前范围

- Java 21 + Spring Boot 3.5
- 健康检查、JWT 当前账号查询和个人同步数据只读拉取
- `POST /api/v1/ai/notes/summary/` 通过 provider 接口生成摘要/关键词建议；不保存笔记
- `POST /api/v1/ai/notes/edit/` 按用户指令返回完整的标题和 Markdown 候选稿；不保存或覆盖笔记
- 好友发现/申请/删除/屏蔽，好友一对一文字聊天，以及 30 天、可撤销的只读笔记分享
- 聊天历史和消息写入 PostgreSQL；WebSocket 在事务提交后推送，断线后由 REST 历史补拉
- 分享读取当前 Django 笔记版本；`social.shared_note_views` 按接收者记录最近查看 revision 并返回更新提示状态
- Flyway 只管理独立的 `social` schema；不得修改 Django 所有的账号和个人笔记表
- 默认仅监听本机 `127.0.0.1:8001`，避免与当前 Django `8000` 冲突且不暴露到局域网

当前社交接口使用 `/api/v1/social/`。用户名/邮箱搜索为不区分大小写的精确匹配，查询长度 3..254，最多返回 20 个用户名，不回显邮箱。首版尚未配置搜索、消息发送或 WebSocket 建连限流；部署前必须补齐。好友删除保留既有分享和历史会话，但禁止继续发送新消息；屏蔽会撤销双方现有分享并停止联系。

### 社交接口

- `GET/PUT /api/v1/social/preferences/`：读取/更新账号发现开关。
- `GET /api/v1/social/users/search/?query=...`：精确搜索用户名或邮箱。
- `GET /api/v1/social/friends/`、`DELETE /api/v1/social/friends/{friendId}/`：好友列表与删除。
- `GET/POST /api/v1/social/friend-requests/`：查询或发送好友申请；子路径 `/{requestId}/accept|reject|cancel/` 处理申请。
- `GET /api/v1/social/blocks/`、`POST/DELETE /api/v1/social/blocks/{userId}/`：屏蔽与解除屏蔽。
- `POST /api/v1/social/conversations/`、`GET /api/v1/social/conversations/`：创建/列出好友会话。
- `GET/POST /api/v1/social/conversations/{conversationId}/messages/`：分页读取/幂等发送消息；`PUT .../{conversationId}/read/` 更新本人的未读游标，不向对方提供已读提示。
- `POST /api/v1/social/shares/`、`GET .../shares/sent/`、`GET .../shares/received/`：创建或查询分享；`GET .../shares/{shareId}/note/` 读取最新只读版本，`DELETE .../shares/{shareId}/` 撤销。
- `GET /api/v1/social/ws/`：携带 `Authorization: Bearer <access-token>` 完成 WebSocket 握手。默认 Origin 配置为 `*`，部署时通过 `SMARTNOTE_WEBSOCKET_ALLOWED_ORIGINS` 限定可信客户端来源。

AI 默认关闭。摘要和笔记修改共用 `AiProvider`；可启用 OpenAI-compatible Chat Completions provider，也可继续保持未配置状态。未配置或模型暂不可用时返回 HTTP 503，不会生成模拟结果。编辑接口只返回候选稿，客户端必须先预览并由用户点击“应用到编辑器”；之后仍需用户手动保存，保存操作沿用 SQLite/outbox/Django 同步流程。模型密钥只配置在 Spring Boot 服务端，不进入 Flutter 客户端。启用模型后，标题、正文和本次指令会发送到所配置的模型端点；请先确认模型服务及其数据处理政策。

在启动 Spring Boot 的同一个 PowerShell 会话中设置模型连接（示例为本机 Ollama；地址和模型名按本机实际配置调整），然后启动服务：

```powershell
$env:SMARTNOTE_AI_ENABLED = "true"
$env:SMARTNOTE_AI_BASE_URL = "http://127.0.0.1:11434/v1"
$env:SMARTNOTE_AI_MODEL = "qwen2.5:7b"
$env:SMARTNOTE_AI_API_KEY = ""
.\mvnw.cmd spring-boot:run
```

也可将兼容服务的 API 根地址配置为 `SMARTNOTE_AI_BASE_URL`，将其访问令牌配置为 `SMARTNOTE_AI_API_KEY`。例如通过 Open WebUI 调用时，需先在 WebUI 中确认已添加可用模型并创建 API key；仅容器健康并不表示模型已就绪。`SMARTNOTE_AI_BASE_URL` 是 API 根地址，不包含 `/chat/completions`，Spring 会补上该路径。

Open WebUI 的本机示例：

```powershell
$env:SMARTNOTE_AI_ENABLED = "true"
$env:SMARTNOTE_AI_BASE_URL = "http://127.0.0.1:3000/api"
$env:SMARTNOTE_AI_API_KEY = "<Open WebUI 中创建的 API key>"
$env:SMARTNOTE_AI_MODEL = "<WebUI 中可用的模型 ID>"
.\mvnw.cmd spring-boot:run
```

## 运行

需要 Java 21。项目自带 Maven Wrapper，首次运行会自动下载 Maven 3.9.11。先在 `工作区\服务器实现` 启动 PostgreSQL：

```powershell
docker compose up -d db
```

然后在本目录运行测试并启动服务：

```powershell
.\mvnw.cmd test
.\mvnw.cmd spring-boot:run
```

默认数据库连接为本机 PostgreSQL `127.0.0.1:5433/smartnote`，使用现有 Compose 的本地开发账号。也可以通过 `SPRING_DATASOURCE_URL`、`SPRING_DATASOURCE_USERNAME`、`SPRING_DATASOURCE_PASSWORD` 覆盖。不要把开发账号密码用于公开部署。

Spring 使用与 Django 相同的 `DJANGO_SECRET_KEY` 验证 HS256 访问令牌；默认开发密钥与 Django 本地默认值一致。若 Django 配置了自定义密钥，启动前也要在当前 PowerShell 会话设置相同的 `$env:DJANGO_SECRET_KEY`。

若确需从实体设备访问，可在受信任的本地网络中设置 `$env:SERVER_ADDRESS="0.0.0.0"` 后再启动；测试结束后关闭该服务。

检查接口：

```powershell
curl.exe -i http://127.0.0.1:8001/api/v1/health/
```

数据库可用时健康接口返回 HTTP 200 和 `{"status":"ok","database":"ok"}`；不可用时返回 HTTP 503 和 `{"status":"unavailable","database":"unavailable"}`。当前账号及 AI 接口需携带 `Authorization: Bearer <access-token>`。账号接口只返回 `id`、`username`、`email`、`date_joined`；无效/过期令牌或不存在/停用账号返回 HTTP 401。AI 接口默认未配置 provider 时返回 HTTP 503；确认启用并配置模型前，笔记内容不会发送给模型服务。

在 Django 登录获取令牌后，可用以下命令验证当前账号接口：

```powershell
$env:ACCESS_TOKEN = "<Django 返回的 access token>"
curl.exe -i -H "Authorization: Bearer $env:ACCESS_TOKEN" http://127.0.0.1:8001/api/v1/auth/me/
curl.exe -i -H "Authorization: Bearer $env:ACCESS_TOKEN" "http://127.0.0.1:8001/api/v1/sync/pull/?cursor=0&limit=100"
```

同步拉取沿用 Django 响应结构：`changes`、`next_cursor`、`has_more`；默认 `cursor=0`、`limit=100`，limit 范围为 1..500。每页按序读取原始变更事件，页内相同实体仅返回最新事件，游标仍推进到该原始页末尾；账号身份只取自已验证 JWT，停用账号返回 401。

健康、JWT、账号及同步契约自动化测试通过 MockMvc 运行，不要求启动 PostgreSQL。自动化测试覆盖进度、笔记、文件夹树、笔记归属、目录删除标记、游标分页和页内去重。同步拉取 SQL 只读 Django 拥有的表；真实 Django 签发 token 的端到端联调仍待完成。

### Django/Java 响应对照

当 Django（默认 `8000`）和 Spring Boot（默认 `8001`）都连接同一 PostgreSQL 且使用同一 `DJANGO_SECRET_KEY` 后，可在 PowerShell 当前会话设置 Django access token 并执行只读对照：

```powershell
.\scripts\compare-sync-pull.ps1 -Cursor 0 -Limit 100
```

脚本只向两个服务发送 GET 请求，按 JSON 内容比较响应；仅报告 MATCH/MISMATCH，不打印 token 或响应正文。若当前会话没有设置 `ACCESS_TOKEN`，脚本会以隐藏输入方式提示 Django access token；真实 token 不要提交到仓库或发到聊天中。

### 真实目录同步端到端验证

在 PostgreSQL 容器启动、Django migration 已应用后，分别启动 Django（8000）和 Spring Boot（8001），再从本目录运行：

```powershell
.\scripts\verify-folder-sync-e2e.ps1
```

该脚本检查两端健康状态，通过 Django 注册和登录一个随机 `e2e_folder_*` 测试账号，经 Django push 根目录、子目录、Markdown 笔记和 membership；重放同一批 operation 验证幂等；再用同一 Django access token 调用两端 `auth/me` 和分页 pull，对照两页响应及 cursor。最后向 Spring Boot 的 `sync/push` 发请求，要求返回 HTTP 403，并确认拒绝写入后 pull 数据不变。

脚本不会删除数据；每次运行会在本地开发数据库保留一个带随机后缀的合成测试账号及其目录/笔记记录，便于审计。不要在生产数据库运行。

## 迁移边界

Django 继续作为注册、登录、令牌和个人同步写入的唯一权威服务。Java 对 Django 所有的账号和个人笔记表只读；好友、屏蔽、会话、消息、分享和查看状态仅写入 Spring 独占的 `social` schema。后续若接管注册、令牌或个人同步写入，须先完成 API 契约、认证兼容和 schema 所有权方案，禁止并行双写。迁移原则见 [ADR-004](../../../阶段成果/架构调研与设计/架构设计/ADR-004-智能笔记助手百万级长连接与Java服务端演进.md)。

为支持客户端分离保存标题与正文，Django 的 `syncing` 应用新增迁移 `0002_note_title_and_optional_document`：标题单独保存，文档/版本关联可空以支持独立笔记。跨设备目录同步新增 Django migration `0003_alter_syncchange_entity_type_and_more`，加入目录、归属及目录墓碑类型；应由 Django 环境执行迁移。Spring Boot 仍只读这些 Django 拥有的表，不执行 schema 变更。
