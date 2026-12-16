# Releasing CrocApp

How CrocApp is signed, notarized, updated and uploaded, and the checklist for cutting a release. The toolchain, first build and verification harnesses are in `BUILDING.md`.

## Release channels

| Channel | What ships | Built by |
|---|---|---|
| Direct download | A Developer ID signed, notarized, stapled disk image for Apple silicon Macs. The app updates itself through Sparkle. Published on GitHub Releases. | `scripts/build-devid.sh`, run by `.github/workflows/release.yml` |
| App Store | iOS, iPadOS and macOS on one App Store Connect record (universal purchase), bundle ID `com.bakirgdev.CrocApp`. Builds upload to App Store Connect; a release goes through Submit for Review. | `scripts/build-appstore.sh` |

- The direct download is the `CrocApp Direct` target: macOS only, arm64, bundle ID `com.bakirgdev.CrocApp.direct`, product `CrocApp.app`. Its sources are the `app/CrocApp/` synchronized group plus `app/CrocAppDirect/`, built with the Swift condition `DIRECT`. It links Sparkle (SwiftPM, this target only) and shows **Check for Updates…** in the app menu.
- The App Store builds come from the `CrocApp` target and scheme. Its product is also `CrocApp.app`.
- One channel per Mac: both targets produce `CrocApp.app`, so the disk image copy replaces an App Store copy in /Applications. Their data stays apart (separate bundle IDs). The landing download section and the docs site install page say so; keep them in step.
- In one shared DerivedData, each scheme's build replaces the other's. The harness scripts and CI use their own `-derivedDataPath`; otherwise build Direct last.

## Direct download (Developer ID)

`scripts/build-devid.sh [out-dir]` builds the signed, notarized, stapled disk image. The default out-dir is `dist` and the output is `CrocApp-<version>-arm64.dmg`. In order, it:

1. Finds the "Developer ID Application" identity for team `HBSU359M33` by SHA-1 and archives the `CrocApp Direct` scheme (Release, arm64) with manual signing and the provisioning profile "CrocApp Direct Developer ID". Prints `archive: OK`.
2. Exports with `app/Config/ExportOptions-DevID.plist` and runs `codesign --verify --strict --deep`. Prints `DEVID-EXPORT-OK`.
3. Zips the app, notarizes it (`xcrun notarytool submit --wait`), staples it, and runs `syspolicy_check distribution` on the stapled app. Prints `DEVID-APP-NOTARIZED-OK`.
4. Builds the disk image with `scripts/build-dmg.sh` (prints `DMG-OK`), signs it with a timestamp, notarizes and staples it, then runs `stapler validate` and `spctl -a -vv -t open --context context:primary-signature`. Prints `DEVID-NOTARIZED-OK`.

Notes on the script:

- The app and the disk image are notarized separately, so an app copied out of the image opens offline on first launch.
- The script exits 1 when no Developer ID identity is present.
- It does not use `syspolicy_check notary-submission`. On macOS 27 that check fails every app that is not yet notarized ("Gatekeeper rejected this file"), so a real notarization problem is read from the notary log instead.
- `syspolicy_check distribution` needs a stapled app, which is why it runs after the app's notarization.
- `DEVID_WORK` sets the scratch directory (archive, DerivedData, logs).

To run it locally you need:

- A "Developer ID Application" identity for team `HBSU359M33` in the keychain search list.
- The "CrocApp Direct Developer ID" profile in `~/Library/Developer/Xcode/UserData/Provisioning Profiles/`.
- Notary credentials, one of:
  - a keychain profile, default `crocapp-notary` (set `NOTARY_KEYCHAIN_PROFILE` to use another name);
  - `NOTARY_KEY` (path to the `.p8`), `NOTARY_KEY_ID` and `NOTARY_ISSUER`, the form CI uses.
- `brew install create-dmg` (CI uses the release pinned in `release.yml`).

### The release workflow

`.github/workflows/release.yml` runs the same script. It starts on a `v*` tag push or on `workflow_dispatch`.

