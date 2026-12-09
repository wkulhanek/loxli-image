# LoxLI on Red Hat Hummingbird images.
#
# Two targets from one file (the loxli release binary is static musl, so no libc is needed):
#   web    - default image. `loxli web serve`. Base: hummingbird/static (no shell, no libc, no package
#            manager; only CA certs, tzdata and a non-root user).
#   backup - `loxli config pull`. Same binary on hummingbird/git, because loxli shells out to `git`
#            for config versioning.
#
# Build (multi-arch, no emulation needed: the fetch stage always runs on the build host):
#   podman build --platform linux/amd64,linux/arm64 --target web    --manifest localhost/loxli:latest .
#   podman build --platform linux/amd64,linux/arm64 --target backup --manifest localhost/loxli-backup:latest .
# Pin another release:  --build-arg LOXLI_VERSION=v0.97.0

ARG LOXLI_VERSION=v0.97.0

# ---- fetch: download and verify the release binary, prepare the root filesystem tree ------------
FROM --platform=$BUILDPLATFORM quay.io/hummingbird/curl:8-builder AS fetch
ARG LOXLI_VERSION
ARG TARGETARCH
USER root
WORKDIR /work
RUN set -eu; \
    case "${TARGETARCH}" in \
      amd64) arch=x86_64 ;; \
      arm64) arch=aarch64 ;; \
      *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    asset="loxli-linux-${arch}"; \
    base="https://github.com/discostu105/loxli/releases/download/${LOXLI_VERSION}"; \
    curl -fsSL --retry 3 -o "${asset}"        "${base}/${asset}"; \
    curl -fsSL --retry 3 -o "${asset}.sha256" "${base}/${asset}.sha256"; \
    sha256sum -c "${asset}.sha256"; \
    mkdir -p /rootfs/usr/local/bin /rootfs/home/loxli/.lox /rootfs/backup /rootfs/usr/share/licenses/loxli; \
    install -m 0755 "${asset}" /rootfs/usr/local/bin/loxli; \
    # Apache-2.0 section 4(a): ship the license of the redistributed loxli binary with it.
    curl -fsSL --retry 3 -o /rootfs/usr/share/licenses/loxli/LICENSE \
      "https://raw.githubusercontent.com/discostu105/loxli/${LOXLI_VERSION}/LICENSE"; \
    chmod 0644 /rootfs/usr/share/licenses/loxli/LICENSE; \
    chown -R 65532:65532 /rootfs/home/loxli /rootfs/backup

# ---- web (default target) -------------------------------------------------------------------------
FROM quay.io/hummingbird/static:latest AS web
COPY --from=fetch /rootfs/ /
# 65532 is the non-root user of the Hummingbird base images. The config volume is mounted at
# $HOME/.lox, which is where loxli looks for config.yaml, token.json, cache/ and web/.
USER 65532:65532
ENV HOME=/home/loxli
WORKDIR /home/loxli
EXPOSE 8480/tcp
ENTRYPOINT ["/usr/local/bin/loxli"]
# Listening on 0.0.0.0 inside the container is required for the published port to work; loxli then
# insists on LOX_WEB_PASSWORD. Restrict who can reach it with PublishPort=127.0.0.1:... on the host.
CMD ["web", "serve", "--listen", "0.0.0.0:8480"]

# ---- backup -----------------------------------------------------------------------------------------
FROM quay.io/hummingbird/git:latest AS backup
COPY --from=fetch /rootfs/ /
USER 65532:65532
ENV HOME=/home/loxli
WORKDIR /backup
# `loxli config pull` commits into the repo named by `config_repo` in config.yaml (set once with
# `loxli config init /backup`).
ENTRYPOINT ["/usr/local/bin/loxli"]
CMD ["config", "pull", "--quiet"]

# Building without --target yields the last stage, so make the default explicit: web.
FROM web
