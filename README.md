# 智能笔记助手 · 2 组仓库

北航软件学院《软件系统分析与设计》课程实践项目，第 2 组。项目已从需求调研、建模、分析、架构与构件设计进入**代码实现和跨端联调阶段**。

智能笔记助手是一套以 Markdown 为核心的跨设备笔记系统：笔记先保存在本机，联网后按账号同步。长期目标是让电脑端便于录入和整理，平板端支持手写和绘图，并让 AI 在用户确认后参与笔记编辑。

## 1. 当前功能

| 模块 | 已实现 |

|---|---|

| 账号与笔记 | 注册、登录、可选记住登录状态；Markdown 笔记新建、编辑、导入和导出，支持多级文件夹和公式预览。 |

| 离线与同步 | 本地 SQLite 保存笔记和待发送操作；网络恢复后可重试，遇到版本冲突时保留双方内容供用户选择。 |

| 好友与分享 | 用户发现、好友申请与屏蔽、一对一实时文字聊天；已同步笔记可分享给好友，当前为 30 天只读授权。 |

| AI 笔记助手 | 已接入 DeepSeek API，手工验证过摘要和按指令修改单篇 Markdown 笔记。候选稿可预览、确认应用到编辑器、撤销；用户另行点击保存才写入本机并进入同步流程。生成质量尚未经过系统评估。 |

| Windows 界面 | 宽屏突出当前文件夹、笔记数量和新建入口；编辑器提示未保存草稿，返回列表后可区分本机保存和同步状态。 |

## 2. 系统架构

### 客户端和服务端如何配合

**Flutter 是用户安装和操作的客户端；Django 和 Spring Boot 是两套并列的服务端应用。** 每台设备运行自己的 Flutter 客户端，按功能访问相应的后端 API。设备之间不直接传笔记，客户端也不直接连接服务器上的数据库。

```text

Windows / 平板上的 Flutter 客户端

  |-- SQLite：各设备自己的笔记副本和待同步队列

  |-- HTTP API：登录、个人同步 --> Django ---------+

  `-- HTTP API / WebSocket -----> Spring Boot -----+--> PostgreSQL

      好友、分享、AI / 实时聊天                         服务端共享数据库

