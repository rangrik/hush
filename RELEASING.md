# Releasing Hush

The [Build Hush workflow](.github/workflows/build.yml) builds a universal application on pull requests and assigns a new version to each push to `main`. When a push contains several commits, the draft points to the tip of that push. Re-running a workflow keeps the same version. The workflow leaves every release in draft and keeps installers out of public workflow artifacts.

## Configure signing

With no release credentials configured, GitHub Actions validates the universal build and attaches `Hush-development-macOS.zip` to the private draft. Repository collaborators with write access can download it from [Releases](https://github.com/rangrik/hush/releases) to test on their Macs. The development ZIP uses ad-hoc signing and has no update feed. To prepare signed release candidates, add the following in the repository's **Settings → Secrets and variables → Actions**.

| Secret or variable | Value |
| --- | --- |
| Secret `APPLE_CERTIFICATE_P12_BASE64` | Base64-encoded password-protected export of a **Developer ID Application** certificate and its private key |
| Secret `APPLE_CERTIFICATE_PASSWORD` | Password for the `.p12` export |
| Secret `APPLE_NOTARY_KEY_P8_BASE64` | Base64-encoded App Store Connect team API private key for Apple notarization |
| Secret `APPLE_NOTARY_KEY_ID` | Key ID shown by App Store Connect |
| Secret `APPLE_NOTARY_ISSUER_ID` | Team issuer ID shown by App Store Connect |
| Secret `HUSH_UPDATE_PRIVATE_KEY` | The private key exported by Sparkle's `generate_keys` tool |
| Variable `HUSH_UPDATE_PUBLIC_KEY` | The matching public key printed by Sparkle's `generate_keys` tool |
| Variable `HUSH_UPDATE_FEED_URL` | Optional HTTPS appcast URL. The default is the repository's latest-release `appcast.xml` download URL. |

Use the [Apple Developer ID certificate guide](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) for the certificate, [Apple's notarization documentation](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow/) for API authentication, and [Sparkle's signing guide](https://sparkle-project.org/documentation/#3-segue-for-security-concerns) for a dedicated Hush EdDSA keypair. Store private material in Keychain or GitHub Actions secrets. The app bundle embeds the public key only.

After configuring signing, re-run the desired main-branch workflow or push a new commit. The workflow replaces any development ZIP in that draft with the notarized universal ZIP, signed `appcast.xml`, and checksums. Download the ZIP privately from the draft to verify it on a Mac before publishing. The default update feed becomes available when a signed draft is intentionally published as the latest release. Publish the ZIP and its unchanged appcast together.

## Build locally with signing

Pass `HUSH_SIGN_IDENTITY` to select a local Keychain identity. Use the full `Developer ID Application: …` label for hardened distribution signing. Set `HUSH_UPDATE_FEED_URL` and `HUSH_UPDATE_PUBLIC_KEY` together to build with Sparkle and enable manual update checks. The local package script signs the app. The release workflow also notarizes the app and signs its update archive and appcast.

For a local build of just the updater integration, `HUSH_ENABLE_UPDATER=1 ./script/build_and_run.sh --package` embeds Sparkle and leaves the update controls unavailable until a trusted feed has been configured.
