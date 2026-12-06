# syntax=docker/dockerfile:1
# Build context: the repository root.

FROM --platform=$BUILDPLATFORM golang:1.26.11 AS build
ARG TARGETOS
ARG TARGETARCH
ENV GOWORK=off
WORKDIR /src/api
COPY api/go.mod api/go.sum ./
RUN go mod download
COPY api/ ./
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
