# Security Policy

## Supported versions

Nui is distributed from the `main` branch and tagged releases on GitHub. Security
fixes are applied to `main` and the latest release line.

## Reporting a vulnerability

Please report security issues **privately** through GitHub's private vulnerability
reporting:

1. Open the repository's **Security** tab.
2. Select **Report a vulnerability**.
3. Include the affected platform (Apple or Android), steps to reproduce, impact,
   and any proof-of-concept or logs with secrets removed.

If private reporting is unavailable, contact the maintainer
[@derek-maurer](https://github.com/derek-maurer) privately on GitHub. Please do
not open a public issue for a vulnerability.

We aim to acknowledge reports on a best-effort basis and will coordinate
disclosure with you after a fix is available.

## Scope

In scope:

- Credential storage (Keychain / Android Keystore), token handling, and redaction
  of logs
- OAuth/PKCE flows, loopback callbacks, custom URL schemes/deep links, and MCP
  tool approval or permission bypasses
- TLS/certificate handling and cleartext-transport policy
- Local data storage, backups, exports, and cross-account data leakage
- Dependency vulnerabilities that affect the shipped apps

Out of scope:

- Vulnerabilities in a backend the user chooses to connect to (Open WebUI,
  Hermes, Ollama, OpenRouter, or an OpenAI-compatible server)
- Attacks that require an already-compromised device, unlocked physical access,
  or a malicious app with the same signing identity
- Social engineering and denial of service against third-party servers

## Handling sensitive data

Nui stores credentials in the platform secure store and redacts sensitive values
from diagnostic logs. When filing a report, never include real passwords, API
keys, OAuth tokens, or private conversation content. Use synthetic test data and
redact hostnames or account identifiers where possible.
