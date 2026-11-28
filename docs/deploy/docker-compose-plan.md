# 后端服务 Docker 部署计划书

> 状态：**待确认**（本文件是计划，落地与执行需你确认后进行）
> 目标：把 `policial-party-manager`（Spring Boot 3.2.5 / Java 21）以 Docker Compose 方式部署到服务器。

---

## 镜像命名约定

| 元素 | 约定 | 示例 |
|------|------|------|
| 仓库名 | 与 Maven `artifactId` 一致 | `policial-party-manager` |
| 私有 registry 前缀 | 推私有仓库时加组织前缀 | `registry.example.com/policial-party-manager` |
| 版本标签 | 取 `pom.xml` 的 `version`，去掉 `-SNAPSHOT` | `0.0.1` |
| 滚动标签 | 最新构建 | `latest` |
| 可追溯标签 | `版本-短commit` | `0.0.1-3f2a1c9` |

完整名示例：`policial-party-manager:0.0.1-3f2a1c9`

---

## 1. 目标与范围

- 用 Docker Compose 拉起三个服务：**MySQL 8.0**、**Redis 7**、**后端**。
- 数据持久化：MySQL 数据、Redis 数据、上传附件目录均落在命名卷/挂载卷上，容器重建不丢数据。
- 只做**单机 + 内网**部署；TLS/域名/反向代理、Elasticsearch 不在本次范围内（作为可选后续，见 §9）。

## 2. 架构总览

```
                         ┌─────────────────────────────┐
                         │   backend (eclipse-temurin) │
  浏览器/前端 ──:8080──▶  │   Java 21 · app.jar         │
                         │   /data/uploads (卷)         │
                         └───────┬──────────────┬──────┘
                                 │ jdbc:mysql://mysql:3306
                                 │ redis://redis:6379
                    ┌────────────▼────┐   ┌──────▼─────┐
                    │ mysql:8.0-debian │ │ redis:7    │
                    │ (init.sql 建库) │   │ (AOF 持久化)│
                    └─────────────────┘   └────────────┘
                           compose 网络 backend
```

对外只暴露后端的 `8080`；MySQL 与 Redis 只在内网 compose 网络内可见（默认不映射到宿主机）。

## 3. 待创建的文件清单（落地时才创建）

| 文件 | 作用 |
|------|------|
| `Dockerfile` | 多阶段构建：Maven 打 fat jar → JRE 运行 |
| `docker-compose.yml` | 编排 mysql / redis / backend |
| `.env.example` | 环境变量模板（提交到仓库） |
| `.env` | 真实密钥（**不提交**，加入 `.gitignore`） |
| `docker/init.sql` | 由 `sql/*.sql` 生成的单文件建库脚本（含角色种子） |
| `.dockerignore` | 排除 target/.git 等，加速构建上下文 |

## 4. 必须先知道的坑（本仓库特有，计划已针对性处理）

1. **`databases.sql` 漏种 `tb_role`**：原脚本只建表不种系统角色，`InitSuperAdminRunner` 启动即抛「所选角色不存在」。→ `init.sql` 必须补种 3 个角色（见 §6.3）。
2. **`databases.sql` 用 `SOURCE sql/tb_*.sql` 相对路径**：MySQL 官方镜像的 `/docker-entrypoint-initdb.d/` 不解析 `SOURCE` 相对路径。→ 用 `docker/init.sql` 单文件合并替代。
3. **数据源 URL 硬编码 `localhost:3306`**（`application.yaml` 第 5 行）：容器内 `localhost` 指后端自己，连不上 MySQL。→ 用环境变量 `SPRING_DATASOURCE_URL=jdbc:mysql://mysql:3306/...` 覆盖（Spring 宽松绑定 `SPRING_DATASOURCE_URL` → `spring.datasource.url`）。
4. **`jwt.secret` 硬编码默认值**：生产必须换掉。→ 用环境变量 `JWT_SECRET` 覆盖（宽松绑定 `JWT_SECRET` → `jwt.secret`）。
5. **Redis 是登录的硬依赖**：登录成功写 refresh token 白名单，Redis 不在则登录 500。→ Redis 必须与后端一起起，且后端 `depends_on` Redis 健康。
6. **Elasticsearch / 邮件 / CAS 可选**：未配置会自动降级（操作日志回落应用日志、验证码打日志、CAS 提示未配置），不阻塞启动。→ 本次不部署 ES。

## 5. 环境变量与密钥

统一放 `.env`（`docker-compose.yml` 里 `${...}` 引用）。

