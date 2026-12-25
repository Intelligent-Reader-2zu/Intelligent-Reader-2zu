# 智能笔记助手服务器基础

当前目标：建立可运行、可验证的账号与访问控制基础。此目录是新建的服务端实现工作区，不修改前期 Java 实验。

## 当前范围

- Django + Django REST Framework JSON API
- 账号注册、用户名/密码登录、短期访问令牌和可撤销刷新令牌
- 需要登录的当前账号接口；账号信息只从认证身份取得，不接受客户端指定其他用户
- 个人阅读进度、Markdown 笔记和逻辑删除标记的首版同步 API
- PostgreSQL 开发容器配置
- 无 Docker 时允许用 SQLite 启动和运行自动化测试

暂不包含 AI、好友分享、共享工作区权限、跨端文档 HMAC 候选匹配、生产部署或生产级安全承诺。

## 服务端技术演进状态

截至 2026-11-26，Django + Django REST Framework 仍是注册、登录、令牌及同步写 API 的唯一权威服务。Spring Boot 并行实现目前包括健康检查、JWT 保护的当前账号只读接口和同步拉取只读接口，不承接业务写入；技术方向见 [ADR-004](../../阶段成果/架构调研与设计/架构设计/ADR-004-智能笔记助手百万级长连接与Java服务端演进.md)，Java 子项目的范围和命令见 [Spring Boot 服务端说明](springboot-server/README.md)。本 README 后续命令、数据库配置和 Django 测试步骤仍只适用于当前 Django 实现。

迁移期间保持客户端 API 契约和 PostgreSQL 数据兼容。现有路径为 `/api/v1/auth/...` 与 `/api/v1/sync/...`；同一账号的一类写操作在任一迁移阶段只能由一个权威服务处理，禁止无幂等保障的双写。存量 Django 表在 schema 所有权明确移交前不得由 Spring/Hibernate 自动建表或改表；线上容量也不能由本地开发容器或单机测试结果推断。

## 本地运行

PowerShell：

```powershell
py -m venv "$env:LOCALAPPDATA\smart-note-server-venv"
$python = "$env:LOCALAPPDATA\smart-note-server-venv\Scripts\python.exe"
& $python -m pip install -r requirements.txt
$env:SQLITE_PATH = "$env:LOCALAPPDATA\smartnote-server-dev.sqlite3"
& $python manage.py migrate
& $python manage.py runserver 0.0.0.0:8000
```

开发数据库放在用户本机目录，不进入仓库。若不设置 `SQLITE_PATH`，Django 会使用当前目录的 `db.sqlite3`；该文件已加入忽略规则，只用于本地开发和测试。

## 使用 PostgreSQL

先启动 Docker Desktop，再在本目录运行：

```powershell
docker compose up -d db
$env:DATABASE_URL = "postgresql://smartnote:smartnote-dev-only@127.0.0.1:5433/smartnote"
$python = "$env:LOCALAPPDATA\smart-note-server-venv\Scripts\python.exe"
& $python manage.py migrate
& $python manage.py runserver 0.0.0.0:8000
```

Compose 中的账号和密码仅用于本机开发，不可用于公开部署。PostgreSQL 服务映射到宿主机 `5433`，避免与本机已有实例冲突。

Android 模拟器访问宿主机服务时使用 `http://10.0.2.2:8000`；Windows 客户端使用 `http://127.0.0.1:8000`。该本地 HTTP 配置只用于开发，部署环境必须使用 HTTPS 和独立密钥。

## API

| 方法 | 路径 | 说明 |
|---|---|---|
| `GET` | `/api/v1/health/` | 服务及数据库健康检查 |
| `POST` | `/api/v1/auth/register/` | 注册账号 |
| `POST` | `/api/v1/auth/token/` | 使用用户名和密码获取访问/刷新令牌 |
| `POST` | `/api/v1/auth/token/refresh/` | 刷新访问令牌 |
| `POST` | `/api/v1/auth/logout/` | 撤销刷新令牌；客户端还应清除本地凭据并锁定账号缓存 |
| `GET` | `/api/v1/auth/me/` | 返回当前已认证账号 |
| `POST` | `/api/v1/sync/push/` | 提交一批进度、Markdown 笔记或删除操作 |
| `GET` | `/api/v1/sync/pull/?cursor=0&limit=100` | 按当前账号的同步游标增量拉取变更 |

健康检查、注册、获取/刷新令牌不要求访问令牌；退出、当前账号和同步接口要求 `Authorization: Bearer <access-token>`。访问令牌有效期为 15 分钟，退出会撤销刷新令牌；客户端仍须立即清除本地令牌和锁定账号缓存。当前账号接口只返回令牌对应的用户，不提供通过用户 ID 读取其他账号的接口。

### 同步协议 v1

`push` 使用客户端生成的 `operation_id`，同一操作在网络重试时会返回先前结果，不重复应用。一次请求可包含最多 100 个操作；若任一操作格式不合法，整批不会写入。

```json
{
  "operations": [
    {
      "operation_id": "7d61f645-f720-4bf9-97df-6823e9c4553f",
      "type": "note.upsert",
      "note_id": "495098ca-305d-4a8c-a3b1-80d246bda471",
      "title": "我的笔记",
      "document_id": null,
      "version_id": null,
      "content_format": "markdown",
      "content_markdown": "# 我的笔记\n\n一段 **Markdown** 内容。",
      "base_revision": 0,
      "client_updated_at": "2026-11-26T10:00:00Z",
      "anchor": null
    }
  ]
}
```

- `progress.upsert` 按 `(document_id, version_id)` 保存阅读位置；`client_updated_at` 较新的状态优先，旧状态不会覆盖新状态。位置使用 `page`、`offset` 或 `block` 加非负整数表示。
- `note.upsert` 目前只接受 `content_format: "markdown"`。笔记标题单独保存，正文不包含标题；标题最多 120 个字符，旧客户端可不传标题。独立笔记的 `document_id` 和 `version_id` 可为 `null`。首次创建的 `base_revision` 为 `0`；更新必须带上当前修订号。修订号不匹配时返回 `conflict`，服务端不覆盖现有笔记，客户端应保留本地待处理版本并提示解决冲突。
- 笔记锚点只接受 `page`、`offset` 或 `block` 类型及数字范围；原文摘录、文件路径等不在锚点格式内。具体文档格式到这些抽象位置的本地映射仍由客户端定义。
- `note.delete` 会删除云端 Markdown 正文并保留删除标记；`document.delete` 只标记文档，不级联删除关联笔记和进度。首版不自动过期清理删除标记，待后续明确保留策略。
- 未知请求字段会被拒绝，因此文件路径、原文全文和索引不能作为同步字段上传。`document_id`、`version_id` 是不透明标识；HMAC 候选匹配与用户显式绑定尚未实现。
- `pull` 的游标按账号隔离，单页最多 500 条变更；初始游标为 `0`。服务端只返回当前账号的变更。

Django 用户继承内置 `is_staff` 和 `is_superuser` 标志。公开注册接口不接收这些字段，新注册用户是普通账号；只有 `is_staff` 用户可访问 Django `/admin/`。这与共享工作区的所有者/管理员角色无关，工作区权限接口尚未实现。

## 验证

```powershell
$python = "$env:LOCALAPPDATA\smart-note-server-venv\Scripts\python.exe"
& $python manage.py test
& $python manage.py check
```

测试使用临时 SQLite 数据库；切到 PostgreSQL 后还需在 PostgreSQL 环境重复运行迁移和测试。
