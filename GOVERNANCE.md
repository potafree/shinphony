# Governance

Shinphony is developed under a **BDFL (Benevolent Dictator For Life)**
governance model.

## Decision Authority

The project founder and **Potafree LLC** hold sole final authority over all
aspects of the project, including:

- Product direction, design standards (`DESIGN.md`), and roadmap across iOS,
  iPadOS, Android, and Shinphony Hook
- Architecture, protocol, energy-efficiency, and security design
- Official releases, App Store and Google Play distributions, TUF signing keys,
  and release metadata
- Pull request review and acceptance

Technical decisions are made in the interest of keeping Shinphony fast,
battery-respectful, auditable, and genuinely native on every supported platform.

## Contributions and Feedback

- **Issues and feedback are welcome.** Bug reports, documentation fixes, and
  concrete usability reports help improve the project.
- **Security vulnerabilities** must be reported privately as described in
  [SECURITY.md](SECURITY.md).
- **Open an issue before large changes.** Before spending time on a new
  feature, architectural change, or substantial refactor, please open an issue
  to discuss scope and whether it fits the roadmap.
- **Contributor License Agreement.** All contributions are subject to
  [CLA.md](CLA.md) so Potafree LLC can ship official App Store and Google Play
  releases alongside the open-source codebase.
- **No obligation to merge.** Submitting a pull request does not create an
  obligation for the maintainer to review, accept, or merge it, even if the
  implementation is complete. Unsolicited changes that fall outside the
  project's scope or design goals may be closed without merging.
- **No community voting.** Issue reactions, discussions, and polls are
  informational input only; project decisions are not made by community vote.

Contributor setup, build, test, and hygiene requirements are documented in
[CONTRIBUTING.md](CONTRIBUTING.md).

## Forks

The root Shinphony repository is licensed under the GNU Affero General Public
License Version 3 or later (see [LICENSE](LICENSE)), and `hook/` is licensed
under the Apache License 2.0 (see [hook/LICENSE](hook/LICENSE)), so you are free
to fork and modify the code for your own needs. If you redistribute a fork or
modified version, follow the license and attribution requirements in
[LICENSE](LICENSE) and [NOTICE](NOTICE), and the branding restrictions in
[TRADEMARKS.md](TRADEMARKS.md).
