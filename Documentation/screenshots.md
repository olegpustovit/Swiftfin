# Apple TV screenshots

Install `oxipng` with Homebrew, then run:

```sh
bundle exec fastlane screenshotsLane platform:tvOS
```

The supported Apple TV device, screenshot sizes and pinned runtime are defined in [Profiles.json](../Tools/Screenshots/Profiles.json). The capture workflow uses the `Swiftfin tvOS` scheme.
