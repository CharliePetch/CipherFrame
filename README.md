# CipherFrame

A self-hosted, post-quantum **Instagram clone built on the Cipher Station protocol**. Your
photos and videos live on a station *you* run — there's no company in the middle,
no account to ban, and content is encrypted with ML-KEM-768 / ML-DSA-65 before it
ever leaves your control.

It reuses the [CipherVault](https://github.com/CharliePetch/CipherVault) pairing +
crypto foundation and adds an Instagram UX on top. You'll need a station from the
[cipher-station](https://github.com/CharliePetch/cipher-station) repo — this app is
a client and does nothing on its own.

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
| 11 | **Show your station's QR code** | `Features/Settings/StationQRCodeSheet.swift` |
| 12 | **Scan a QR code → preview who it is → optionally follow** | `Features/Shared/QRScannerSheet.swift`, `Features/Explore/FollowStationSheet.swift` |
| 13 | **Pair to several stations and switch between them** | `Foundation/Storage/CredentialStore.swift`, `Features/Settings` |
| 14 | Station info + capacity, endpoint recovery over IPNS | `Features/Settings/SettingsViewModel.swift` |

The 5-tab shell (Feed · Explore · ➕ · Activity · Profile) mirrors Instagram; the
center button opens the composer modally. Settings lives behind the gear on your
own profile.

## Architecture

```
CipherFrame/
├── App/            CipherFrameApp, RootView (boot state machine), MainTabView, LockScreen, AppEnvironment (DI)
├── Foundation/     Reused verbatim from CipherVault — Crypto (ML-KEM/ML-DSA), AuthHeaderBuilder,
│                   CipherAPIClient (+ updateProfile/uploadAvatar/flipPrivacy/listFollowing), IPFSGateway,
│                   Keychain/CredentialStore (multi-station), StationQRLink,
│                   protocol Models (StationProfile, CipherManifest, SocialModels)
├── Onboarding/     Station pairing handshake (PIN flow), reused for "add another station"
├── DesignSystem/   CipherTheme, RemoteImage, AvatarView, CipherMark
└── Features/       Feed, Explore, Composer, Camera, Profile, Privacy, Settings, Shared (QR scanner)
```

### Encryption model

**The client encrypts; the station only ever sees ciphertext.** Posting generates a
fresh symmetric key, SecretBox-encrypts the media *and its metadata* on the device,
seals that key into an ML-KEM envelope, and uploads the ciphertext
(`CipherAPIClient.createPost`). The station fans the key out into one envelope per
approved follower.

The self-envelope is sealed to the **station's** ML-KEM key rather than your device's,
which is what lets a newly paired phone read your back catalogue — reading your own
post calls `/rewrap` first. Reading a followed station's post opens the envelope
sealed to your uid with your device key.

**Public posts are not encrypted at all** — they go to IPFS as plaintext, readable by
anyone, permanently. That's the deal with "public" here.

### Two limits worth stating plainly

"Post-quantum" invites assumptions, so:

- **This is not Signal-style end-to-end encryption between users.** Your station
  recovers the symmetric key in order to re-seal it for a new device or follower. The
  threat model is "no cloud provider can read my photos", not "not even my own server
  can". That's the point of self-hosting — but on *managed* hosting, the operator runs
  that station.
- **There is no forward secrecy.** Device keypairs are long-lived, because the job is
  to open a photo you posted two years ago on a phone you bought last week. A
  ratcheting protocol deliberately destroys that ability. The two goals are in
  tension and this app chose retention.

### Following by QR code

A station has two names: a **permanent IPNS name** (`k51…`) and a **tunnel URL** that
rotates every time the tunnel restarts. The QR code encodes the IPNS name, so a code
you printed or texted last month still works — clients resolve it to find the current
address. IPNS records are fetched as signed records and verified locally with Ed25519,
so a malicious router can't forge where a station lives.

Scanning never follows anything by itself. It resolves the name, shows you who the
station actually is — name, avatar, uid, address, whether it's private — and following
is an explicit second step. Only the IPNS name is taken from a scanned payload; a
scanned string can't point the app at an arbitrary host.

## Build & run

Requires Xcode 15+, iOS 17+, and [xcodegen](https://github.com/yonezawa-t2/XcodeGen)
(`brew install xcodegen`).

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

First launch shows **onboarding**: enter your station's URL, then the 6-digit pairing
PIN printed in the station's logs. After pairing, the app drops into the feed.

> The post-quantum packages (SwiftKyber / SwiftDilithium / swift-sodium) resolve via SPM
> on first build and are byte-compatible with the station's `kyber-py` / `dilithium-py`.

## Security notes (surfaced in-app on the privacy screen)

- **Privacy flips are best-effort, going forward.** IPFS `unpin` only drops copies on
  *your* station — content already fetched by other peers can't be retracted.
- The **manifest itself is published unencrypted**, so post counts, CIDs, and audience
  modes are visible even for a private account (the content stays encrypted).
- Pairing keys live in the device Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`)
  with an optional Face ID / Touch ID lock.
- **Each paired station gets its own device keypair**, and every cached artifact —
  decrypted media, recovered keys, avatars — is namespaced per station, so content
  from one identity is never readable while you're acting as another.
- Sending a follow request hands the other station your station ID, this device's
  public keys and your IPNS address. The app says so before you send one.

## Status

Working software one person uses daily, not a product. No external security audit.
`Constants.clientName` is `"cipherframe"` — that string is this client's bucket key in
the station manifest, so changing it orphans posts already uploaded.
