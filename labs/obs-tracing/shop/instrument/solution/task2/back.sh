# Task 2: turn the OpenTelemetry SDK on and restart the service
sed -i 's/^OTEL_SDK_DISABLED=true/OTEL_SDK_DISABLED=false/' /etc/shop.env
shop restart