| 变量 | 必填 | 说明 |
|------|------|------|
| `MYSQL_ROOT_PASSWORD` | 是 | MySQL root 密码（仅初始化用） |
| `DB_USERNAME` | 是 | 应用数据库账号（MySQL 初始化会创建并授权） |
| `DB_PASSWORD` | 是 | 应用数据库密码 |
| `JWT_SECRET` | 是 | 生产必须替换，建议 ≥ 32 字节随机串 |
| `REDIS_PASSWORD` | 否 | 留空则无密码（内网可接受，公网建议设） |
| `ES_URIS` / `ES_USERNAME` / `ES_PASSWORD` | 否 | 可选，本次不配 |
| `MAIL_HOST` / `MAIL_PORT` / `MAIL_USERNAME` / `MAIL_PASSWORD` | 否 | 可选 |
| `CAS_SERVER_URL` / `CAS_CALLBACK_URL` / `CAS_APP_ID` | 否 | 可选（学校 CAS） |
| `FRONTEND_BASE_URL` | 否 | 可选（SSO 回跳） |

## 6. 计划采用的文件内容

### 6.1 `Dockerfile`

```dockerfile
# ---------- 构建阶段 ----------
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /build
# 先拷 pom 缓存依赖（后续改代码不重复下载）
COPY pom.xml .
RUN mvn -B -q dependency:go-offline
COPY src ./src
RUN mvn -B -q -DskipTests clean package

# ---------- 运行阶段 ----------
FROM eclipse-temurin:21-jre-jammy
# 健康检查需要 curl；非 root 运行
RUN apt-get update \
    && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd -r app && useradd -r -g app -d /app app

WORKDIR /app
COPY --from=build /build/target/*.jar app.jar
RUN mkdir -p /data/uploads && chown -R app:app /data/uploads

USER app
ENV TZ=Asia/Shanghai \
    JAVA_OPTS="-XX:MaxRAMPercentage=75.0 -XX:+UseG1GC"
EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=5s --start-period=60s --retries=5 \
    CMD curl -fsS http://localhost:8080/doc.html || exit 1
ENTRYPOINT ["sh", "-c", "java $JAVA_OPTS -jar app.jar"]
```

> 备选：体积更小可换 `eclipse-temurin:21-jre-alpine` + `apk add curl tzdata`；追求稳妥用 jammy（默认）。

### 6.2 `docker-compose.yml`

```yaml
services:
  mysql:
    # -debian（bookworm，x86-64 基线）而非默认 el9（x86-64-v2），兼容老 CPU/虚拟机
    image: mysql:8.0-debian
    container_name: pp-mysql
    restart: unless-stopped
    environment:
      MYSQL_ROOT_PASSWORD: ${MYSQL_ROOT_PASSWORD}
      MYSQL_DATABASE: policial_party_manager
      MYSQL_USER: ${DB_USERNAME}
      MYSQL_PASSWORD: ${DB_PASSWORD}
      TZ: Asia/Shanghai
    command:
      - --character-set-server=utf8mb4
      - --collation-server=utf8mb4_0900_ai_ci
    volumes:
      - mysql-data:/var/lib/mysql
      - ./docker/init.sql:/docker-entrypoint-initdb.d/01-init.sql:ro
    healthcheck:
      test: ["CMD", "mysqladmin", "ping", "-h", "127.0.0.1", "-u", "root", "-p$$MYSQL_ROOT_PASSWORD"]
      interval: 10s
      timeout: 5s
      retries: 12
    networks: [backend]

  redis:
    image: redis:7-alpine
    container_name: pp-redis
    restart: unless-stopped
    command: ["redis-server", "--appendonly", "yes"]
    volumes:
      - redis-data:/data
    healthcheck:
      test: ["CMD", "redis-cli", "ping"]
      interval: 10s
      timeout: 5s
      retries: 12
    networks: [backend]

  backend:
    build: .
    image: policial-party-manager:latest
    container_name: pp-backend
    restart: unless-stopped
    depends_on:
      mysql:
        condition: service_healthy
      redis:
        condition: service_healthy
    environment:
      # 覆盖 application.yaml 硬编码的 localhost 数据源
      SPRING_DATASOURCE_URL: jdbc:mysql://mysql:3306/policial_party_manager?useUnicode=true&characterEncoding=utf-8&serverTimezone=Asia/Shanghai
      DB_USERNAME: ${DB_USERNAME}
      DB_PASSWORD: ${DB_PASSWORD}
      REDIS_HOST: redis
      REDIS_PORT: "6379"
      REDIS_PASSWORD: ${REDIS_PASSWORD:-}
      JWT_SECRET: ${JWT_SECRET}
      APP_UPLOAD_DIR: /data/uploads
      # 可选：
      # ES_URIS: http://elasticsearch:9200
      # MAIL_HOST: smtp.qq.com
      # FRONTEND_BASE_URL: http://your-frontend
    volumes:
      - uploads:/data/uploads
    ports:
      - "8080:8080"
    networks: [backend]

volumes:
  mysql-data:
  redis-data:
  uploads:

networks:
  backend:
```

### 6.3 `docker/init.sql` 生成方式（落地时执行一次）

MySQL 首次初始化时按字母序执行 `/docker-entrypoint-initdb.d/*.sql`；我们用一条命令把 23 张表（按外键顺序）+ 两个种子合并成单文件：

