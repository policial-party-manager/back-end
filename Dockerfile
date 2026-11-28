# ---------- 构建阶段 ----------
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /build
# 先拷 pom 缓存依赖（后续改代码不重复下载）
COPY pom.xml .
COPY maven-settings.xml .
RUN mvn -B -q -DskipTests -s maven-settings.xml dependency:go-offline || true
COPY src ./src
RUN mvn -B -q -DskipTests -s maven-settings.xml clean package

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
