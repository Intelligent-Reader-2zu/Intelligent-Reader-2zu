# Spring Boot 服务端（并行开发）

这是 Django 服务旁的 Java 并行实现，不替换现有运行服务，也不接管现有业务写入。

## 当前范围

- Java 21 + Spring Boot 3.5
- `GET /api/v1/health/` 与 Django 保持相同的响应字段和状态码语义
- `GET /api/v1/auth/me/` 验证 Django HS256 access token，并只读查询当前启用账号
- `GET /api/v1/sync/pull/` 按 Django 的账号游标只读拉取进度、含独立标题的 Markdown 笔记、文件夹树、笔记文件夹归属和删除标记
- `POST /api/v1/ai/notes/summary/` 接收用户主动选中的标题和 Markdown 正文，通过 provider 接口生成摘要/关键词建议；不保存笔记、不写数据库
- 使用 JDBC 执行健康检查、账号及同步 `SELECT`，不执行业务写入
- 不包含 ORM、schema 自动迁移、注册、登录、令牌刷新/撤销或同步写 API
- 默认仅监听本机 `127.0.0.1:8001`，避免与当前 Django `8000` 冲突且不暴露到局域网

AI provider 当前默认未配置，摘要请求会返回 HTTP 503，不会生成模拟结果。`AiProvider` 是厂商/运行环境无关的端口，后续可适配云端 API 或本地兼容模型；密钥不会进入 Flutter 客户端。当前 AI endpoint 是独立推理接口，不改变 Django 对笔记同步数据的唯一写入权。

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

数据库可用时健康接口返回 HTTP 200 和 `{"status":"ok","database":"ok"}`；不可用时返回 HTTP 503 和 `{"status":"unavailable","database":"unavailable"}`。当前账号接口和 AI 摘要接口需携带 `Authorization: Bearer <access-token>`。账号接口只返回 `id`、`username`、`email`、`date_joined`；无效/过期令牌或不存在/停用账号返回 HTTP 401。AI 摘要接口未配置 provider 时返回 HTTP 503；确认接入模型前，笔记内容不会发送给外部服务。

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

Django 继续作为注册、登录、令牌和个人同步写入的唯一权威服务。Java 当前仅实现健康检查、当前账号和同步拉取只读查询，不更改 Django 拥有的表结构；后续注册、登录、令牌操作或同步写入须先完成 API 契约、认证兼容和 schema 所有权方案，禁止并行双写。迁移原则见 [ADR-004](../../../阶段成果/架构调研与设计/架构设计/ADR-004-智能笔记助手百万级长连接与Java服务端演进.md)。

为支持客户端分离保存标题与正文，Django 的 `syncing` 应用新增迁移 `0002_note_title_and_optional_document`：标题单独保存，文档/版本关联可空以支持独立笔记。跨设备目录同步新增 Django migration `0003_alter_syncchange_entity_type_and_more`，加入目录、归属及目录墓碑类型；应由 Django 环境执行迁移。Spring Boot 仍只读这些 Django 拥有的表，不执行 schema 变更。
