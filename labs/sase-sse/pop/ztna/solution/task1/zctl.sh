# Task 1: the private application as an OpenZiti service, and who may host it and who may dial it
ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y >/dev/null
ziti edge list configs 'name="hr-host"' | grep -q hr-host || \
  ziti edge create config hr-host host.v1 '{"protocol":"tcp","address":"10.0.1.10","port":80}'
ziti edge list configs 'name="hr-intercept"' | grep -q hr-intercept || \
  ziti edge create config hr-intercept intercept.v1 '{"protocols":["tcp"],"addresses":["hr.harbor.ziti"],"portRanges":[{"low":80,"high":80}]}'
ziti edge list services 'name="hr-app"' | grep -q hr-app || \
  ziti edge create service hr-app --configs hr-host,hr-intercept -a hr
ziti edge list service-policies 'name="hr-bind"' | grep -q hr-bind || \
  ziti edge create service-policy hr-bind Bind --service-roles '#hr' --identity-roles '#connectors'
ziti edge list service-policies 'name="hr-dial"' | grep -q hr-dial || \
  ziti edge create service-policy hr-dial Dial --service-roles '#hr' --identity-roles '#staff'
# the payroll console: its own service, which only the payroll administrators may dial
ziti edge list configs 'name="payroll-host"' | grep -q payroll-host || \
  ziti edge create config payroll-host host.v1 '{"protocol":"tcp","address":"10.0.2.10","port":80}'
ziti edge list services 'name="payroll-console"' | grep -q payroll-console || \
  ziti edge create service payroll-console --configs payroll-host -a payroll
ziti edge list service-policies 'name="payroll-bind"' | grep -q payroll-bind || \
  ziti edge create service-policy payroll-bind Bind --service-roles '#payroll' --identity-roles '#connectors'
ziti edge list service-policies 'name="payroll-dial"' | grep -q payroll-dial || \
  ziti edge create service-policy payroll-dial Dial --service-roles '#payroll' --identity-roles '#payroll-admins'
ziti edge list edge-router-policies 'name="all-routers"' | grep -q all-routers || \
  ziti edge create edge-router-policy all-routers --edge-router-roles '#all' --identity-roles '#all'
ziti edge list service-edge-router-policies 'name="all-services"' | grep -q all-services || \
  ziti edge create service-edge-router-policy all-services --edge-router-roles '#all' --service-roles '#all'
