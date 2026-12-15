# Contributing to Wisp

Thanks for helping. Bug reports, fixes, accessibility improvements, documentation and new features are all welcome.

## Before you start

- For anything larger than a small fix, open an issue first so we can agree on the approach.
- Report security issues privately as described in [SECURITY.md](SECURITY.md), not in public issues.
- By contributing, you agree that your contribution is released under the project's [MIT License](LICENSE).

## Development setup

1. Fork and clone the repository, then open `Prism.xcodeproj` in Xcode 26 or later.
2. Set your own development team and replace the `org.example.wisp` bundle identifiers, as described in the [README](README.md#signing-and-bundle-identifiers). **Do not commit your team ID or personal bundle identifiers.** Keep those changes local or revert them before opening a pull request.
3. If you change targets, sources or build settings, edit `project.yml` and run `xcodegen generate`, then commit both `project.yml` and the regenerated `Prism.xcodeproj`.
4. Build the **Prism** scheme. It includes the widgets and the Watch app.

Project layout:

| Path | Contents |
| --- | --- |
| `Prism/` | iOS app (SwiftUI) |
| `Watch/` | watchOS app |
| `Companion/` | Code shared by the iPhone and Watch |
| `Shared/` | Code shared with the widget extension |
| `Widgets/` | Widgets and Live Activities |
| `OpenUI/` | Source for the bundled OpenUI renderer (built into `Prism/Web`) |
| `Vendor/` | Vendored dependencies |
| `Scripts/` | Watch animation rendering and checks |
| `UITests/` | UI tests |

## Making changes

- Follow the existing style: SwiftUI, Swift concurrency, small focused types and no new dependencies without discussion.
- Support Dynamic Type, VoiceOver, Reduce Motion and Low Power Mode. New animations must stop or pause when Reduce Motion is on.
- Keep everything local. Do not add analytics, telemetry, a backend or requests to any service the user did not choose.
- Keep all user-facing defaults generic. No personal names, accounts, schools or courses in code, prompts or sample data.
- If you edit the Metal shaders, regenerate the Watch frames with `swift Scripts/render-watch-effects.swift` and run the Watch check from the README.
- If you edit `OpenUI/`, run `npm ci && npm run build` with Node 24 or later and commit the rebuilt files in `Prism/Web`.
- Update the README when you change setup steps, settings, data flow or limitations.

## Credentials and provider rules

- Never commit tokens, exports, API keys or real conversations. Use obvious placeholders in tests and examples.
- Contributions that obtain credentials for users, extract tokens from other apps, share accounts, or evade provider rate limits, usage limits or other restrictions will not be accepted.
- Wisp must keep working within each provider's terms. If a provider changes an endpoint, prefer failing clearly over working around their controls.

## Testing

- Build and run on a device or simulator for the iOS and Watch targets you touched.
- Run the UI tests in the Prism scheme when you change chat, settings or navigation.
- Test with your own accounts only, and remove any personal data from screenshots and logs before sharing them.

## Pull requests

- Keep each pull request focused on one change and describe what changed and why.
- Include screenshots or a short recording for UI changes.
- Note any provider behavior your change depends on.
- Make sure the project builds and no secrets, signing settings or personal data are included.

Wisp is maintained by Wisp contributors in their spare time, so reviews may take a while. Thank you for your patience.
