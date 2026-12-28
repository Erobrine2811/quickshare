# Contributing

Bug reports, ideas, and pull requests are welcome. For anything bigger than a small fix, open an issue first so we can agree on the approach.

## Set up

You need a Mac with Xcode 26 or newer and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/Erobrine2811/quickshare.git
cd quickshare
xcodegen
open QuickShare.xcodeproj
```

The Xcode project is made from `project.yml` and is not in Git. Run `xcodegen` again after you add, move, or delete a file.

To run on your own devices, create `Local.xcconfig` with your Apple team and an app ID of your own:

```
DEVELOPMENT_TEAM = ABCDE12345
APP_ID = com.yourname.quickshare
```

## Test

```sh
xcodebuild test -project QuickShare.xcodeproj -scheme QuickShare-Mac -destination 'platform=macOS'
```

The iPhone simulator can receive a screen but can't broadcast one, so test sharing from an iPhone on a real one.

## Where things are

| Folder | What it holds |
|---|---|
| `Shared` | The connection, video encoding, and Tailscale lookups, used by both apps and the iPhone broadcast extension |
| `App` | The device list, incoming shares, and app state |
| `App/Mac` | Screen capture, shortcuts, and windows on the Mac |
| `App/iOS` | The iPhone's broadcast button |
| `Broadcast` | The extension that sends the iPhone's screen |

## Pull requests

- Keep each one to a single change, and say how you tested it.
- Add a screenshot or recording when the UI changes.
- Messages between devices must keep working with the previous version, because people update at different times.
- CI has to pass before a merge.
