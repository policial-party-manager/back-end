# 服务器容器更新指南

> 适用：基于 `docker-compose.yml` 部署的党建云平台后端（`pp-backend` / `pp-mysql` / `pp-redis`）。
> 场景：代码迭代、配置调整、数据库结构变更、中间件升级、以及出错回滚。
> 关联：[image-versioning.md](image-versioning.md)（镜像版本控制与标签策略）、[docker-compose-plan.md](docker-compose-plan.md)（部署方案）。

---

## 1. 更新总原则

一句话：**换镜像 / 改配置 → `docker compose up -d`**。

- Compose 会自动对比「当前容器」与「compose 文件 + 镜像 + 环境变量」的差异，只重建有变化的服务。
- **数据在命名卷里，`up -d` 不会丢数据**（`mysql-data`、`redis-data`、`uploads` 三个卷）。
- 镜像没变、配置没变时，`up -d` 是空操作，不会重启。
- 生产环境建议用「版本-commit」标签（如 `0.0.1-f2bc9d8`）钉住镜像，而不是 `latest`；版本规则见 [image-versioning.md](image-versioning.md)。

> ⚠️ 红线：更新时**绝不能用 `docker compose down -v`** —— `-v` 会删除数据卷，数据库和上传附件会全部丢失。

---

## 2. 更新前：先看清当前状态

```bash
docker compose ps                  # 三个容器的状态/健康
docker compose images              # 各服务实际在用的镜像
docker compose logs --tail=50 backend   # 后端最近日志
```

**强烈建议更新前做一次备份**（尤其是动数据库之前）：

```bash
# 备份数据库
docker exec pp-mysql sh -c 'mysqldump -uroot -p"$MYSQL_ROOT_PASSWORD" policial_party_manager' \
  > backup_$(date +%F).sql

# 备份上传附件（uploads 卷）
docker run --rm -v "$(basename "$PWD")_uploads:/data" -v "$PWD":/backup alpine \
  tar czf /backup/uploads_$(date +%F).tar.gz -C /data .
```

---

## 3. 场景一：后端代码更新（最常见）

后端 jar 变了 → 重新打镜像 → 只替换 backend。

### 本地（有网、能构建）

```bash
# 1. 重新构建后端镜像（多阶段构建，走阿里云 Maven 镜像）
#    一次打 latest + 版本-commit 两个标签；版本规则见 image-versioning.md
VERSION=0.0.1
SHORT_SHA=$(git rev-parse --short HEAD)
docker build \
  -t policial-party-manager:latest \
  -t policial-party-manager:${VERSION}-${SHORT_SHA} .

# 2. 只导出后端一个镜像（mysql/redis 没变，不用重打；用版本标签便于回滚）
docker save policial-party-manager:${VERSION}-${SHORT_SHA} | gzip > pp-backend-${VERSION}-${SHORT_SHA}.tar.gz
```

### 服务器

```bash
# 3. 上传 tar.gz 到部署目录（如 /tmp/.appm），然后导入
docker load -i pp-backend-0.0.1-f2bc9d8.tar.gz

# 4. 把 compose 里 backend 的 image 标签改成 0.0.1-f2bc9d8，再只重建后端
docker compose up -d --no-deps backend

# 5. 验证
docker compose logs -f backend                # 看到 Started PolicialPartyManagerApplication
curl -s -o /dev/null -w "%{http_code}\n" http://localhost:8080/doc.html   # 200
```

> 说明：
> - `--no-deps` 表示不连带处理依赖它的 mysql/redis。
> - `up -d` 会**重建**容器（用新镜像）；`docker compose restart` 只是重启进程、**不会**用新镜像——换镜像后必须 `up -d`。
> - 若担心 compose 没识别到镜像变化，可加 `--force-recreate` 强制重建。

---

## 4. 场景二：配置变更（`.env` / `docker-compose.yml`）

改了 `.env`（密钥、账号）或 compose（端口、环境变量、镜像标签）后：

```bash
docker compose up -d
```

Compose 会让受影响的容器自动重建生效；没受影响的容器保持不动。

- 只改了后端环境变量 → 只有 backend 重建。
- 改了端口映射 → backend 重建。
- 改了 MySQL/Redis 配置 → 对应中间件重建。

> 改了 `.env` 里的 `MYSQL_ROOT_PASSWORD` 对**已初始化**的库不会生效（root 密码只在首次初始化时设置），需用 `docker exec pp-mysql mysql -uroot -p旧密码` 手动 `ALTER USER` 修改。

