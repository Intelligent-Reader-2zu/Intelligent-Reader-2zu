FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /app
COPY pom.xml .
COPY src/ src/
RUN --mount=type=cache,target=/root/.m2/repository mvn -B -ntp -Dmaven.test.skip=true package

FROM eclipse-temurin:21-jre
WORKDIR /app
COPY --from=build /app/target/smartnote-server-*.jar app.jar
USER 10001:10001
EXPOSE 8001
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
