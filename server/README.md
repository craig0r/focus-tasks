# server

Focus Tasks sync server (shelf + SQLite). Protocol: root CLAUDE.md §4. Deployment: docs/deploy.md.

    $env:SYNC_TOKEN='dev-token-0123456789'; $env:DB_PATH='.\dev.db'; $env:BACKUP_DIR='off'; dart run bin/server.dart
    docker build -f server/Dockerfile -t focus-tasks-sync .   # from repo root
