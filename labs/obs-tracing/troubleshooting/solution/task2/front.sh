# OTEL_PROPAGATORS=baggage wrote only the baggage header: no traceparent, so back started traces of its own.
# Without the line, the SDK uses its default, tracecontext,baggage.
sed -i '/^OTEL_PROPAGATORS=/d' /etc/shop.env
shop restart
