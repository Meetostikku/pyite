# Changelog

## 0.1.0 — public beta

The first public release. PYITE works end to end: install it, pick a lab, run real router software, watch
the protocol on the wire and check your work. Content and the UI still change often; feedback is welcome
(see [Reporting problems and contributing](README.md#reporting-problems-and-contributing)).

- **Course:** 23 modules and 517 lab items: 304 hands-on labs, 97 reading lessons, 115 all-FRR versions of
  SR Linux labs and a demo lab, organised into 83 series. Tracks run from start-here lessons, basics and
  switching through OSPF, IS-IS, BGP, the Internet edge, MPLS, segment routing, SRv6, data center fabrics,
  AI cluster networking, TCP, multicast, QoS, automation, OS and platform networking, WAN and VPNs,
  network security, a troubleshooting capstone and three big labs.
- **Workbooks:** concepts taught in each lab, Predict steps, simulated and live show cards, quizzes,
  generated packet and protocol figures, glossary hovers (635 terms), "Going deeper" folds and a
  Reference list. Every workbook had a depth review and an independent fact-check against primary sources
  (RFCs, vendor, FRR, SR Linux and kernel documentation, and the labs' own output) for this release.
- **Labs:** each lab's checks must fail on its starting configs and pass after its reference solution;
  all labs pass this test for 0.1.0. 32 troubleshooting labs give tickets to solve.
- **UI:** workbook, live topology with layers, router terminals, decoded flows and captures, the viewer's
  packet walk and experiments, Play lab, the lab builder, and lab packs (export and import).
- **Install:** one VM per host: Lima on macOS and Linux, Multipass on Windows 11. *FRR only* mode for
  smaller machines and fully open-source use.
- `labctl --version` prints the release.

Known limits are listed in [What's in 0.1.0](README.md#whats-in-010).
