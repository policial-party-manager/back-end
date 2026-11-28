# 镜像版本控制指南

> 主题：如何给 `policial-party-manager` 后端镜像打版本标签、跟踪线上版本、以及安全回滚。
> 关联：[update-guide.md](update-guide.md)（怎么更新）、[docker-compose-plan.md](docker-compose-plan.md)（部署方案）。

---

## 1. 为什么需要版本控制

| 诉求 | 说明 |
|------|------|
| **可追溯** | 线上出问题时，能立刻知道跑的是哪次代码提交 |
| **可回滚** | 新版本有问题，能一键退回到上一个已知可用版本 |
| **可并行** | 开发 / 测试 / 生产各自钉住不同版本，互不影响 |
| **可审计** | 记录「什么版本、何时、上了哪个环境」 |

只用 `latest` 一个标签时，这些能力全都没有：`docker load` 新镜像会把旧的 `latest` 顶掉，出问题无法回到旧版本。

---

## 2. 版本号规范

### 语义化版本 SemVer

```
MAJOR.MINOR.PATCH     例：0.0.1 → 0.1.0 → 1.0.0
  │     │     └─ 修订号：bug 修复、小改动
  │     └─────── 次版本号：新增功能（向后兼容）
  └───────────── 主版本号：不兼容的大改动
```

本项目当前 Maven 版本是 `0.0.1-SNAPSHOT`（`pom.xml`），发布时去掉 `-SNAPSHOT` 得到 `0.0.1`。

### 版本号 + commit 短哈希（推荐）

```
0.0.1-f2bc9d8
└─┬─┘ └──┬──┘
  版本      git commit 短哈希（前 7 位）
```

这样既能看出「功能版本」，又能精确追溯到**具体哪一次提交**，回滚和排查最方便。

### 什么时候更新版本（递增规则）

| 改动类型 | 递增段 | 示例 | 向后兼容 |
|----------|:------:|------|:--------:|
| 修 bug、文案调整、性能优化、安全补丁 | **PATCH** | `0.0.1 → 0.0.2` | 是 |
| 新增功能/接口/字段（不动老契约） | **MINOR** | `0.0.1 → 0.1.0` | 是 |
| 删除/改名接口、改鉴权、破坏性数据迁移 | **MAJOR** | `0.0.1 → 1.0.0` | 否 |

递增规则：

- **PATCH 递增**：MINOR/MAJOR 不变，只加修订号。
- **MINOR 递增**：PATCH 归零（`0.0.9 → 0.1.0`）。
- **MAJOR 递增**：MINOR 和 PATCH 都归零（`0.9.7 → 1.0.0`）。

**本项目的判断基准：以 `openapi.yaml` 契约为准。**

| 实际改动 | 判为 | 原因 |
|----------|------|------|
| 只改实现逻辑、修 bug，不动接口 | PATCH | 契约没变，调用方无感知 |
| 新增 path、新增可选返回字段 | MINOR | 向后兼容，老调用仍可用 |
| 删除 path、改 HTTP method、改鉴权角色、改请求/返回结构 | MAJOR | 老调用方会直接坏掉 |

> 一个实用的自检问题：**「这次改动，已经上线的前端/调用方不更新，会不会坏？」**
> - 不会坏 → 最多 MINOR（通常是 PATCH）。
> - 会坏 → 必须 MAJOR。

### 大版本更新细则（MAJOR）

大版本 = 不向后兼容，**不能当普通更新**，要按「一次正式升级项目」来做：

1. **梳理不兼容点清单**：删了/改了哪些接口、鉴权角色有没有变、前端哪些地方要同步改。
2. **数据库迁移预案**：若有破坏性表结构变更，先写好迁移 SQL 和回滚 SQL（参考 [update-guide.md](update-guide.md) §5 的 ALTER 增量做法）。
3. **完整备份**：数据库 + uploads 卷，升级前**必须**做（[update-guide.md](update-guide.md) §2）。
4. **测试环境先行**：先在测试/预发环境跑通，验证登录、关键接口、前端联调。
5. **保留旧镜像标签**：旧版本标签务必留着，出问题能秒级回滚。
6. **通知与窗口**：通知所有调用方/前端同步升级，约定好切换时间窗口。
7. **回归验证**：升级后跑一遍核心链路（登录、列表、签到、统计等）。

### 小版本更新细则（MINOR / PATCH）

小版本 = 向后兼容，流程轻，但也不能裸奔：

1. **备份**：至少数据库 `mysqldump`（uploads 卷一般不动，可跳过）。
2. **换镜像 + 重建**：`docker load` 新镜像 → `docker compose up -d --no-deps backend`。
3. **验证**：`docker compose logs backend` 无异常 + `doc.html` 返回 200 + 登录一次。
4. **保留旧标签可回滚**：出问题改回旧标签 + `up -d` 即可。
5. **契约同步**：若是 MINOR（新增接口），记得同步更新 `openapi.yaml` 和前端对接文档。

---

## 3. 镜像标签（Tag）命名规则

仓库名：`policial-party-manager`（与 Maven `artifactId` 一致；推私有仓库时加前缀 `registry.example.com/`）。

| 标签 | 含义 | 适用场景 | 更新频率 |
|------|------|----------|----------|
| `latest` | 滚动最新 | 本地开发、临时测试 | 每次构建都覆盖 |
| `0.0.1` | 语义化发布版本 | 稳定的功能版本 | 发布时固定 |
| `0.0.1-f2bc9d8` | 版本 + commit | 生产部署（精确可追溯） | 每次提交构建都新增 |

**推荐生产用 `0.0.1-f2bc9d8` 这种「版本+commit」标签**：它永远不会被覆盖，回滚时直接指回上一个标签即可。

