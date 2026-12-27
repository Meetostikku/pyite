# Task 4: front records every trace again (the default sampler, parentbased_always_on)
sed -i '/^OTEL_TRACES_SAMPLER/d' /etc/shop.env
shop restart
