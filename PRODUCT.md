# Shinphony

<!-- impeccable:product-schema 1 -->

## Platform

ios

## Users

Developers using an iPhone or iPad to work on remote computers over SSH, including
people running Codex, Claude Code and other terminal agents away from their desk.

## Product Purpose

Connect to remote work, manage files and Git, upload screenshots to coding agents,
preview remote localhost websites, and return to a task when it needs attention.

## Operating Context

The existing app uses Flutter with native iOS bridges. Notifications are delivered
through a paired host helper and APNs; a background SSH connection is not required.
Existing SSH, tmux, files and browser workflows are already shipping.

## Capabilities and Constraints

- iOS task notifications are included in the free open-source app with no purchase or activation gate. (The desktop apps were discontinued on 2026-12-10.)
- This iteration adds Live Activities for the currently followed host, confirmed by
  the user on 2026-10-29. Show task status and a bounded excerpt, with a return to
  the host workspace; use an exact session route only when it is available.
- Live Activity remote delivery still needs deployment and device acceptance.
- First-version activation happens in the app. Remote push-to-start and lock-screen
  approval are future work, not claims made by the current UI.

## Brand Commitments

Preserve the established Shinphony interface and selectable workspace themes.
The user explicitly requested Impeccable's design standards for this work.

## Product Principles

- Keep the terminal usable and primary.
- Show enough context to make a notification meaningful.
- Keep setup simple and allow the user to leave while host work continues.
- Represent unknown, stale and failed state honestly.

## Evidence on Hand

Existing Flutter UI, `lib/src/workspace_design.dart`, `lib/src/workspace_theme.dart`,
and simulator captures under `docs/assets/impeccable-fixes-20261028/`.