- **A tag run** runs the Go checks and a `gate` job, then the build job (which lints Swift formatting first). `gate` fails unless the tagged commit is on `main` and has a successful `ci pass` check run, so nothing is signed for a commit CI never passed.
  - It checks the tag against `MARKETING_VERSION` and against a dated heading in `CHANGELOG.md` (see "Each release").
  - It builds, signs and notarizes, then writes a signed `appcast.xml` with Sparkle's `generate_appcast`, seeded with the latest release's appcast and with the CHANGELOG section embedded as release notes.
  - It attests the stapled files, then publishes (as a draft until every file is attached) the disk image, `appcast.xml`, the `Croc.xcframework` zip and `SHA256SUMS.txt`.
  - It fails when the build number is not above every build in the published `appcast.xml`, because Sparkle only offers a higher `CFBundleVersion`.
- **A `workflow_dispatch` run** is a rehearsal. It skips the tag and CHANGELOG checks and the publish job, only warns about the build number, and publishes nothing. It embeds the `## [Unreleased]` section as the Sparkle notes, so the appcast step runs the way a tag run does. `scripts/release-check.sh` covers the checks it skips ("Each release", step 4). It can only run once the workflow is on `main`, because dispatch needs the workflow on the default branch and the environment allows `main`.
- **The build job** runs in the `release` environment: a required reviewer, and a deployment policy limited to branch `main` and tags `v*`.

Before it signs the appcast, the workflow checks that `SPARKLE_ED_PRIVATE_KEY` matches the built app's `SUPublicEDKey`. After signing, it checks that the new item carries `sparkle:edSignature`. With a mismatched key `generate_appcast` only warns, exits 0 and writes the item unsigned, which every client rejects.

The `release` environment holds seven secrets:

| Secret | Holds |
|---|---|
| `DEVID_P12_BASE64` | Developer ID Application certificate and key, base64 `.p12` |
| `DEVID_P12_PASSWORD` | the `.p12` password |
| `DEVID_PROFILE_BASE64` | the "CrocApp Direct Developer ID" profile, base64 |
| `ASC_KEY_P8` | App Store Connect API key (`.p8` text) used by `notarytool` |
| `ASC_KEY_ID` | that key's ID |
| `ASC_ISSUER_ID` | that key's issuer ID |
| `SPARKLE_ED_PRIVATE_KEY` | Sparkle Ed25519 release private key, passed to `generate_appcast` on stdin |

### Export options

Three export option files live under `app/Config/`. All share `teamID` `HBSU359M33` and `destination` `export`.

| File | `method` | Channel |
|---|---|---|
| `ExportOptions-DevID.plist` | `developer-id` | Direct download. Manual signing, `signingCertificate` "Developer ID Application", profile "CrocApp Direct Developer ID" for `com.bakirgdev.CrocApp.direct`. Used by `scripts/build-devid.sh`. |
| `ExportOptions-iOS.plist` | `app-store-connect` | iOS App Store, from the `CrocApp` scheme on `generic/platform=iOS`. Automatic signing. Used by `scripts/build-appstore.sh`. |
| `ExportOptions-MAS.plist` | `app-store-connect` | Mac App Store, from the `CrocApp` scheme on `generic/platform=macOS`. Same keys as the iOS file. Used by `scripts/build-appstore.sh`. |

The two App Store files also set `signingStyle` `automatic` and `manageAppVersionAndBuildNumber` false. `build-appstore.sh --upload` leaves the committed files alone: it sets `destination` to `upload` in a scratch copy, so they always describe an export to disk.

### Sparkle configuration

Two build settings on the `CrocApp Direct` target configure Sparkle:

- `SPARKLE_PUBLIC_ED_KEY` is the release public key (public by design). Read the current value from the pbxproj or the built app's `SUPublicEDKey`.
- `SPARKLE_FEED_URL` is `https://github.com/bakirgdev/CrocApp/releases/latest/download/appcast.xml`.

The release key is plain text that the owner keeps (made with `openssl`, see "One-time setup"), not a keychain item, so Sparkle's `generate_keys` is not used. The owner's copy is the `SPARKLE_ED_PRIVATE_KEY` secret.

## Disk image

The macOS download's Finder window is the first CrocApp anyone sees. `scripts/build-dmg.sh` passes this geometry to `create-dmg`, so change the script and this section together.

