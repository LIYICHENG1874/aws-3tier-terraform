# Maven と JDK を使って、API と画面を 1 つの実行可能な JAR にまとめる。
FROM maven:3.9-eclipse-temurin-17 AS build
WORKDIR /code
COPY backend/pom.xml backend/
COPY backend/src backend/src
COPY frontend frontend
RUN mvn -B -ntp -f backend/pom.xml package

# 実行用イメージには JRE と完成した JAR だけを用意し、ビルド環境を持ち込まない。
FROM eclipse-temurin:17-jre
COPY --from=build /code/backend/target/opsdesk.jar /app.jar

# アプリは root 権限を持たないユーザーで実行する。
USER 10001:10001
ENTRYPOINT ["java","-jar","/app.jar"]
