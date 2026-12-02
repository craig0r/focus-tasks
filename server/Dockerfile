# Build from the REPO ROOT so the path dependency on packages/core resolves:
#   docker build -f server/Dockerfile -t focus-tasks-sync .
# (deploy/docker-compose.yml does this for you.)
FROM dart:stable AS build

WORKDIR /src
COPY packages/core/pubspec.* packages/core/
COPY server/pubspec.* server/
RUN cd server && dart pub get

COPY packages/core packages/core
COPY server server
# The sqlite3 package's build hook bundles libsqlite3 into output/bundle/lib.
RUN cd server && dart build cli --target bin/server.dart -o /out

# glibc is all the AOT binary and the bundled libsqlite3 need.
FROM debian:stable-slim
RUN useradd --system --uid 10001 --home-dir /data --shell /usr/sbin/nologin focus \
    && mkdir -p /data && chown focus:focus /data
COPY --from=build /out/bundle/ /app/

USER focus
ENV PORT=8080 \
    DB_PATH=/data/focus-tasks.db
VOLUME ["/data"]
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD ["/app/bin/server", "--health"]
ENTRYPOINT ["/app/bin/server"]
