FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /build
COPY pom.xml .
RUN mvn -B -q dependency:go-offline
COPY src ./src
RUN mvn -B -q clean package -DskipTests

FROM eclipse-temurin:21-jre-alpine
WORKDIR /app
COPY --from=build /build/target/heap-demo-1.0.0.jar app.jar

# No JAVA_TOOL_OPTIONS here on purpose. The whole point of this image is that
# the caller supplies the flags, so the broken and fixed configurations can be
# compared using the same image.
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
