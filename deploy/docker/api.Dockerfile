# syntax=docker/dockerfile:1
# Build context: the repository root.
#
# go-shares is a private module. A release build passes a read-only GitHub
# token as the BuildKit secret gh_token:
#   docker build --secret id=gh_token,env=GH_TOKEN -f deploy/docker/api.Dockerfile .
#
# Until go-shares v0.1.0 has a tag, the local Compose stacks pass a local
# go-shares checkout as the named build context "go-shares". The named context
# replaces the empty stage below, and the build stage then points the module
# at it with a replace directive. Without the context the stage stays empty and
# the build uses the version in api/go.mod.
FROM scratch AS go-shares

FROM --platform=$BUILDPLATFORM golang:1.26.11 AS build
ARG TARGETOS
ARG TARGETARCH
ENV GOPRIVATE=github.com/KaloyanYosifov/* \
    GOWORK=off
WORKDIR /src/api
COPY --from=go-shares / /src/go-shares/
COPY api/go.mod api/go.sum ./
RUN if [ -f /src/go-shares/go.mod ]; then \
        go mod edit -replace=github.com/KaloyanYosifov/go-shares=/src/go-shares; \
    fi
# The token is only in this RUN. The git config that holds it is removed at
# the end of the same RUN, so no layer has it.
RUN --mount=type=secret,id=gh_token \
    if [ -f /run/secrets/gh_token ]; then \
        git config --global url."https://x-access-token:$(cat /run/secrets/gh_token)@github.com/".insteadOf "https://github.com/"; \
    fi; \
    go mod download; status=$?; \
    rm -f /root/.gitconfig; \
    exit $status
COPY api/ ./
# COPY api/ brings back the go.mod without the replace directive.
RUN if [ -f /src/go-shares/go.mod ]; then \
        go mod edit -replace=github.com/KaloyanYosifov/go-shares=/src/go-shares; \
    fi
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags="-s -w" -o /out/tgapi ./cmd/tgapi

FROM build AS build-fakegoogle
ARG TARGETOS
ARG TARGETARCH
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags="-s -w" -o /out/fakegoogle ./cmd/fakegoogle

# The fake Google server for the tests and the e2e stack:
#   docker build --target fakegoogle -f deploy/docker/api.Dockerfile .
FROM gcr.io/distroless/static-debian12:nonroot AS fakegoogle
COPY --from=build-fakegoogle /out/fakegoogle /fakegoogle
USER 65532:65532
EXPOSE 8099
ENTRYPOINT ["/fakegoogle"]

# The default target: the api.
FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/tgapi /tgapi
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/tgapi"]
CMD ["serve"]