```

| 组件 | 运行位置 | 职责 |

|---|---|---|

| Flutter | 客户端 | 用 Dart 实现笔记列表、编辑器、社交等界面，处理用户操作，并调用相应的后端 API。 |

| SQLite | 客户端 | 在每台设备上保存本地笔记和待同步操作；保存到本机不等于已同步。 |

| Django + Django REST Framework（本地 `8000`） | 服务端 | 处理注册、登录并签发令牌；提供个人笔记、文件夹和阅读进度的同步接口，是这些数据在服务端的唯一写入方。 |

| Spring Boot（本地 `8001`） | 服务端 | 提供好友、实时聊天、笔记分享和 AI 接口；校验 Django 签发的访问令牌。可按业务需要读取 Django 管理的数据，但不修改个人笔记；好友、聊天和分享数据写入独立的 `social` schema。 |

| PostgreSQL | 服务端 | 持久化两个后端管理的数据。两个后端共用数据库，不代表它们可以同时写同一份个人笔记。 |

### 三条典型流程

1. **登录**：Flutter 向 Django 提交登录请求并取得令牌。之后调用需要认证的 Django 或 Spring Boot 接口时，使用同一份 Django 签发的访问令牌，不需要分别登录。

2. **保存并跨端同步**：平板上的 Flutter 先把笔记和待同步操作写入本机 SQLite，再把变更推送给 Django。Django 校验后写入 PostgreSQL；电脑上的 Flutter 用同一账号从 Django 拉取变更，再更新自己的 SQLite。

3. **AI 修改笔记**：Flutter 把当前笔记和修改指令交给 Spring Boot。配置模型后，Spring Boot 返回候选稿，不直接保存。用户确认应用并手动保存后，修改才走上述本机保存和 Django 同步流程。

Docker 只用于本地后端运行和部署预演，不是客户端的依赖。平板只需要能访问两个后端；联调时后端可以跑在 Windows 电脑上，部署后也可以由独立服务器运行。

## 3. 本地启动

### Windows 一键启动

首次使用需准备 Docker Desktop、Python/Django 虚拟环境和 Java 21，并构建 Windows Release 客户端。依赖与命令见[服务端运行说明](workspace/server-implementation/README.md#本地运行)和[客户端构建说明](workspace/client-implementation/smart_note_assistant/README.md#验证)。

环境就绪后，在项目根目录双击 `启动智能笔记助手.bat`，或使用启动器生成的桌面快捷方式。启动器依次检查或启动 Docker、PostgreSQL、Django 和 Spring Boot，通过健康检查后打开客户端，不会清空数据库。启动失败可查看 `%LOCALAPPDATA%\SmartNoteAssistant\logs`。

### 后端独立预演

按[本地部署预演说明](workspace/server-implementation/README.md#本地部署预演)使用 `compose.preview.yaml`，可从空库启动 Django、Spring Boot 和 PostgreSQL。预演仅监听本机，不复用开发数据库卷，不是公网部署配置。

Android 模拟器默认用 `10.0.2.2` 访问宿主机；实体设备构建需用 `API_BASE_URL` 和 `SPRING_API_BASE_URL` 指向设备实际可访问的两个后端。局域网 HTTP 仅用于可信网络联调，正式部署应使用 HTTPS。

## 4. 平台与部署验证

| 环境 | 已验证与边界 |

|---|---|

| Windows | Release 构建通过；已验证本地启动和 Windows 双机文字笔记同步。 |

| Android | 已构建 APK，并在模拟器上验证主要界面和账号流程。 |

| HarmonyOS | MatePad Pro（HarmonyOS 6.1）通过卓易通安装、启动 Android APK，并在手机热点下用局域网包登录成功。平板与 Windows 的双向编辑同步尚未验收；这不是原生鸿蒙适配，手写和绘图尚未实现。 |

| Linux | 在 WSL2 Ubuntu 中完成 Release 构建和基础手测，见 [X11 启动记录](stage-deliverables/development-log/7.md)；未覆盖原生 Linux 环境。 |

| macOS / iOS | 受可用设备和工具链限制，构建和实机验收暂缓。 |

| 容器化后端 | 从空库启动三个容器，注册登录、双后端识别同一令牌、笔记写入后读取均通过。尚未部署云端，也未验证校园网访问线上服务。 |

## 5. 目录与文档

以下为当前仓库目录布局。目录整理已提交到本 PR 的来源分支；PR 合并后将进入 `main`。

```text

.

├─ README.md

├─ 启动智能笔记助手.bat

├─ course-materials/                # 课程资料

├─ meeting-records/                  # 会议记录

├─ stage-deliverables/               # 课程成果与验证记录

│  ├─ requirements-research/

│  ├─ requirements-modeling/

│  ├─ requirements-analysis/

│  ├─ architecture-research-and-design/

│  ├─ component-design/

│  └─ development-log/

└─ workspace/

   ├─ client-implementation/smart_note_assistant/

   └─ server-implementation/         # Django、Spring Boot 与 Compose

```

- **设计与验证**：[架构调研与设计](stage-deliverables/architecture-research-and-design/README.md) · [开发日志](stage-deliverables/development-log/) · [AI 与平板探索](stage-deliverables/development-log/8.md) · [容器化部署预演](stage-deliverables/development-log/9.md)

- **前期材料**：[前期资料说明](stage-deliverables/前期资料说明.md)（来源提交 `899957a`）· [需求建模阶段分工](stage-deliverables/requirements-modeling/process-materials/2组建模任务分工书.md)

- **仓库关系**：[第 2 组仓库](https://github.com/Intelligent-Reader-2zu/Intelligent-Reader-2zu)与[第 1 组仓库](https://github.com/Aut-172/Intelligent-Reader)共享需求阶段结论，代码阶段各自独立实现。

## 6. 成员与协作

| 姓名 | 需求建模阶段分工 |

|---|---|

| 郭谦 | 组长，模型本体修订与整合统筹 |

| 廖欣豪 | 图形专项（状态图/时序图/活动图） |

| 朱紫轩 | 文档专项（用例规约/需求追踪/TBD） |

| 程禹轩 | 界面专项（界面模型与原型规约） |

| 汪昊 | 访谈专项（用户证据补缺） |

- 本仓库公开。不要提交访谈录音、含个人或受限信息的样本、真实账号凭据、API 密钥、数据库文件或转储。

- 提交前请阅读 [2 组 Git 协作规范](stage-deliverables/requirements-modeling/process-materials/2组Git协作规范.md)，不得直接推送到 `main`。