```bash
ORDER="tb_user tb_role tb_activity_type tb_study tb_identity tb_role_permission tb_user_role tb_branch tb_user_detail tb_activity tb_activity_detail tb_activity_identity tb_sign_record tb_activity_signup tb_activity_leave tb_study_record tb_thought_report tb_news tb_notice tb_notice_top tb_identity_change tb_user_mentor tb_cultivation_material"
mkdir -p docker
{
  echo "CREATE DATABASE IF NOT EXISTS \`policial_party_manager\` DEFAULT CHARACTER SET utf8mb4 DEFAULT COLLATE utf8mb4_0900_ai_ci;"
  echo "USE \`policial_party_manager\`;"
  for t in $ORDER; do cat "sql/$t.sql"; echo; done
  cat <<'SQL'
-- 政治身份字典（databases.sql 原有种子）
INSERT INTO tb_identity (identity_name, level, role_id, description) VALUES
 ('普通学生',1,NULL,'非党员'),('入党申请人',2,NULL,'已提交申请'),('积极分子',3,NULL,'已确定为积极分子'),
 ('发展对象',4,NULL,'已确定为发展对象'),('预备党员',5,NULL,'已批准预备'),('正式党员',6,NULL,'已转正');
-- 系统角色种子（databases.sql 遗漏，缺失会导致启动抛「所选角色不存在」）
INSERT INTO tb_role (id, role_name, description) VALUES
 (1,'ROLE_SUPER_ADMIN','超级管理员'),(2,'ROLE_BRANCH_ADMIN','支部管理员'),(3,'ROLE_STUDENT','普通成员');
SQL
} > docker/init.sql
```

### 6.4 `.env.example`

```bash
# MySQL
MYSQL_ROOT_PASSWORD=change-me-root
DB_USERNAME=pp_app
DB_PASSWORD=change-me-app

# Redis（内网可留空）
REDIS_PASSWORD=

# 应用（生产必换，建议 openssl rand -base64 48）
JWT_SECRET=change-me-to-a-long-random-string

# 可选
# ES_URIS=http://localhost:9200
# MAIL_HOST=smtp.qq.com
# MAIL_USERNAME=xxx@qq.com
# MAIL_PASSWORD=xxx
# FRONTEND_BASE_URL=http://localhost:5173
```

## 7. 部署步骤（确认后按此执行）

1. 服务器安装 Docker + Docker Compose v2（`docker compose version`）。
2. 上传代码到服务器（或 git 拉取），在仓库根目录执行。
3. 生成 `docker/init.sql`（§6.3 命令）。
4. `cp .env.example .env` 并填入真实 `MYSQL_ROOT_PASSWORD` / `DB_PASSWORD` / `JWT_SECRET`。
5. `docker compose build` 构建镜像。
6. `docker compose up -d` 拉起全部服务。
7. 按 §8 验证。

## 8. 验证清单

| 检查 | 命令 / 预期 |
|------|------|
| 容器状态 | `docker compose ps` 三容器均 `healthy`/`Up` |
| 后端日志 | `docker compose logs -f backend` 出现 `Started PolicialPartyManagerApplication` |
| 文档页 | `curl -fsS http://localhost:8080/doc.html` 返回 200 |
| 登录 | `curl -s -X POST http://localhost:8080/api/v1/auth/login/userpass -H 'Content-Type: application/json' -d '{"username":"superadmin","password":"123456"}'` 返回 `code:200` 与 token |
| 受保护接口 | 用返回的 token 调 `GET /api/v4/admin/users/page` 返回 200 |

> 首次启动会由 `InitSuperAdminRunner` 创建 `superadmin/123456`（超管），生产环境上线后应立即改密。

## 9. 生产加固建议（本次范围外，供后续）

- **反向代理 + TLS**：前端加 Nginx/Caddy 终止 HTTPS，转发到 backend:8080。
- **健康检查**：当前用 `/doc.html` 兜底；建议引入 Spring Boot Actuator（`/actuator/health`），并在生产关闭 Knife4j 文档页。
- **密钥管理**：`JWT_SECRET`、数据库密码建议走 Docker secret / K8s Secret / Vault，而非明文 `.env`。
- **备份**：`mysql-data` 卷定期 `mysqldump` 备份；上传卷 `uploads` 一并备份。
- **非 root**：后端容器已用 `app` 用户运行。
- **资源限制**：给三个容器设置 `mem_limit`/`deploy.resources.limits`。
- **ES（可选）**：操作日志要落 ES 时，追加一个 `elasticsearch` 服务并设 `ES_URIS`。

## 10. 待你确认的事项

1. 镜像选择：默认 `eclipse-temurin:21-jre-jammy`（稳）还是 `alpine`（省体积）？
2. 数据库账号：用独立账号 `pp_app`（默认，最小权限）还是直接 `root`？
3. MySQL / Redis 是否要映射到宿主机端口（调试/备份用），默认**不暴露**？
4. 是否需要把 Elasticsearch 一起纳入本次部署，默认**不纳入**？
5. 服务器是否已有 Nginx/TLS，后端对外是否需要走域名 + HTTPS，默认**仅 8080 明文、内网**？
