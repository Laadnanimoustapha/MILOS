# Security Policy

## Supported versions

Only the latest code on `main` (and the current release build) receives
security fixes. Older builds are not patched.

## Reporting a vulnerability

Please **do not** open a public issue for a security problem.

Report it privately through GitHub:

1. Open the repository's **Security** tab.
2. Choose **Report a vulnerability** (private advisory).
3. Describe the issue: what it is, steps to reproduce, the affected
   component (Flutter app, Rust backend, `/api/mcp` endpoint, sync), and
   what an attacker could gain.

You can also reach the maintainer directly through GitHub if the advisory
form is unavailable.

What to expect:

- Acknowledgment within **7 days**.
- An initial assessment within **14 days**.
- Coordinated disclosure: a fix is prepared before details are made
  public, and reporters who want credit are thanked in the fix notes.

## Scope

In scope:

- Authentication and JWT handling (`/api/auth/*`).
- Data isolation between users (backup sync, restore, reports, MCP).
- The MCP endpoint (`/api/mcp`) — including tool-level authorization.
- Injection or unsafe rendering in the app, web assets, or AI chat proxy.
- Any path that exposes one user's data or tokens to another user.

Out of scope:

- Social engineering and physical attacks.
- Vulnerabilities in third-party dependencies without a demonstrated
  impact on MILOS.
- Automated scanner output without a proof of concept.
- Issues in unmaintained or old builds.

## Safe harbor

Good-faith research that follows this policy will not be pursued legally.
Do not access, modify, or delete data beyond what is needed to demonstrate
the issue, do not degrade the service, and allow reasonable time for a fix
before any public disclosure.

## Bounties

This is a hobby project and there is currently no bug bounty program, but
valid reports are appreciated and credited on request.
