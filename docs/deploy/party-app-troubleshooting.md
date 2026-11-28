# party-app 容器排障报告

> 日期：2026-11-27
> 对象：本地 Docker 手动运行 `party-app`（镜像 `policial-party-manager:latest`）+ `mysql8`（`mysql:8.0`）
> 结论：**启动失败与登录 500 均已修复**，最终三容器 `healthy`、登录返回 200。

---

## 1. 最终容器拓扑

| 容器 | 镜像 | 状态 | 端口 | 网络 |
|------|------|------|------|------|
| `party-app` | `policial-party-manager:latest` | Up (healthy) | `8080:8080` | party-net |
| `party-redis` | `redis:7-alpine` | Up | 6379（内网） | party-net |
| `mysql8` | `mysql:8.0` | Up | 3306（内网） | party-net |

- `policial_party_manager` 库：**23 张表** + 角色种子 + 身份字典已就位。
- 测试账号：`superadmin / 123456`，角色 `super_admin`（由 `InitSuperAdminRunner` 自动创建）。

---

## 2. 问题一：启动失败（`tb_user` 不存在）

### 现象
`party-app` 反复 `Exited (1)`，日志末尾：

```
Caused by: java.sql.SQLSyntaxErrorException:
  Table 'policial_party_manager.tb_user' doesn't exist
```

### 根因
`mysql8` 容器是**空库**——建表脚本从未执行。具体三个原因叠加：

1. **初始化脚本没挂对路径**：启动 `mysql8` 时把本机 `sql/` 目录挂到了容器 `/opt/sql`，但 MySQL 官方镜像只在**首次初始化**时自动执行 `/docker-entrypoint-initdb.d/` 下的脚本，挂到 `/opt/sql` 等于没挂。
2. **`databases.sql` 用 `SOURCE` 相对路径**（`SOURCE sql/tb_user.sql`）：即使在容器里执行，`SOURCE` 相对路径也解析不到，无法建表。
3. 于是库 `policial_party_manager` 存在但 0 张表，`InitSuperAdminRunner` 启动即查 `tb_user` → 报表不存在 → 应用退出。

### 修复
生成**合并版单文件** [docker/init.sql](../../docker/init.sql)（23 张表按外键顺序拼接 + 角色/身份种子，去掉 `SOURCE`），再灌进运行中的 `mysql8`：

```bash
docker exec -i mysql8 sh -c 'mysql -uroot -p123456 --default-character-set=utf8mb4' < docker/init.sql
```

> 关键点：`docker/init.sql` 还**补种了 `tb_role`**（`databases.sql` 遗漏，否则即使建了表也会在 `InitSuperAdminRunner` 抛「所选角色不存在」）。

---

## 3. 问题二：登录返回 500（Redis 连不上）

### 现象
应用启动成功后，`POST /api/v1/auth/login/userpass` 返回 `{"code":500}`；日志：

```
Caused by: io.netty.channel.AbstractChannel$AnnotatedConnectException:
  Connection refused (connect failed): localhost/127.0.0.1:6379
```

### 根因
`party-app` 没设 `REDIS_HOST`，`application.yaml` 默认 `localhost:6379`，而容器内 `localhost` 就是它自己——那里没有 Redis。
登录成功会把 refresh token 写进 **Redis 白名单**（`AuthServiceImpl.saveRefreshToken`），Redis 连不上 → 500。Redis 是**登录的硬依赖**。

### 修复
1. 在 `party-net` 起一个 Redis：
   ```bash
   docker run -d --name party-redis --network party-net redis:7-alpine
   ```
2. 重建 `party-app`，带上 `REDIS_HOST=party-redis`：
   ```bash
   docker rm -f party-app
   docker run -d --name party-app --network party-net -p 8080:8080 \
     -e 'SPRING_DATASOURCE_URL=jdbc:mysql://mysql8:3306/policial_party_manager?useUnicode=true&serverTimezone=Asia/Shanghai' \
     -e SPRING_DATASOURCE_USERNAME=root \
     -e SPRING_DATASOURCE_PASSWORD=123456 \
     -e REDIS_HOST=party-redis \
     -e REDIS_PORT=6379 \
     policial-party-manager:latest
   ```

---

## 4. 修复后验证

| 检查 | 结果 |
|------|------|
| 容器状态 | `party-app` Up (healthy) |
| 文档页 | `curl -fsS http://localhost:8080/doc.html` → HTTP 200 |
| 登录 | `superadmin/123456` → HTTP 200，返回 access/refresh token，`role: super_admin` |
| 建表 | 23 张表 + `tb_role` 3 行 + `tb_identity` 6 行 |

---

## 5. 正确的运行方式（参考）

```bash
docker network create party-net

# 1) MySQL —— 关键：首次启动挂 init.sql 到 /docker-entrypoint-initdb.d/
docker run -d --name mysql8 --network party-net \
  -e MYSQL_ROOT_PASSWORD=123456 \
  -v "$(pwd)/docker/init.sql:/docker-entrypoint-initdb.d/01-init.sql:ro" \
  -v mysql8-data:/var/lib/mysql \
  mysql:8.0-debian   # 用 -debian（bookworm，x86-64 基线），默认 mysql:8.0 是 el9（x86-64-v2），老 CPU 跑不了

# 2) Redis
docker run -d --name party-redis --network party-net redis:7-alpine

# 3) 后端 —— 关键：数据源指向 mysql8，Redis 指向 party-redis
docker run -d --name party-app --network party-net -p 8080:8080 \
  -e 'SPRING_DATASOURCE_URL=jdbc:mysql://mysql8:3306/policial_party_manager?useUnicode=true&characterEncoding=utf-8&serverTimezone=Asia/Shanghai' \
  -e SPRING_DATASOURCE_USERNAME=root \
  -e SPRING_DATASOURCE_PASSWORD=123456 \
  -e REDIS_HOST=party-redis \
  -e REDIS_PORT=6379 \
  policial-party-manager:latest
```

---

## 6. 易错点清单（本项目特有）

1. **建库必须用合并版 `docker/init.sql`**，不能直接用 `sql/databases.sql`：
   - 它用 `SOURCE sql/tb_*.sql` 相对路径，容器/`/docker-entrypoint-initdb.d/` 下解析不了；
   - 它**漏种 `tb_role`**，会导致启动抛「所选角色不存在」。
2. **数据源 URL 硬编码 `localhost:3306`**（`application.yaml` 第 5 行），容器化必须用 `SPRING_DATASOURCE_URL` 覆盖为 `mysql8:3306`（Spring 宽松绑定）。
3. **Redis 是登录硬依赖**：必须设 `REDIS_HOST`（指向容器名/地址），否则登录 500。
4. **`/docker-entrypoint-initdb.d/` 只在 MySQL 数据卷为空时执行一次**：已有数据卷（如本次）要手动 `docker exec ... < init.sql` 导入。
5. Elasticsearch / 邮件 / CAS 未配置会自动降级，不阻塞启动。
6. **`mysql:8.0` 默认镜像是 el9（x86-64-v2 基线）**：老 CPU / 低端虚拟机（缺 `cx16`/`popcnt` 等指令）会 `CPU does not support x86-64-v2` 崩溃。改用 `mysql:8.0-debian`（Debian bookworm，x86-64 基线）；后端 `eclipse-temurin:21-jre-jammy` 与 `redis:7-alpine` 都是 x86-64 基线，无需换。
