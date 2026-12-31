# Security Policy

## Reporting a Vulnerability

Please report security vulnerabilities privately rather than opening a public
issue or pull request.

- **GitHub Private Security Advisory:** Use the **Report a vulnerability**
  action in the Security tab of this repository once it is public.
- **Direct Private Contact:** Reach Potafree LLC privately using the security
  and support contact listed at <https://shinphony.app/support/> (and
  <https://shinphony.app>).

Please include:

- The affected component (`native-ios`, `native-android`, `hook/`, or a shared
  native engine), version/commit, and platform
- Impact and threat scenario
- Minimal reproduction steps or proof-of-concept input

We aim to acknowledge reports within a few days and coordinate a fix and
release before public disclosure.

## Security Architecture Highlights

- **Direct SSH & Mosh connections:** Terminal sessions, SFTP file transfers,
  Git operations, and Remote Screen traffic connect directly between your mobile
  device and your host. There is no Shinphony user account and no SSH proxy.
- **Hardware-backed secrets:** On iOS, credentials and device-bound SSH keys
  use the Keychain / Secure Enclave with biometric constraints where enabled.
  On Android, credentials use Android Keystore / StrongBox (no deprecated
  `androidx.security:security-crypto`).
- **End-to-end encrypted notifications:** Optional push notifications and Live
  Activity route payloads are sealed on your host with X25519 + HKDF-SHA256 +
  ChaCha20-Poly1305 and opened on-device (including in the iOS Notification
  Service Extension).
- **Hardened native parsers:** Untrusted terminal VT streams (`libghostty-vt`),
  Markdown (`md4c`), and Mermaid flowcharts (`CMermaid`) enforce explicit input
  and allocation bounds.
- **Shinphony Hook least privilege:** See [hook/SECURITY.md](hook/SECURITY.md)
  for the Hook daemon threat model, TUF reproducible release verification, and
  relay Worker audit scope.

## Supported Versions

Security fixes are applied to the latest `main` branch and shipped in the next
official App Store, Google Play, and TUF-signed Hook releases.
