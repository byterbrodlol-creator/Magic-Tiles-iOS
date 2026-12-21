# Native MEGA release gate (Android)

**Direct account sign-in is disabled.** The app ignores any legacy `.mega-sdk` staging directory and does not instantiate the Java/JNI gateway. Old cloud slots cannot open stored MEGA sessions or transfer files through the native bridge. A user-selected folder offered by the Android Files picker is a separate, system-mediated flow.

`OfficialMegaGateway.kt` is retained outside app sources as the API adapter for review. The previous ARM64 probe verified linking/exports and 16 KiB alignment only. It did not establish TLS trust behavior or authorize account use. The v10.3.1 example's dated TLS dependency pins are not the release recipe. Vendor endpoint trust and pinning also need an audited, supported configuration; changing library versions does not validate the native request path.

## Stage verifiable sources

On a Linux host with Python 3, GNU coreutils and curl, run:

```sh
bash android/scripts/prepare-mega.sh /absolute/path/outside/the/repo/mega-review-sources
```

Append `--offline-from /path/to/archives` to validate files already downloaded. The output must be new and outside the checkout. The command stages three inert archives and a SHA-256 manifest. It never unpacks/executes the old vendor build script, stages an APK source set, reads credentials or contacts an account endpoint.

The review pins are [OpenSSL 3.5.10 LTS](https://openssl-library.org/source/index.html) (3.5 support through April 2030), [curl 8.24.0](https://curl.se/download.html) and the existing [official MEGA SDK v10.3.1 revision](https://github.com/meganz/sdk/tree/1c13b13cb90c77f61e38d228b73a4a6fa8df67ca) **as a source/API baseline only**. TLS digests and sizes come from the upstream [OpenSSL release](https://github.com/openssl/openssl/releases/tag/openssl-3.5.10) and [curl release](https://github.com/curl/curl/releases/tag/curl-8_24_0); revalidate the support status and pins when integrating. The lock does not approve any of the legacy example's remaining transitive dependencies.

## Before enabling direct accounts

1. Choose a supported official SDK/transport, use the same public MEGA API contract, pin all native inputs, and review the vendor TLS and endpoint-verification configuration for both API and data requests. No certificate, hostname, pin or downgrade bypass.
2. With no real-account data, verify trusted and rejected certificate chains, hostname matching, required pins and allowed protocol versions using a local trust fixture. Confirm failure is closed, including redirects and unavailable/unsupported ABIs. Inspect matching generated bindings, native dependencies and 16 KiB alignment.
3. On an authorized test account and device, verify isolated login/MFA, range and write paths only after transport review passes. Until then, do not package or activate the SDK; arbitrary local files or a build flag must not remove the production gate.
