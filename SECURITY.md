# Security policy

Wisp handles subscription credentials and private conversations, so security reports are welcome and taken seriously.

## Supported versions

Only the latest commit on the `main` branch is supported. Please reproduce issues there before reporting.

## Reporting a vulnerability

**Do not open a public issue for a vulnerability.**

Use GitHub's [private vulnerability reporting](https://github.com/sa4hnd/Wisp/security/advisories/new) for this repository. Include:

- What the issue is and what an attacker could do with it
- Steps to reproduce, with the affected file and commit if known
- Your iOS, watchOS and Xcode versions

**Never include real tokens, exports, API keys or private conversations in a report.** Use placeholders or revoked credentials.

The maintainers (Wisp contributors) will acknowledge a report as soon as possible, keep you informed, and credit you in the fix unless you prefer otherwise. Wisp is maintained by volunteers, so there is no guaranteed response time or bounty.

## In scope

- Credentials leaving the iOS Keychain, being logged, or being written to files, backups, the Watch or crash output
- Conversation data, memories or files sent anywhere other than the provider the user chose
- Temporary chats being persisted, indexed or sent to the Watch
- Code execution or data access from model output, OpenUI programs, generated files or imported JSON
- Weaknesses in the WebKit host, such as loading remote content or reaching native code it should not
- Watch connectivity messages that expose more than visible chat text, status and metadata

## Out of scope

- Behavior of OpenAI, Anthropic, AssemblyAI or Apple services. Report those to the provider.
- A provider changing, limiting or blocking its endpoints
- Attacks that need an unlocked, jailbroken or already compromised device
- Requests to help obtain credentials or bypass provider limits. These will be closed.

## If a credential is exposed

If you think a token or key was exposed, disconnect the plan in Wisp, revoke or rotate the credential with the provider (for example by signing out of all sessions or regenerating the key), and then reconnect.

## Guidance for contributors

- Never commit tokens, exports, keys, personal data or real conversation content, including in tests, fixtures, screenshots and logs.
- Store secrets in the Keychain with device-only accessibility. Do not use `UserDefaults`, `@AppStorage` or files for them.
- Do not log request headers, credentials or full request bodies.
- Keep the OpenUI host local: no arbitrary HTML, remote scripts or remote embeds.