---

## 4. 各标签的取舍

| 方案 | 优点 | 缺点 |
|------|------|------|
| 只用 `latest` | 简单，`up -d` 不用改 compose | 不可追溯；旧镜像被顶掉，回滚难 |
| 只用 `0.0.1` | 版本清晰 | 同版本多次构建会互相覆盖，无法区分「修了 bug 的 0.0.1」 |
| **`0.0.1-<commit>`** | 精确、不覆盖、可回滚 | 标签多，需要管理 |

> 结论：**`latest` 开发用，`版本-commit` 生产用**，两者并行不冲突。

---

## 5. 构建时如何打标签

```bash
# 版本号：与 pom.xml 的 <version> 一致（去掉 -SNAPSHOT）
VERSION=0.0.1
SHORT_SHA=$(git rev-parse --short HEAD)

docker build \
  -t policial-party-manager:latest \
  -t policial-party-manager:${VERSION} \
  -t policial-party-manager:${VERSION}-${SHORT_SHA} \
  .
```

一次构建同时打三个标签。构建完确认：

```bash
docker images policial-party-manager
# 应看到 latest / 0.0.1 / 0.0.1-f2bc9d8 三行
```

> 构建前建议先确认 `git status` 干净、`git rev-parse --short HEAD` 得到的是**要上线的那个提交**（而不是还没提交的工作区改动）。

---

## 6. 部署时如何指定版本

`docker-compose.yml` 里写死具体版本标签，**不要写 `latest`**：

```yaml
backend:
  image: policial-party-manager:0.0.1-f2bc9d8   # 钉住精确版本
  # 而不是 policial-party-manager:latest
```

这样「线上跑的是哪个版本」一眼就能从 compose 文件看出来，更新 = 改这个标签。

### 离线部署（走 tar）时同样适用

```bash
# 本地：导出指定版本标签
docker save policial-party-manager:0.0.1-f2bc9d8 | gzip > pp-backend-0.0.1-f2bc9d8.tar.gz

# 服务器：导入后，改 compose 里的 image 标签为 0.0.1-f2bc9d8，再：
docker compose up -d --no-deps backend
```

---

## 7. git 与镜像版本的对应关系

建议让 **git tag ↔ 镜像 tag 一一对应**，形成闭环：

```
git commit  f2bc9d8
     │
     ├─ git tag v0.0.1          （发布标记）
     │
     └─ 镜像 tag 0.0.1-f2bc9d8   （同一次提交打出的镜像）
```

### 推荐发布流程

```bash
# 1. 代码提交 + 打 git tag
git tag v0.0.1
git push origin v0.0.1

# 2. 用同一个 commit 打镜像标签
SHORT_SHA=$(git rev-parse --short HEAD)   # 与 tag 指向的 commit 一致
docker build -t policial-party-manager:0.0.1-${SHORT_SHA} .

# 3. 部署/归档该镜像标签
```

> 约定：`v0.0.1`（git tag）和 `0.0.1`（镜像 tag）是同一版本的两种表示，commit 短哈希把它们串起来，任何一方都能追溯到另一方。

---

## 8. 回滚机制

### 基于版本标签回滚（推荐）

```bash
# 1. 查线上当前版本
docker compose images backend        # 或看 compose 文件里的 image 标签

# 2. 把 compose 里的 image 标签改回上一个版本
#    image: policial-party-manager:0.0.1-abc1234  →  0.0.1-f2bc9d8

# 3. 应用回滚
docker compose up -d --no-deps backend
```

因为每个 commit 的镜像标签都还在本地/仓库里，回滚就是改一个字符串，秒级完成。

### 用 `latest` 时的补救回滚

如果之前一直用 `latest`，更新前先给旧镜像留个「备份名字」：

```bash
docker tag policial-party-manager:latest policial-party-manager:backup-$(date +%F)
# 出问题：改 compose image 为 backup-2026-11-28 → docker compose up -d
```

---

## 9. 版本记录与 CHANGELOG

建议每次发布维护一份 **CHANGELOG**（或 release notes），至少记三件事：

```markdown
## 0.0.1（commit f2bc9d8，2026-11-28）
- 新增：Docker 部署方案（Dockerfile / compose / init.sql）
- 修复：建库脚本漏种 tb_role
- 已知问题：短信通道未接入
```

放在 `CHANGELOG.md` 或 GitHub Release 里，配合 git tag，就能回答「每个版本改了什么」。

---

## 10. 命令速查

```bash
# 打标签
SHORT_SHA=$(git rev-parse --short HEAD)
docker build -t policial-party-manager:0.0.1-${SHORT_SHA} .

# 看镜像标签
docker images policial-party-manager

# 导出指定版本
docker save policial-party-manager:0.0.1-${SHORT_SHA} | gzip > pp-backend-0.0.1-${SHORT_SHA}.tar.gz

# 查看线上版本
docker compose images backend
docker inspect --format '{{.Config.Image}}' pp-backend

# 回滚 = 改 compose 标签 + 重建
docker compose up -d --no-deps backend
```

---

## 11. 最佳实践清单

1. 生产环境**永远钉住 `版本-commit` 标签**，不裸用 `latest`。
2. 一次构建打 `latest` + `版本` + `版本-commit` 三个标签。
3. 发布时同步打 **git tag**，让代码版本和镜像版本对应。
4. 每次上线前 `git status` 确认干净、commit 正确。
5. 更新前给旧镜像/数据库留备份（见 [update-guide.md](update-guide.md) §2）。
6. 维护一份 CHANGELOG，记录每个版本的变更。
7. 回滚用「改 compose 标签 + `up -d`」，不要 `down -v`。
