# Security policy

## Reporting a vulnerability

Please **do not open a public issue** for security problems. Use GitHub's private vulnerability
reporting (**Security → Report a vulnerability** in the repository). Include the macOS version,
Dually version, and steps to reproduce. You should get a reply within a week.

## Supported versions

Only the latest release gets security fixes.

## What Dually does and doesn't do

Dually has no network code, no analytics and no accounts. It needs one permission (System Audio
Recording) and keeps its settings in `~/Library/Application Support/Dually/` with owner-only file
permissions. The full threat model, the permission rationale, and the list of undocumented system
calls are in [docs/SECURITY.md](docs/SECURITY.md) and [docs/PERMISSIONS.md](docs/PERMISSIONS.md).
