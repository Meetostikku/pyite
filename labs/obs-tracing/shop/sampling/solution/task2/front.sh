# Task 2: head sampling: front keeps 1 trace in 10, and back follows front's decision
sed -i '/^OTEL_TRACES_SAMPLER/d' /etc/shop.env
printf 'OTEL_TRACES_SAMPLER=parentbased_traceidratio\nOTEL_TRACES_SAMPLER_ARG=0.1\n' >> /etc/shop.env
shop restart
