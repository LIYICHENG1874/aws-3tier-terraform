FROM maven:3.9-eclipse-temurin-17 AS build
WORKDIR /code
COPY backend/pom.xml backend/
COPY backend/src backend/src
COPY frontend frontend
RUN mvn -B -ntp -f backend/pom.xml package
FROM eclipse-temurin:17-jre
COPY --from=build /code/backend/target/opsdesk.jar /app.jar
USER 10001:10001
ENTRYPOINT ["java","-jar","/app.jar"]
