FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends coturn \
    && rm -rf /var/lib/apt/lists/*

COPY turnserver.conf /etc/pbr-turnserver.conf
COPY --chmod=0755 entrypoint.sh /usr/local/bin/pbr-turn-entrypoint
USER 65532:65532
ENTRYPOINT ["/usr/local/bin/pbr-turn-entrypoint"]
