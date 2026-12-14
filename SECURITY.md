# Security policy

C.L.U. runs AI-written code on your Mac and keeps personal conversations, so security is part of the design, not an add-on. The full threat model is in [docs/SECURITY_DESIGN.md](docs/SECURITY_DESIGN.md).

## Reporting a vulnerability

Please report security issues privately through GitHub: open the **Security** tab of this repository and choose **Report a vulnerability**. Do not open a public issue for anything that could put users at risk.

Helpful details to include:

- what an attacker could do, and what they would need (a web page, a link, local access)
- steps to reproduce, or a proof of concept
- the C.L.U. version (Settings shows it) and your macOS version

You should get a first response within 7 days. Fixes for confirmed issues are released as soon as practical and credited in the [CHANGELOG](CHANGELOG.md) unless you prefer otherwise.

## Supported versions

| Version | Supported |
| --- | --- |
| 2.1 (latest) | Yes |
| Older | No, please update |

## Scope

In scope: the C.L.U. app and its build scripts in this repository.

Out of scope: Ollama and the models it runs, macOS itself, and third-party services you choose to connect (Serper web search, Google). Report problems with those to their maintainers.
