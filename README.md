# CipherFrame

A self-hosted, post-quantum **Instagram clone built on the Cipher Station protocol**. Your
photos and videos live on a station *you* run — there's no company in the middle,
no account to ban, and content is encrypted with ML-KEM-768 / ML-DSA-65 before it
ever leaves your control.

It reuses the CipherVault pairing + crypto foundation and adds an Instagram UX on top.

## Features

| # | Feature | Where |
|---|---------|-------|
| 1 | Follow / unfollow other stations | `Features/Profile`, `AppEnvironment.follow/unfollow` |
| 2 | Posting (photo & video) | `Features/Composer` |
| 3 | Public / private account + **migration** (re-encrypts public CIDs into per-follower envelopes) | `Features/Privacy`, station `cipher_station/privacy.py` |
| 4 | 10 Kodachrome-inspired filters | `Features/Composer/KodachromeFilters.swift` |
| 5 | Chronological feed aggregated from followed manifests | `Features/Feed/FeedAggregator.swift` |
| 6 | Short video (capture, poster frame, in-feed playback) | `Features/Composer`, `Features/Feed/PostMediaView.swift` |
| 7 | Profile picture (public) | `Features/Profile/EditProfileView.swift` → `POST /profile/avatar` |
| 8 | Profile bio (public) | same |
| 9 | Profile link (public) | same |
| 10 | Profile name / username (public) | same |

The 5-tab shell (Feed · Explore · ➕ · Activity · Profile) mirrors Instagram; the
center button opens the composer modally.

## Architecture

```
CipherFrame/
├── App/            CipherFrameApp, RootView (boot state machine), MainTabView, LockScreen, AppEnvironment (DI)
├── Foundation/     Reused verbatim from CipherVault — Crypto (ML-KEM/ML-DSA), AuthHeaderBuilder,
│                   CipherAPIClient (+ updateProfile/uploadAvatar/flipPrivacy/listFollowing), IPFSGateway,
│                   Keychain/CredentialStore, protocol Models (+ StationProfile fields, CipherManifest, SocialModels)
├── Onboarding/     Station pairing handshake (PIN flow)
├── DesignSystem/   CipherTheme, RemoteImage, AvatarView
└── Features/       Feed, Explore, Composer, Camera, Profile, Privacy, Settings
```

**Encryption model.** Posting uploads the (filtered) bytes to *your own* station over
TLS; the station seals a per-post symmetric key into ML-KEM envelopes — a self-envelope
plus one per approved follower. Reading a followed station's post opens the envelope
sealed to your uid with your device key; reading your *own* encrypted post first calls
`/rewrap` (the self-envelope is sealed to the station key, not your device). Public posts
are plaintext on IPFS.

## Build & run

Requires Xcode 16+ and [xcodegen](https://github.com/yonyz/XcodeGen) (`brew install xcodegen`).

```bash
cd CipherFrame
xcodegen generate          # regenerate the .xcodeproj from project.yml
open CipherFrame.xcodeproj # then ⌘R on an iPhone simulator
```

Or from the command line:

```bash
xcodebuild -project CipherFrame.xcodeproj -scheme CipherFrame \
  -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 17' build
```

First launch shows **onboarding**: enter your Cipher Station station's URL, then the 6-digit
pairing PIN printed in the station's logs. After pairing, the app drops into the feed.

> The post-quantum packages (SwiftKyber / SwiftDilithium / swift-sodium) resolve via SPM
> on first build and are byte-compatible with the station's `kyber-py` / `dilithium-py`.

## Security notes (surfaced in-app on the privacy screen)

- **Privacy flips are best-effort, going forward.** IPFS `unpin` only drops copies on
  *your* station — content already fetched by other peers can't be retracted.
- The **manifest itself is published unencrypted**, so post counts, CIDs, and audience
  modes are visible even for a private account (the content stays encrypted).
- Pairing keys live in the device Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`)
  with an optional Face ID / Touch ID lock.
