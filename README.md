# Swiftfin X for Apple TV

A tvOS-only Jellyfin client with native AVKit playback. Requires tvOS 26.1 or later.

```sh
make setup   # install the toolchain, simulator and local Jellyfin fixtures
make run     # build and launch in the Apple TV Simulator
make test    # playback UI tests, playback regressions and state regressions
```

Connect to `http://localhost:8096` as `demo` with no password when using the local test server.

- [Setup, native playback and device installation](Documentation/appletv-fork.md)
- [UX audit requirements and verification status](Documentation/ux-audit-implementation.md)
- [Library support](Documentation/libraries.md)
- [Playback](Documentation/players.md)
- [Screenshots](Documentation/screenshots.md)

The iPhone/iPad app is preserved in Git at `last-universal`. This branch develops Apple TV only; upstream fixes and translations are brought in by cherry-pick.

Swiftfin X is a fork of [Jellyfin Swiftfin](https://github.com/jellyfin/Swiftfin), licensed under MPL 2.0. Translations are maintained through [Jellyfin Weblate](https://translate.jellyfin.org/projects/swiftfin/).
