# Governance

AeroDeck is led by its **Founder & Lead Maintainer, Belal Alswerki**, who has the final say on the roadmap, on
releases and on anything that touches flight safety.

## Roles

| Role | Who | May |
|---|---|---|
| Lead Maintainer | Belal Alswerki | merge, release, change governance, name maintainers |
| Maintainer | named by the Lead Maintainer in this file | review and merge in the components they look after |
| Contributor | anyone with an accepted change | open issues and pull requests, review |

Maintainers by component: none named yet; until then every pull request is reviewed by the Lead Maintainer
(see `.github/CODEOWNERS`).

## How decisions are made

- Day-to-day changes: a pull request with passing CI and one maintainer's review.
- **Safety-relevant changes** (anything in `core/Sources/AeroDeckCore/MAVLink/Outbound.swift`, the flight loop and its
  monitor, the reference pilot, the recordings, parameter writes, or `SAFETY.md`) need the Lead Maintainer's review,
  a numbered decision in `docs/engineering/DECISIONS.md` and a test that fails without the change.
- Larger changes (a new component, a new supported vehicle, a licence or governance change) start as an issue
  labelled `proposal` and are decided by the Lead Maintainer after at least seven days of discussion.

## Records

Decisions are appended, never rewritten, in `docs/engineering/DECISIONS.md`; the open work is in
`docs/engineering/BACKLOG.md` and the GitHub issues.
