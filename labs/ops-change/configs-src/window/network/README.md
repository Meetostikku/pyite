# netops/network

What each Copperleaf router should run: `routers/<router>.conf`, its whole FRR configuration (edge1, edge2, core1,
core2). The providers' routers (isp1, isp2) are not ours and are not here.

## How a change reaches the routers

1. Open a change request in `ops/tracker` (the "Change request" form) and get it approved: priya adds
   `chg:approved` to a normal change; a standard change carries `chg:standard` from its template.
2. Make the change on a branch and open a pull request to `main`. Its description names the change request on a
   line of its own: `Change: ops/tracker#<number>`.
3. The pipeline checks the pull request: the change request is approved and open, no change freeze is on
   (`change/freeze.yaml`), and FRR on each router accepts the new configuration (a dry run). sam reviews it.
4. Merged, the pipeline checks the same again and deploys `routers/*.conf` to the routers through their deploy
   API (netapply), which applies only the difference.

A drain (`max-metric router-lsa administrative`, `bgp graceful-shutdown`) is not written here: it belongs to the
change window, and a deploy leaves a router drained or not as it finds it.

Never change a router by hand without the same change here: the next deploy undoes it.
