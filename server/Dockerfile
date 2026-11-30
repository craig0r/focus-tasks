# Build from the REPO ROOT so the path dependency on packages/core resolves:
#   docker build -f server/Dockerfile -t focus-tasks-server .
FROM dart:stable AS build

WORKDIR /src
COPY packages/core/pubspec.* packages/core/
COPY server/pubspec.* server/
RUN cd server && dart pub get

COPY packages/core packages/core
COPY server server
RUN cd server && dart build cli --target bin/server.dart -o output

# Milestone 7: storage uses sqlite3 via FFI, which needs libsqlite3. Switch
# this stage to debian:stable-slim + libsqlite3-0 then; scratch is fine for now.
FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /src/server/output/bundle/ /app/

ENV PORT=8080
EXPOSE 8080
CMD ["/app/bin/server"]