---

## 5. 场景三：数据库表结构变更（重点，易踩坑）

### 关键认知

`docker/init.sql`（挂载在 `/docker-entrypoint-initdb.d/`）**只在 MySQL 数据卷第一次初始化时执行一次**。之后：

- 重跑 init.sql 会报 `Table already exists`（表都在）。
- 改表结构**不能**靠 init.sql，必须用**增量 ALTER 脚本**。

### 做法

```bash
# 1. 把增量变更写成一个 .sql 文件，例如 /tmp/alter_xxx.sql：
#    ALTER TABLE tb_xxx ADD COLUMN ...;
#    （可参考仓库里 sql/alter_*.sql 的写法，注意写清注释与幂等）

# 2. 在容器里执行（指定数据库名，避免误操作其他库）
docker exec -i pp-mysql sh -c \
  'mysql -uroot -p"$MYSQL_ROOT_PASSWORD" --default-character-set=utf8mb4 policial_party_manager' \
  < alter_xxx.sql
```

### 建议流程

1. 先 `mysqldump` 备份（见 §2）。
2. 在测试库/本地先跑一遍增量脚本验证。
3. 再在生产库执行。
4. 执行后核对：`docker exec pp-mysql mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -e "SHOW CREATE TABLE tb_xxx\G"`。

---

## 6. 场景四：中间件版本升级（mysql / redis）

改 `docker-compose.yml` 里的镜像标签，例如：

```yaml
mysql:
  image: mysql:8.0-debian        # 从某个版本 → 目标版本
redis:
  image: redis:7-alpine
```

然后：

```bash
# 在线场景（服务器能访问 Docker Hub）
docker compose pull && docker compose up -d

# 离线场景（走 tar）
# 本地：docker save mysql:8.0-debian redis:7-alpine | gzip > middleware.tar.gz
# 服务器：docker load -i middleware.tar.gz && docker compose up -d
```

> 升级 MySQL 大版本（如 8.0 → 8.4）风险较高，务必先备份、并在测试环境验证兼容性。

---

## 7. 回滚

回滚 = 把 compose 里的 `image` 标签改回上一个版本 + `up -d`：

```bash
docker compose images backend          # 看当前用的镜像
# 改 compose：image: policial-party-manager:0.0.1-f2bc9d8 → 上一个版本
docker compose up -d --no-deps backend
```

因为每个 commit 的镜像标签都还在，回滚就是改一个字符串。完整的标签策略（`latest` 的坑、git tag 对应、大/小版本更新细则）见 [image-versioning.md](image-versioning.md)。

---

## 8. 常见问题 / 红线

| 问题 | 说明 |
|------|------|
| `down -v` 丢数据 | `-v` 会删卷；更新永远用 `up -d`，不要带 `-v` |
| `restart` 不用新镜像 | `restart` 只重启进程；换镜像后必须 `up -d` |
| init.sql 不重复执行 | 只在数据卷首次初始化执行；改结构用 ALTER 增量 |
| `MYSQL_ROOT_PASSWORD` 改不动已初始化库 | root 密码仅首次初始化设置，需手动 `ALTER USER` |
| 端口冲突 | 换映射端口前确认宿主机端口没被占（`ss -lntp`） |
| 后端起不来 | 先看 `docker compose logs backend`，常见是连不上 MySQL/Redis（网络/环境变量） |

---

## 9. 命令速查

```bash
docker compose ps                        # 看状态
docker compose logs -f backend           # 跟随后端日志
docker compose up -d                     # 应用变更（重建有变化的容器）
docker compose up -d --no-deps backend   # 只更新后端
docker compose restart backend           # 只重启进程（不用新镜像）
docker compose down                      # 停并删容器（保留数据卷）
docker compose down -v                   # ⚠️ 停并删容器+数据卷（丢数据！）
docker compose images                    # 看服务用的镜像
docker load -i xxx.tar.gz                # 导入镜像
```

---

## 10. 一图流（日常后端迭代）

```
本地改代码
   │
   ▼
docker build -t policial-party-manager:0.0.1-$(git rev-parse --short HEAD) .
docker save ... | gzip > pp-backend-0.0.1-xxx.tar.gz
   │  传到服务器
   ▼
docker load -i pp-backend-0.0.1-xxx.tar.gz
# 改 compose 的 image 标签为 0.0.1-xxx
docker compose up -d --no-deps backend
docker compose logs -f backend   # 验证
```
