# Independently packaged, exact official release artifact; MIT provenance in PROVENANCE.md and LICENSE.
ARG GO_IMAGE=golang@sha256:d545147393d9f53226bb60624f0f53a6173493c9d3eb456ec800e15b9152036e
FROM ${GO_IMAGE} AS common
USER 0
FROM common AS probe
COPY build/health.go /tmp/health.go
RUN --network=none CGO_ENABLED=0 GOTOOLCHAIN=local go build -trimpath -ldflags='-s -w' -o /health /tmp/health.go
FROM common AS fetch-amd64
ADD --checksum=sha256:7482a95771c7ac7adf1b59dd1c471ca11ab54387c35557a209d09a7b363dcda4 https://github.com/syncthing/syncthing/releases/download/v2.2.0/syncthing-linux-amd64-v2.2.0.tar.gz /tmp/app
FROM common AS fetch-arm64
ADD --checksum=sha256:b318c3e4952685cc339587a5039a704e5f6c74fe39dd734b5623306f83ae4a36 https://github.com/syncthing/syncthing/releases/download/v2.2.0/syncthing-linux-arm64-v2.2.0.tar.gz /tmp/app
FROM fetch-${TARGETARCH} AS assemble
RUN --network=none set -eux; mkdir -p /out/usr/local/bin /out/usr/share/licenses/app /out/etc/ssl/certs /out/tmp /tmp/unpack; chmod 1777 /out/tmp; tar -xzf /tmp/app --strip-components=1 -C /tmp/unpack; cp /tmp/unpack/syncthing /out/usr/local/bin/; cp /tmp/unpack/LICENSE.txt /tmp/unpack/AUTHORS.txt /out/usr/share/licenses/app/; mkdir -p /out/syncthing/etc /out/syncthing/var /out/syncthing/share; cp /etc/ssl/certs/ca-certificates.crt /out/etc/ssl/certs/; printf 'root:x:0:0:root:/root:/sbin/nologin\napp:x:1000:1000:App:/app:/sbin/nologin\n' > /out/etc/passwd; printf 'root:x:0:\napp:x:1000:\n' > /out/etc/group; mkdir -p /out/app; chown -R 1000:1000 /out/app /out/syncthing/etc /out/syncthing/var /out/syncthing/share
COPY --from=probe /health /out/usr/local/bin/http-probe
COPY build/entrypoint.go /tmp/entrypoint.go
RUN --network=none CGO_ENABLED=0 GOTOOLCHAIN=local go build -trimpath -ldflags='-s -w' -o /out/usr/local/bin/entrypoint /tmp/entrypoint.go

FROM scratch
LABEL org.opencontainers.image.title="HHF syncthing" org.opencontainers.image.version="2.2.0" org.opencontainers.image.licenses="MPL-2.0 AND MIT"
ENV HOME=/app
COPY --from=assemble /out/ /
COPY licenses/upstream /usr/share/licenses/app/upstream-LICENSE
COPY LICENSE /usr/share/licenses/hhf-recipe/LICENSE
COPY --from=common /usr/local/go/LICENSE /usr/share/licenses/hhf-runtime/GO-LICENSE
COPY --from=common /usr/local/go/PATENTS /usr/share/licenses/hhf-runtime/GO-PATENTS
COPY --from=common /usr/share/doc/ca-certificates/copyright /usr/share/licenses/hhf-runtime/CA-CERTIFICATES-COPYRIGHT
USER 1000:1000
WORKDIR /syncthing
VOLUME ["/syncthing/etc","/syncthing/var","/syncthing/share"]
EXPOSE 8384 22000/tcp 22000/udp 21027/udp
HEALTHCHECK --interval=5s --timeout=2s --start-period=20s CMD ["/usr/local/bin/http-probe","http://127.0.0.1:8384/rest/noauth/health"]
ENTRYPOINT ["/usr/local/bin/entrypoint"]
