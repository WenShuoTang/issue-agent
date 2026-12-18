# GitHub Issue 排障 Agent 从零到公网部署

首版使用一个 **Render Free Web Service** 运行现有 Docker 镜像。FastAPI 在同一个 HTTPS 域名提供网页、API 和 SSE。拿到服务访问密钥的人可以提交分析，并用自己的模型 Key 调用模型。这个架构适合项目展示和小范围试用。

## 首次上线记录

- [公网应用](https://github-issue-triage-agent.onrender.com/) 运行于 Render Free，首次上线提交为 `3942262`，从 `codex/render-deploy` 构建。 [Render 部署记录](https://dashboard.render.com/web/srv-dchrloc0916s73eb4660/deploys/dep-dchrlok0916s73eb470g)
- 首次 CI 容器探针遇到启动期间的连接重置。给探针加上有限次重试后，110 项离线测试、离线评测和容器冒烟均通过。 [GitHub Actions](https://github.com/WenShuoTang/issue-agent/actions/runs/50032044208)
- 公网验收通过了首页、健康检查和服务访问鉴权。以 `idosal/git-mcp#214` 测试 GitHub 读取、异步作业和 SSE，前端收到了带 4 条 GitHub 证据的降级报告。该次验收未使用付费模型。完整模型报告需要在页面填写有效的供应商 Key。 [验收样例](https://github.com/idosal/git-mcp/issues/214)
- 实例的访问密钥保存在 Render 服务的 **Environment → API_KEYS**。在排障页面展开「鉴权与高级选项」，将 `:owner` 前的密钥填入「服务 API Key」，再选择模型供应商并填写对应的模型 Key。 [Render 环境变量管理](https://dashboard.render.com/web/srv-dchrloc0916s73eb4660/env)

## 1. 从需求到上线的关键步骤

| 阶段 | 完成标准 | 技术与仓库入口 |
|---|---|---|
| 定义范围 | 接收 `owner/repo` 和 Issue 编号，读取证据并返回带引用的排障假设 | GitHub REST 只读接口、[架构说明](ARCHITECTURE.md) |
| 跑通本地 | 能在网页提交任务、查看实时进度、阅读报告 | Python 3.11、FastAPI、Uvicorn、原生 HTML、Fetch、SSE |
| 建立分析链路 | 规划、检索、综合、引用检查和降级产出可复现 | LangGraph、Pydantic、BM25 和哈希向量混合检索、DeepSeek 等模型供应商 |
| 管理运行状态 | 能保存会话和反馈，同一进程能查询作业并订阅事件 | SQLite、进程内作业队列和事件缓冲 |
| 建立发布门禁 | 提交通过密钥检查、离线测试、评测与容器冒烟检查 | Git、GitHub Actions、[`ci.yml`](../.github/workflows/ci.yml)、[`Dockerfile`](../Dockerfile) |
| 公网交付 | 平台部署指定提交，探针通过，未授权请求被拒绝，真实公开 Issue 可生成报告 | Render Blueprint、托管 TLS、环境变量、平台日志 |
| 运维与回滚 | 能按版本和请求 ID 定位失败，回到上一可用版本 | Render Deploys、Logs、`/readyz`、`/metrics`、Git |

## 2. 准备账号和凭据

- **GitHub 账号和仓库权限**。能推送部署分支，并有权限把此仓库连接到 Render。
- **Render 免费工作区**。部署时确认计划为 `Free`。平台提供 `onrender.com` 地址与 TLS，首版无需买域名。每个工作区每月共享 750 免费实例小时。15 分钟无入站流量会休眠，唤醒约需 1 分钟。重启、重新部署和休眠都可能清空本地 SQLite、缓存和 trace。具体额度和流量规则以平台页面为准。 [Render 免费实例说明](https://render.com/docs/free)
- **服务 API Key**。在终端执行 `python -c "import secrets; print(secrets.token_urlsafe(32))"`，把输出保存在密码管理器。在 Render 的 `API_KEYS` 输入 `生成的密钥:owner`。网页输入和 `X-API-Key` 请求头只用密钥本身。每个使用者单独分配密钥和租户名，可避免共享历史会话和限流额度。
- **模型 API Key**。首版由分析者在页面填写，部署时可以留空服务器默认模型 Key。模型提供商按其自身免费额度或用量计价，Render 的免费额度只覆盖托管。付费模型验收前，先检查账户余额、模型单价和额度。 [供应商配置](PROVIDERS.md) · [DeepSeek 模型与计价](https://api-docs.deepseek.com/quick_start/pricing)
- **GitHub Token（可选）**。首轮只用公开 Issue，匿名即可。共享出口的匿名请求额度通常为每小时 60 次。遇到限流可使用最小权限的只读 Token。公开演示建议只处理公开 Issue，并保持服务端 `GITHUB_TOKEN` 为空。 [GitHub REST API 限流](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api)

`.env`、运行数据库和 trace 留在本机，提交前检查 `git ls-files .env data` 的输出应为空。模型请求会向所选供应商发送分析所需的 Issue 内容和补充上下文。使用共享设备时，结束后清除站点数据，网页会将服务 API Key 保存在当前浏览器的 `localStorage`。 [安全说明](SECURITY.md)

## 3. 先在本地验证，再部署同一提交

安装 Python 3.11 后，在仓库根目录创建并激活虚拟环境。Windows 可用 `py -3.11 -m venv .venv` 和 `.venv\Scripts\Activate.ps1`。激活后，依次安装依赖、运行检查和启动服务。

```bash
python -m pip install -r requirements.txt
python scripts/preflight.py
python -m unittest discover -s tests -t .
python -m issue_agent.eval.runner --offline --min-recall 0.5 --min-citation 0.9
python -m issue_agent.cli serve --host 127.0.0.1 --port 8000
```

打开 [本地页面](http://127.0.0.1:8000/)。离线用例使用替身验证分析、作业、SSE 和反馈；真实性能与模型质量要用真实 Issue 另行验证。GitHub Actions 还会用 Docker 构建同一镜像，以自定义端口和生产模式检查页面、`/readyz`、CORS 和鉴权。部署前在仓库的 Actions 页面确认目标提交的 `ci` 通过。

## 4. 部署 Render Blueprint

1. 将包含 [`render.yaml`](../render.yaml) 的提交推到目标分支。首次可以部署 `codex/render-deploy`。合并后，在 Render 将跟踪分支切到 `main`，确认 Blueprint 跟踪分支与服务部署分支一致。
2. 登录 [Render Dashboard](https://dashboard.render.com/)，选择 **New → Blueprint**。连接 GitHub 时授权访问 `WenShuoTang/issue-agent`，选中仓库和目标分支，使用根目录 `render.yaml`。 [Render Blueprint 创建流程](https://render.com/docs/infrastructure-as-code)
3. 预览应只有一个 `Free`、`Docker` 类型的 Web Service。输入 `API_KEYS`，再选择 **Deploy Blueprint**。Blueprint 用 `sync: false` 接收这个值，后续从服务的 **Environment** 页面轮换。 [Blueprint 环境变量说明](https://render.com/docs/blueprint-spec#environment-variables)
4. 在 **Events / Logs** 查看构建和启动。平台通过 `/readyz` 确认 SQLite 可查询，Docker 从 `PORT` 获取监听端口。默认 CORS 来源取平台注入的 `RENDER_EXTERNAL_URL`。如增加跨域客户端，则在 Environment 显式设置 `CORS_ORIGINS`，按逗号分隔列出完整来源，包含协议且无路径。 [Render 环境变量](https://render.com/docs/environment-variables) · [健康检查](https://render.com/docs/health-checks)
5. 复制服务控制台显示的真实 HTTPS 地址。`checksPass` 将后续自动发布与 GitHub CI 绑定。首次构建完成后，核对 Render 显示的 commit SHA 和 GitHub Actions 对应的提交。 [Render 自动部署](https://render.com/docs/deploys#automatic-deploys)

已有 Web Service 时也可手动接入。把运行时选成 `Docker`、计划选成 `Free`、健康检查路径设为 `/readyz`，并设置 `ISSUE_AGENT_ENV=prod`、`API_KEYS=密钥:owner`、`RATE_LIMIT_PER_MIN=6`、`JOB_WORKERS=1`。用 Git provider 连接本项目仓库可以跟踪提交和 CI。 [Render Web Service 配置](https://render.com/docs/web-services)

## 5. 上线验收

以下命令适用于 PowerShell 7。把示例域名替换成控制台显示的公网 HTTPS 域名。

```powershell
$site = 'https://YOUR-SERVICE.onrender.com'
(Invoke-WebRequest "$site/" -TimeoutSec 120).StatusCode
Invoke-RestMethod "$site/healthz"
Invoke-RestMethod "$site/readyz"
(Invoke-WebRequest "$site/api/v1/sessions" -SkipHttpErrorCheck).StatusCode
$accessKey = Read-Host 'Service API key' -MaskInput
Invoke-RestMethod "$site/api/v1/sessions" -Headers @{ 'X-API-Key' = $accessKey }
Remove-Variable accessKey
```

| 检查 | 通过标准 |
|---|---|
| 首页与探针 | 首页和两个探针都返回 `200`，`/readyz` 显示 `checks.db: true`。BYOK 模式下 `checks.llm: false` 属于预期。探针本身不测试 GitHub 和模型出口。 |
| 鉴权 | 无访问密钥时会话接口返回 `401`，带正确密钥后返回 `200`。可以用不同租户的密钥验证会话和作业相互隔离。 |
| 真实分析 | 在首页的「鉴权与高级选项」填服务密钥，选择模型供应商并填模型 Key，输入 `idosal/git-mcp` 与 `214`，使用默认流式模式。先创建作业，再看到实时事件，最终出现有证据链接的报告。 [样例 Issue](https://github.com/idosal/git-mcp/issues/214) |
| 报告与反馈 | 点开证据确认来源与假设匹配，尝试一次反馈。记录 `run_id`、耗时、Token 数与最终状态。`partial` 表示链路有降级，需要按报告警告查明原因。 |

验收交付记录应包含公网 URL、部署 commit SHA、Render 部署时间、GitHub CI 链接和真实分析的状态。记录排障结论和请求 ID，避免记录请求体、密钥、私有 Issue 或未经清理的日志。

## 6. 常见故障与应对

| 现象 | 优先检查和处理 |
|---|---|
| 本机能跑，Docker 构建失败 | 比对 Render 构建日志和 Actions 容器步骤。确认使用仓库根目录作为 Docker 上下文，基础镜像使用 Python 3.11，依赖由 `requirements.txt` 安装。 |
| Render 找不到仓库或分支 | 检查 Render 的 GitHub 连接是否授权此仓库，目标分支是否已推送。Blueprint 文件需位于所选分支的仓库根目录。 |
| 启动后报端口探测失败 | 在 Logs 找最早的启动异常。确认进程监听 `0.0.0.0:$PORT`，并检查 `API_KEYS`、限流配置和 CORS 来源是否让生产启动校验通过。 |
| `/healthz` 正常，`/readyz` 返回 `503` | 检查 `ISSUE_AGENT_DATA_DIR` 是否可写、磁盘是否已满、SQLite 是否报错。Docker 默认写 `/app/data`。 |
| 新提交没更新线上版本 | 查看提交的 CI 状态和服务的部署分支，确认 Auto-Deploy 为 **After CI Checks Pass**。核对部署的 commit SHA，需要时从控制台手动部署目标提交。 |
| 首次访问停在加载页 | 免费实例唤醒约需 1 分钟。等待页面或探针响应后再提交，避免冷启动期间重复创建作业。 [Render 休眠机制](https://render.com/docs/free#spinning-down-on-idle) |
| `401`、`403` 或浏览器报 CORS | 核对服务密钥是否与 `API_KEYS` 当前值一致、请求是否带 `X-API-Key`。浏览器跨域调用时检查真实 `Origin` 是否在 `CORS_ORIGINS` 中。GitHub 返回 `403` 则另外检查 Token 权限或限流。 |
| `400` 缺模型 Key，或上游返回 `401` / `429` | 核对供应商、Key、模型名和额度。`/readyz` 可在 BYOK 模式下通过。若返回应用自己的 `rate_limited`，按 `Retry-After` 等待，避免盲目提高速率。 [供应商排障](PROVIDERS.md) |
| GitHub `404`、`403` 或 `429` | 确认仓库名和 Issue 编号，判断是否因私有资源不可见。对限流查看 `Retry-After` 或 `X-RateLimit-Reset`。必要时使用授权范围内的只读 GitHub Token。 |
| SSE 没有实时输出或中途断开 | 先用同一 `job_id` 查询 `GET /api/v1/jobs/{id}`。作业仍在时可带 `X-API-Key` 和 `Last-Event-ID` 重新请求事件流，命令行可用 `curl -N`。自行加反向代理时关闭 SSE 响应缓冲。实例重启后作业 ID 会失效。 |
| 页面有报告，但证据不足或结果降级 | 看报告警告与模型、工具调用、耗时指标，区分 GitHub 取数失败、模型输出校验失败和预算耗尽。用同一个 Issue 重测。调整轮次或 Token 前评估延迟和成本。 [评测指南](EVALUATION.md) |
| 多人同时使用时排队变长 | 默认每个租户每分钟最多 6 次分析请求，异步作业并发为 1。应用的内存队列与 SSE 缓冲要求 Uvicorn 保持单 worker。持续并发需求应先引入共享作业队列和共享状态，再扩实例。 |
| 重启后历史、反馈或作业消失 | 免费实例文件系统是临时的。演示报告及时保存到本地。需要长期保留会话和反馈时，选择持久磁盘，或把 SQLite 存储层迁移到持久数据库。持久磁盘只能保住磁盘数据，跨进程恢复作业仍需要持久队列。 |
| 密钥误入提交或日志 | 先吊销并轮换受影响的密钥，再检查 Git 历史、Actions 和平台日志，清理泄漏位置。用新密钥验证访问，随后复查旧密钥返回 `401`。 |

## 7. 维护与回滚

问题出现时先记录部署 SHA、时间、请求 ID 和表现，再按 `Render Logs → /readyz → 鉴权 → GitHub / 模型 → 作业状态` 缩小范围。修复后重新跑 CI 与线上验收。如果回归已经影响访问，可在 **Deploys** 回滚到仍保留的成功版本。控制台回滚会关闭自动部署，修复并复验后再开启。代码回滚无法恢复临时 SQLite 的历史内容。 [Render 回滚说明](https://render.com/docs/rollbacks)

可靠性、容量规划、SLO 和应用内部故障另见 [生产落地问题清单](PRODUCTION.md)。
