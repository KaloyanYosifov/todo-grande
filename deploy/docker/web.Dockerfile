# syntax=docker/dockerfile:1
# Build context: the repository root.

# ghcr.io/cirruslabs/flutter has no 3.47.9 image, so this stage gets the SDK from
# the release tag and checks the commit. The web output does not depend on the
# platform, so the stage runs on the build platform and not under emulation.
FROM --platform=$BUILDPLATFORM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979 AS web
ARG FLUTTER_VERSION=3.47.9
ARG FLUTTER_COMMIT=c197ca5199e9ee5661e865596c9c07294dfab51c
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl git unzip xz-utils \
    && rm -rf /var/lib/apt/lists/*
RUN git clone --quiet --depth 1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git /opt/flutter \
    && test "$(git -C /opt/flutter rev-parse HEAD)" = "$FLUTTER_COMMIT"
ENV PATH=/opt/flutter/bin:$PATH
RUN flutter --disable-analytics && flutter precache --web
WORKDIR /src/app
COPY app/pubspec.yaml app/pubspec.lock ./
RUN flutter pub get --enforce-lockfile
COPY app/lib/ lib/
COPY app/web/ web/
COPY app/assets/ assets/
# Gets the PowerSync web worker and sqlite3.wasm for this SDK version into web/.
RUN dart run powersync:setup_web
# The CSP allows only 'self', so CanvasKit must come from this image and not from the gstatic CDN.
RUN flutter build web --release --no-web-resources-cdn

FROM nginxinc/nginx-unprivileged:1.31.7-alpine
# The base image can lag behind the Alpine security fixes.
USER root
RUN apk upgrade --no-cache
USER 101
COPY deploy/docker/web-nginx.conf.template /etc/nginx/templates/default.conf.template
COPY --from=web /src/app/build/web/ /usr/share/nginx/html/
# The entrypoint substitutes only variables that are set. An unset variable
# stays as an nginx variable and nginx refuses to start.
ENV POWERSYNC_URL="" \
    POWERSYNC_WS_URL="" \
    AUTH_URL=""
EXPOSE 8080
