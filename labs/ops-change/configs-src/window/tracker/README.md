# ops/tracker

Copperleaf IT operations' tickets: incidents, requests and change requests, one issue each.

## Change requests

Open one with the "Change request" form. Its labels are its state:

| Label | Set by | Means |
|---|---|---|
| `change` | the form | this issue is a change request |
| `chg:approved` | priya (service owner) | a normal change, reviewed by sam, approved to run in its window |
| `chg:standard` | the standard change template | pre-approved: the same steps each time, from a tested runbook |
| `chg:emergency` | whoever makes it | made during an incident to stop the damage, reviewed afterward |
| `chg:in-progress` | the change's engineer | the window is open: go was given |
| `chg:done`, `chg:rolled-back`, `chg:failed` | the change's engineer | how it ended, written when it closes |
| `chg:reviewed` | sam | an emergency change reviewed after the incident |

Words the team uses in comments: `/ready` (ready for approval), `/go` and `/no-go <reason>` (the decision before the
window opens). A pull request names its change request in its description: `Change: ops/tracker#<number>`.
