#!/bin/sh
# Task 3: ask from app1, as the billing team's application does. The query log keeps the record of this answer
# after Task 4 changes it. (labctl applies a task's files in node order, app1 before ctl: the answer is the same
# before and after billing.tf, since the corp.example forwarding rule wins over the private zone either way.)
dig +time=2 +tries=2 api.billing.corp.example A | grep -E "status:|^api"
exit 0
