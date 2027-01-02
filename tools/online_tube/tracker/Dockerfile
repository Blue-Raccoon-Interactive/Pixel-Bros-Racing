FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl libfontconfig1 libgl1 libx11-6 libxcursor1 libxi6 libxinerama1 libxrandr2 \
    && rm -rf /var/lib/apt/lists/*

ARG GODOT_SHA256
COPY --chmod=0755 godot-linux-x86_64 /usr/local/bin/godot
RUN printf '%s  /usr/local/bin/godot\n' "$GODOT_SHA256" | sha256sum -c - \
    && test "$(godot --version)" = '4.7.2.stable.official.ed1daf0bf'

WORKDIR /tracker
COPY project.godot tube_tracker.gd ./
COPY --chmod=0755 entrypoint.sh /usr/local/bin/tracker-entrypoint
ENV PBR_TRACKER_BIND=127.0.0.1 PBR_TRACKER_PORT=17702 PBR_TRACKER_HEALTH_PORT=17703 HOME=/tmp
USER 65532:65532
ENTRYPOINT ["/usr/local/bin/tracker-entrypoint"]