- **Window** 660×400, icons 128, the app at (165, 160) and the Applications alias at (495, 160). Positions are centers measured from the top of the area under the 32pt title bar. With the icons and their labels as one group, 160 centers it between the path bar on and off.
- **No background picture.** Finder draws a plain window that follows the system appearance: a white window with dark labels in Light, a dark window with white labels in Dark (verified on macOS 27). A picture is one fixed image in both appearances and makes Finder draw labels black over it. The Applications alias is the cue to drag.
- **Layout check.** After `create-dmg`, `scripts/build-dmg.sh` mounts the image read-only and fails when it has no `.DS_Store` (Finder never saved the layout) or still has a `.background` folder. For a local run, close other Finder windows first: with System Settings > Desktop & Dock > Prefer tabs set to Always, the window opens as a tab and `create-dmg` saved icon size 48 instead of 128.

## Testing a Sparkle update locally

This proves that a Release `CrocApp Direct` build installs a newer one. It uses a throwaway Ed25519 key, never the release key, and a feed on localhost. Sparkle accepts an `http` localhost feed and only logs a warning about HTTPS, so no ATS exception is needed.

Sparkle's tools come with the package, at `<DerivedData>/SourcePackages/artifacts/sparkle/Sparkle/bin/`. Work in a scratch directory with a `feed/` folder.

1. Make a throwaway key (raw 32-byte seed and public key, base64):
   ```bash
   openssl genpkey -algorithm ed25519 -out key.pem
   openssl pkey -in key.pem -outform DER | tail -c 32 | base64 > priv.b64
   openssl pkey -in key.pem -pubout -outform DER | tail -c 32 | base64 > pub.b64
   ```
2. Build twice, as build 1 and build 2, from `app/`:
   ```bash
   for N in 1 2; do
     xcodebuild -scheme 'CrocApp Direct' -configuration Release -destination 'platform=macOS' \
       -derivedDataPath "dd$N" -allowProvisioningUpdates CURRENT_PROJECT_VERSION=$N \
       "SPARKLE_PUBLIC_ED_KEY=$(cat pub.b64)" SPARKLE_FEED_URL=http://127.0.0.1:8765/appcast.xml build
   done
   ```
3. Zip build 2 into `feed/` and write the signed appcast:
   ```bash
   ditto -c -k --sequesterRsrc --keepParent dd2/Build/Products/Release/CrocApp.app feed/CrocApp-2.zip
   generate_appcast --ed-key-file - --download-url-prefix http://127.0.0.1:8765/ feed < priv.b64
   ```
4. Serve it: `cd feed && python3 -m http.server 8765 --bind 127.0.0.1`.
5. Copy build 1 somewhere writable (`ditto dd1/Build/Products/Release/CrocApp.app apps/CrocApp.app`) and launch it. Choose **Check for Updates…**, then **Install Update**, then **Install and Relaunch** in Sparkle's standard UI. From the second launch on, Sparkle first asks about automatic checks.
6. Expect the old process to exit, a new process to start, and `apps/CrocApp.app` to report `CFBundleVersion` 2.

