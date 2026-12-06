# syntax=docker/dockerfile:1
# Build context: the repository root.
# The service config (powersync.yaml) is mounted at run time.
FROM journeyapps/powersync-service:1.29.1
COPY sync/sync-config.yaml /config/sync-config.yaml
