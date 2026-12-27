# pyite/otel: the PYITE host node plus OpenTelemetry tracing, for the Observability area's tracing module
# (labs/obs-tracing): a lab's services trace with the OpenTelemetry Python SDK, send their spans to the
# OpenTelemetry Collector, and the Collector hands them to Jaeger, the trace store with its own web UI.
#   - the OpenTelemetry Collector, the project's `otelcol-k8s` distribution (Apache-2.0): its official build with
#     the OTLP receiver and exporters, the tail-sampling and probabilistic-sampler processors and the span-metrics
#     connector, at 51 MB (amd64 tarball) against `otelcol-contrib`'s 116 MB; installed as /usr/local/bin/otelcol-k8s
#   - Jaeger v2 (Apache-2.0), one binary with an in-memory trace store and the Jaeger UI
#   - the OpenTelemetry Python SDK, its OTLP/HTTP exporter and the Prometheus client library, in the venv
#     /opt/pyite/venv (requirements.txt: every line a pure-Python wheel pinned by version and sha256)
# Both release tarballs are checked against the sha256 their releases publish (otelcol-k8s_<v>_linux_<arch>.tar.gz.sha256;
# Jaeger's jaeger-<v>.sha256sum.txt for the tarball and jaeger-<v>-linux-<arch>.sha256sum.txt for the binary in it),
# and each binary's version and sha256 go into /opt/pyite/binaries.txt (lock.txt's "# bin" section). Nothing is
# started here: a lab starts each program from its own start script, and nothing is downloaded while a lab runs.
# Prometheus and Alertmanager (for the exemplar step) are pyite/host's. Built by scripts/install.sh after pyite/host.
FROM pyite/host:latest
ARG OTELCOL_VERSION=0.167.0
ARG JAEGER_VERSION=2.23.0
ARG TARGETARCH
RUN case "${TARGETARCH:-$(apk --print-arch)}" in \
      amd64|x86_64) arch=amd64; otel=9eb9c25c902641de23886a7b0e753fb8877af808872747d1e9b110277900718b; \
        jtar=4b7bd152ed31d2205e4e73b873d289c61cd3fabaecc86443070143448d40b753; \
        jbin=c6cea66870096a0af23cce386f35bff5540c21786d71ac6ced3060b754ce4423 ;; \
      arm64|aarch64) arch=arm64; otel=05c116d326b656b81aa144853cf5c9b9e98f964e6263a339cf3f5bf0c5041e1c; \
        jtar=cae0446021462a6da5e1dc2663d047450cb5974e4e398886d2adcaca05d26ab7; \
        jbin=32aa34107ea877aad36a7e4100af782b8263cc2d9af187f6633048bf065e6f26 ;; \
      *) echo "no OpenTelemetry Collector or Jaeger build for this architecture" >&2; exit 1 ;; \
    esac && \
    mkdir -p /tmp/otel /tmp/jaeger && cd /tmp && \
    curl -fsSL -o otel.tgz https://github.com/open-telemetry/opentelemetry-collector-releases/releases/download/v$OTELCOL_VERSION/otelcol-k8s_${OTELCOL_VERSION}_linux_$arch.tar.gz && \
    curl -fsSL -o jaeger.tgz https://github.com/jaegertracing/jaeger/releases/download/v$JAEGER_VERSION/jaeger-$JAEGER_VERSION-linux-$arch.tar.gz && \
    printf '%s  %s\n' "$otel" otel.tgz "$jtar" jaeger.tgz | sha256sum -c - && \
    tar -xzf otel.tgz -C /tmp/otel && tar -xzf jaeger.tgz -C /tmp/jaeger && \
    echo "$jbin  /tmp/jaeger/jaeger-$JAEGER_VERSION-linux-$arch/jaeger" | sha256sum -c - && \
    install -m 755 /tmp/otel/otelcol-k8s /usr/local/bin/otelcol-k8s && \
    install -m 755 /tmp/jaeger/jaeger-$JAEGER_VERSION-linux-$arch/jaeger /usr/local/bin/jaeger && \
    rm -rf /tmp/otel /tmp/jaeger /tmp/otel.tgz /tmp/jaeger.tgz && \
    otelcol-k8s --version | grep -q " $OTELCOL_VERSION" && jaeger version 2>&1 | grep -q "v$JAEGER_VERSION" && \
    echo "/usr/local/bin/otelcol-k8s $OTELCOL_VERSION $(sha256sum /usr/local/bin/otelcol-k8s | cut -d' ' -f1)" >> /opt/pyite/binaries.txt && \
    echo "/usr/local/bin/jaeger $JAEGER_VERSION $(sha256sum /usr/local/bin/jaeger | cut -d' ' -f1)" >> /opt/pyite/binaries.txt
# The venv sees Alpine's packages (--system-site-packages): requests and typing-extensions, which the SDK and its
# exporter need, come from Alpine 3.20, pinned here and in lock.txt; the wheels are installed with --no-deps.
COPY requirements.txt /opt/pyite/requirements.txt
RUN apk add --no-cache py3-requests=2.33.1-r0 py3-typing-extensions=4.11.0-r1 && \
    python3 -m venv --system-site-packages /opt/pyite/venv && \
    /opt/pyite/venv/bin/pip install --no-cache-dir --disable-pip-version-check --no-deps --require-hashes \
      --only-binary :all: -r /opt/pyite/requirements.txt && \
    /opt/pyite/venv/bin/python -c 'import opentelemetry.sdk.trace, opentelemetry.exporter.otlp.proto.http.trace_exporter, prometheus_client'
# the last step: the installed packages must match lock.txt (images/pins/pyite-lockcheck)
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