A hang after **Install and Relaunch** on the first launch of the Direct bundle ID on a Mac was seen once and never reproduced (#213, closed). If it recurs, capture `log stream --predicate 'subsystem == "org.sparkle-project.Sparkle"'` and reopen that issue.

## App Store builds

`scripts/build-appstore.sh [--upload] [ios|macos]...` builds the `CrocApp` scheme (Release) for the App Store channels. No platform argument means both. For each platform it:

1. Archives for `generic/platform=iOS` or `generic/platform=macOS` and prints `<platform> archive: OK`.
2. Runs `xcodebuild -exportArchive` with `ExportOptions-iOS.plist` or `ExportOptions-MAS.plist`.
   - Without `--upload`, it writes `CrocApp.ipa` (iOS) or `CrocApp.pkg` (macOS) to the scratch directory and prints `APPSTORE-EXPORT-OK <platform>`. Nothing leaves the Mac.
   - With `--upload`, it sets `destination` to `upload` in a scratch copy of the plist and sends the build to App Store Connect. It prints `APPSTORE-UPLOAD-OK <platform>`.

`APPSTORE_WORK` sets the scratch directory (archives, DerivedData, per-step logs). The script deletes it first. On failure it prints the tail of the failing log and its path.

To run it you need:

- Xcode signed in to the Apple ID that belongs to team `HBSU359M33` (Settings > Accounts). Signing is automatic and cloud-managed through `-allowProvisioningUpdates`, so no Apple Distribution or Mac Installer certificate has to be in the keychain.
- `CrocKit/Croc.xcframework` built (`scripts/build-xcframework.sh`).
- The App Store Connect record "CrocApp" (iOS and macOS on one record, bundle ID `com.bakirgdev.CrocApp`).
- A build number App Store Connect has not seen for this version. The build number is always `CURRENT_PROJECT_VERSION` in `app/Config/Version.xcconfig` (`manageAppVersionAndBuildNumber` is false), and App Store Connect refuses a number it has already seen for that `MARKETING_VERSION`. Bump it in its own commit before every upload. Run the script without `--upload` first if the change is in doubt.

Facts about the upload that look like problems but are not:

- **`MinimumOSVersion = 100.0`.** gomobile writes this into the framework `Info.plist` (x/mobile `bind_iosapp.go`, an SwiftPM workaround). App Store Connect accepts it, so `build-xcframework.sh` does not patch it.
- **"Upload Symbols Failed".** This is the only warning, for `Croc.framework` (iOS) and `A` (macOS). Xcode embeds a 50 KB stub `Croc.framework` dylib with no dSYM, because the gomobile xcframework is a static archive linked into the app binary. It is not an ITMS warning.
- **App category.** `LSApplicationCategoryType` is `public.app-category.utilities`, set as `INFOPLIST_KEY_LSApplicationCategoryType` on `CrocApp` and `CrocApp Direct`. Without it the macOS archive warns "No App Category is set".

### Privacy manifest

`app/CrocApp/PrivacyInfo.xcprivacy` declares the required-reason APIs the Go engine reaches: `FileTimestamp` (`C617.1`, `3B52.1`) and `SystemBootTime` (`35F9.1`), besides `UserDefaults` (`CA92.1`). The engine is linked statically into the app binary and imports `stat`, `fstat`, `fstatat`, `lstat` and `mach_absolute_time` (checked with `nm -u`). It does not import `statfs`, `statvfs` or `getattrlist`, so there is no `DiskSpace` entry. Re-run `nm -u` after a croc or Go bump.

Each extension carries its own manifest. `app/CrocShare/PrivacyInfo.xcprivacy` declares `DiskSpace` (`E174.1`): `ShareStager` reads `volumeAvailableCapacityForImportantUsageKey` to refuse a copy that would not fit. `app/CrocWidgets/PrivacyInfo.xcprivacy` declares nothing. A required-reason API added to an extension needs its entry there, or App Store Connect answers with ITMS-91053 for that `.appex`.

### Checking the result of an upload

After every upload, confirm that both the iOS and the macOS build finished processing: `asc builds list --app 6805675003 --limit 2` shows each as `VALID`.

The owner decided two things here, so an agent does not raise them again:

- **No TestFlight testing.** No internal or external TestFlight group, tester or install, unless the owner asks for one. A release goes from upload to Submit for Review.
- **Apple's emails are the owner's.** ITMS warnings and other mail from Apple go to the owner, who passes on any at once. An agent never asks whether one arrived.

## Export compliance

Both app `Info.plist` files (`app/Config/CrocApp-Info.plist`, `app/Config/CrocApp-macOS-Info.plist`) set `ITSAppUsesNonExemptEncryption` to `false`. Setting it to `true` without an `ITSEncryptionExportComplianceCode` fails the upload with `Invalid Export Compliance Code`.

- `false` is a position, not only a way past the check. croc's encryption (AES-256-GCM, PAKE) is standard and its source is public, so the app relies on the open-source exemption (EAR 742.15(b)).
- Apple's own table makes `false` coherent only while France is excluded. The first App Store release therefore ships without France in its availability. A later release adds France after an ANSSI declaration, and the key then becomes `true` with an issued code.
- SIEC is no longer a separate question for the app: CrocApp has no curve setting and uses P-384 itself. croc still links the `siec` curve and a sender adopts its receiver's curve, so a CLI receiver can pick it (issue #115).
- If the exemption does not hold, set the key to `true` and add the `ITSEncryptionExportComplianceCode` that App Store Connect issues after the documentation is approved.

The research is in issue #115, and the answers to give if App Store Connect asks are in `docs/knowledge/app-store-listing.md`, "Export compliance". The owner's open action (the ANSSI declaration) is issue #115.

## One-time setup

These steps are done by a person, not by a script. Follow them on a new machine, or to rotate one item. Keep every secret in a password manager, and never paste key material into a shared terminal or chat.

1. **Agreements, tax and banking.** In App Store Connect, accept the Free Apps and Paid Apps agreements, fill in tax and bank details, and declare EU Digital Services Act trader status with public contact details. Before each release, check that no agreement shows as pending or needing re-acceptance.
2. **Developer ID Application certificate.**
   1. At developer.apple.com, Certificates, create a "Developer ID Application" certificate. The certificate signing request comes from Keychain Access, Certificate Assistant. Download the certificate and double-click it to install it into the login keychain.
   2. Check it: `security find-identity -v -p codesigning` lists "Developer ID Application" for team `HBSU359M33`.
   3. In Keychain Access, export the certificate with its private key as a `.p12` with a password. These become the `DEVID_P12_BASE64` and `DEVID_P12_PASSWORD` secrets.
3. **Notarization API key.** In App Store Connect, create a team API key (for example named "CrocApp notarization") with the Developer role, which is enough for `notarytool`. Download the `.p8` (Apple offers it once) and note the Key ID and Issuer ID. Then:
   ```bash
   xcrun notarytool store-credentials crocapp-notary --key <p8 path> --key-id <key id> --issuer <issuer id>
   xcrun notarytool history --keychain-profile crocapp-notary
   ```
   The second command answering confirms the key works. The three values are also the CI secrets `ASC_KEY_P8`, `ASC_KEY_ID` and `ASC_ISSUER_ID`.
4. **Bundle IDs and the App Store Connect record.** The targets use six bundle IDs: `com.bakirgdev.CrocApp`, `com.bakirgdev.CrocApp.CrocShare`, `com.bakirgdev.CrocApp.CrocWidgets`, `com.bakirgdev.CrocApp.direct`, `com.bakirgdev.CrocApp.direct.CrocShare` and `com.bakirgdev.CrocApp.direct.CrocWidgets`. Only the first four are registered on the developer portal. The two Direct extensions need no provisioning profile, so they were never registered: they use the team-prefixed group like the share extension. The `.CrocWidgets` iOS ID needs the `group.com.bakirgdev.CrocApp` group like `.CrocShare`. Xcode automatic signing creates them on the first signed build. On a new Mac, build once with `-allowProvisioningUpdates -allowProvisioningDeviceRegistration`, which registers the Mac as a development device and signs the app IDs with Associated Domains. The App Store Connect record "CrocApp" holds iOS and macOS on one record (universal purchase) under `com.bakirgdev.CrocApp`.
5. **Developer ID provisioning profile.** At developer.apple.com, Profiles, create a Developer ID profile named "CrocApp Direct Developer ID" for `com.bakirgdev.CrocApp.direct` with Associated Domains and App Groups (the share extension's team-prefixed group `HBSU359M33.com.bakirgdev.CrocApp.direct` is in the app's entitlements, and Xcode rejects a profile without the capability). Download it and copy it into `~/Library/Developer/Xcode/UserData/Provisioning Profiles/`, where `scripts/build-devid.sh` needs it. Its base64 is the `DEVID_PROFILE_BASE64` secret. Renew the profile before it expires.
6. **Sparkle release key.** In your own terminal:
   ```bash
   openssl genpkey -algorithm ed25519 -out k.pem && echo "private: $(openssl pkey -in k.pem -outform DER | tail -c 32 | base64)" && echo "public: $(openssl pkey -in k.pem -pubout -outform DER | tail -c 32 | base64)" && rm k.pem
   ```
   Save the `private:` line in the password manager. It becomes `SPARKLE_ED_PRIVATE_KEY`. Put the `public:` line in `SPARKLE_PUBLIC_ED_KEY` on the `CrocApp Direct` target. Changing the key breaks updates for every installed copy, because clients only accept items signed by the key their app carries.
7. **GitHub `release` environment and secrets.** The environment `release` has a required reviewer and a deployment policy that allows branch `main` and tags `v*`. To create or rotate a secret, pipe the value from a file so it is never printed or typed:
   ```bash
   gh secret set DEVID_P12_PASSWORD --env release < password.txt
   base64 < cert.p12 | gh secret set DEVID_P12_BASE64 --env release
   ```
   Use the `gh` account that matches the repo owner. After setting the secrets, check locally that the Sparkle private key derives the committed public key, the password opens the `.p12`, and the `.p8` with its key ID and issuer authenticates `notarytool history`.
8. **Physical devices.** An iPhone on iOS 26 or later with Developer Mode on, shown in Xcode's Devices and Simulators window, and Xcode signed in with the Apple ID that `scripts/build-appstore.sh` uses.

## Each release

1. **Bump the version.** In `app/Config/Version.xcconfig`, set `MARKETING_VERSION` for a new version, and raise `CURRENT_PROJECT_VERSION` for every upload or tag. Do this in its own pull request or commit. A tag run fails when the build number is not above every build in the published `appcast.xml`. App Store Connect refuses a build number it has already seen for that version.
2. **Write the CHANGELOG heading.** Rename `## [Unreleased]` and date it as `## [X.Y.Z] - YYYY-MM-DD` (Keep a Changelog). `release.yml` requires exactly that heading for the tagged version, requires the section to be non-empty, and publishes the section as the release notes and the Sparkle notes. `X.Y.Z` must be a plain dotted version. Add the `[X.Y.Z]:` link line at the end of `CHANGELOG.md` too.
3. **Rehearse.** With the change on `main`, start the workflow from GitHub Actions with `workflow_dispatch`. Approve the `release` environment deployment as the required reviewer (in the run's page, or with `gh api -X POST repos/<owner>/<repo>/actions/runs/<id>/pending_deployments -F 'environment_ids[]=<env id>' -f state=approved -f comment=...`). The rehearsal builds, signs, notarizes and writes the appcast, and publishes nothing.
4. **Tag.** On an up-to-date `main`, run `scripts/release-check.sh X.Y.Z`: it checks what the tag run checks and the rehearsal skips (`MARKETING_VERSION`, the dated CHANGELOG heading, its `[X.Y.Z]:` link and a section the release notes will not cut short, a build number above the published appcast, no existing release or tag). The `v*` tag ruleset forbids deleting or moving a tag, so a tag run that fails burns the version. Then wait for `ci pass` on that commit on `main`, tag it as `vX.Y.Z` and push the tag. Approve the `release` environment again. If `gate` failed because main's CI had not finished, re-run the failed jobs once it is green: a re-run keeps the tag, so the version is not burned.
5. **Verify the published DMG.** Download it from the release and run `xcrun stapler validate <dmg>` and `spctl -a -vv -t open --context context:primary-signature <dmg>`. Expect "Notarized Developer ID". Compare it against `SHA256SUMS.txt`, and run `gh attestation verify <file> --repo bakirgdev/CrocApp`.
6. **Check Sparkle.** Confirm the new item in `appcast.xml` carries `sparkle:edSignature`. That is the whole check: the owner treats Sparkle updates as working, so a release does not install an older build to watch it update.
7. **Upload App Store builds** when the release includes the App Store: run `scripts/build-appstore.sh --upload`, then follow "Checking the result of an upload". It prints `APPSTORE-UPLOAD-OK ios` and `APPSTORE-UPLOAD-OK macos`.
8. **Run the device checklist** in `docs/knowledge/device-test-checklist.md` on a physical iPhone: the whole list before a minor (`X.Y+1.0`), only the sections the change touches for a patch (`X.Y.Z+1`).
9. **Submit for Review.** Fill the listing from `docs/knowledge/app-store-listing.md`, work through its "Open checks before submitting", then follow its "Submitting". The Larger Text and Sufficient Contrast declarations are still open: they are app-level, so they are published whenever the live version passes their checks, with or without a submission (that section's accessibility bullet, issue #329).

The websites carry no version number, and `scripts/assemble-site.sh` writes the landing sitemap from git dates. Write the repo as if both App Stores already carry the new version: no "in review" status sentence anywhere. A release is finished once both platforms are submitted. App Review approves nearly every submission within two days, and the owner comes back only when a version is rejected, so nobody waits for or asks about approval.

## Calendar and cadence

One maintainer holds the Apple account, the signing secrets, the domain and repository admin. Credentials live in the maintainer's password manager, so nobody else can renew a certificate or ship a release today.

| When | What |
| --- | --- |
| Each croc release | Read it within 3 days (see "croc updates"). Watch croc's releases on GitHub (Watch, Custom, Releases) so the notification starts the clock; the croc Dependabot PR follows 1 to 3 days later |
| Monthly, after the 1st | Read the "Pinned versions to update" issue (`.github/workflows/pin-watch.yml`) and the `github-actions` Dependabot PR; merge what is green |
| A month before the Developer ID certificate expires (developer.apple.com, Certificates) | Renew the certificate and its profile ("One-time setup", steps 2 and 5) |
| A month before the `Expires` field lapses | Bump `Expires` in `web/landing/.well-known/security.txt` |
| Yearly, before the renewal date in the Apple Developer account | Renew the Apple Developer Program membership |
| Whenever App Store Connect shows one | Accept the updated agreements; uploads are blocked until then |
| June (WWDC) to September | Build on the new Xcode beta from the third beta, and ship a compatibility release by the OS launch |

### If nobody touches the repo

These break quietly after months of inactivity. The certificate, `security.txt`, membership and agreement rows above cover the rest.

- **Scheduled workflows stop.** GitHub disables them in a public repo after 60 days without repository activity: `go-weekly.yml` (govulncheck), `codeql.yml`, `scorecard.yml` and `pin-watch.yml`. Re-enable each in the Actions tab.
- **A runner image retires the Xcode build.** The pin is `.xcode-version` and the runner label is `xcode-27`; `pin-watch` reports it (`BUILDING.md`, "When the toolchain changes").
- **Apple raises the minimum Xcode and SDK for App Store uploads**, usually in spring. Check Apple's upload requirements each spring; an upload built with an older SDK is refused.

### croc updates

Owner decision, 14 November 2026, also stated publicly in schollz/croc#1427. The rule is about reading, not about the version number on the release.

- Read the diff of every croc release, including its dependency diffs, within 3 days.
- Take security, protocol and bug fixes at once.
- Ship croc majors and minors within 7 days of the release, at the latest patch, once `docs/knowledge/croc-upgrade-playbook.md` and the interop harness pass. A major is a new module path (`/v12`) that Dependabot does not propose, so the release notification starts that bump.
- Skip a patch only after its diff shows no effect on CrocApp. A release labelled a dependency update can carry a fix: croc 11.6.5 was labelled that way and carried a pake panic fix.
- Take only released croc versions, never a commit or a fix from croc's `main` that no release carries (owner decision, 11 December 2026). A fix that is not released waits for its release.
- Hold a release back when it breaks progress, interop or error classification, and say why in the hold's issue.

### OS cycle

- Support iOS, iPadOS and macOS 26 and later. A new OS release does not raise the minimum; raising it is a separate decision.
- Test on betas from the third beta, and file Feedback for regressions in system frameworks instead of working around them early.
- The Xcode pin follows `BUILDING.md`, "When the toolchain changes". A release candidate never builds a release.

### Rhythm

- Ship when ready, with no fixed rhythm. A patch (`X.Y.Z+1`) carries fixes, toolchain bumps and small polish; a minor (`X.Y+1.0`) carries features or visible UI changes.
- The disk image and both App Store builds come from the same commit and version. The disk image ships first because it needs no review; the App Store builds follow when App Review allows.
- A security fix ships as a disk image first (Sparkle reaches Direct users within a day), then as App Store builds with an expedited review request. Reports and response times are in `SECURITY.md`.
- The app collects no data. Crashes are read in Xcode Organizer, and downloads in App Store Connect and on the GitHub release assets.
