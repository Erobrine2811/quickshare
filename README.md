<div align="center">

<img src="docs/media/icon.png" width="128" alt="QuickShare icon">

# QuickShare

**Share your screen between Macs and iPhones over [Tailscale](https://tailscale.com), in any direction.**

[![CI](https://github.com/Erobrine2811/quickshare/actions/workflows/ci.yml/badge.svg)](https://github.com/Erobrine2811/quickshare/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14.4+](https://img.shields.io/badge/macOS-14.4%2B-black?logo=apple)
![iOS 17.4+](https://img.shields.io/badge/iOS-17.4%2B-black?logo=apple)

<img src="docs/media/receive.gif" width="720" alt="A request appears on a Mac. After it is accepted, the other Mac's screen plays in a window.">

</div>

Pick a device, the other person accepts, and they see your screen. There is no account and no server in the middle: the video goes straight through your own Tailscale network, which encrypts it.

- **Mac to iPhone, iPhone to Mac, Mac to Mac, iPhone to iPhone.** All four work the same way.
- **Sharp video.** HEVC at up to 60 frames per second and 4K. A slow network lowers the quality instead of adding delay.
- **View only.** The other person can't control your device or reach your files.
- **Small.** It's native Swift with no dependencies.

## Install

Every device needs [Tailscale](https://tailscale.com/download), turned on and in the same tailnet.

### Mac

```sh
brew tap erobrine2811/quickshare
brew trust erobrine2811/quickshare
brew install --cask quickshare
```

Apple has notarized the app. The first time you open it, macOS asks if you're sure, because it came from the internet. Click **Open**.

To build it yourself instead, you need Xcode 26 or newer:

```sh
brew install xcodegen
git clone https://github.com/Erobrine2811/quickshare.git
cd quickshare
xcodegen
xcodebuild -project QuickShare.xcodeproj -scheme QuickShare-Mac -configuration Release \
  -derivedDataPath build CODE_SIGN_IDENTITY=-
cp -R build/Build/Products/Release/QuickShare.app /Applications/
open /Applications/QuickShare.app
```

### iPhone

The Mac app comes first, and the iPhone app isn't in the App Store. You can put it on your own iPhone from a Mac with Xcode. A free Apple account is enough.

1. Get the code. Skip this if you already did it for the Mac app.

   ```sh
   brew install xcodegen
   git clone https://github.com/Erobrine2811/quickshare.git
   cd quickshare
   ```

2. Give the app an ID of your own, with your name in place of `yourname`, and open the project:

   ```sh
   echo "APP_ID = com.yourname.quickshare" > Local.xcconfig
   xcodegen
   open QuickShare.xcodeproj
   ```

3. In Xcode, open **Settings > Accounts** and sign in with your Apple account.
4. Click the project at the top of the sidebar. Under **Signing & Capabilities**, choose your team for both **QuickShare-iPhone** and **Broadcast**.
5. Connect your iPhone with a cable and tap **Trust** on it. If Xcode asks for Developer Mode, turn it on in **Settings > Privacy & Security** on the iPhone.
6. At the top of Xcode, choose the **QuickShare-iPhone** scheme and your iPhone, then press Run.
7. If the iPhone says the developer isn't trusted, allow it in **Settings > General > VPN & Device Management**.

With a free account, the app stops opening after 7 days. Press Run again to renew it.

### With a coding agent

Copy this into Amp, Claude Code, Codex, Cursor, or another agent that can run commands on your Mac:

```text
Install QuickShare on this Mac from https://github.com/Erobrine2811/quickshare. It shares screens between Macs and iPhones over Tailscale.

1. Read README.md and CONTRIBUTING.md in the repository first, and follow their steps.
2. Check that this Mac has macOS 14.4 or newer, Homebrew, and Tailscale turned on. If one is missing, stop and tell me how to get it.
3. Install the Mac app with Homebrew, as the README shows, and open it. If macOS asks to confirm, tell me to click Open.
4. Ask me if I also want it on my iPhone. If I do, check for Xcode 26 or newer, clone the repository, ask for my Apple team ID and an app ID, put them in Local.xcconfig, then build it and install it on my connected iPhone. Tell me when I need to do something on the phone.
5. Don't change my Tailscale policy, firewall, or other system settings. If something blocks the connection, tell me what to change.

When you're done, tell me this Mac's Tailscale address and how to add my first device.
```

## How to use it

### 1. Add your devices

Your own address is at the top of the window. Send it to the other person, or add their device by its address or name. **Find Available Devices** lists the ones with QuickShare open. Drag devices into folders to keep them tidy.

<a href="docs/media/devices.mp4"><img src="docs/media/devices.gif" width="480" alt="Finding a Mac, adding it, and dragging it into a folder"></a>

iOS doesn't let apps read Tailscale's device list. On an iPhone, Find Available Devices only shows devices that have already added that iPhone.

### 2. Share your screen

**On a Mac**, click **Share** next to a device, or press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>S</kbd> in any app and then the key next to a device. Then pick a screen, a window, or an app.

<a href="docs/media/share.mp4"><img src="docs/media/share.gif" width="640" alt="The shortcut opens a small dialog where each available device has a key"></a>

**On an iPhone**, tap **Share** next to a device, tap the round button, then **Start Broadcast**. Sharing continues when you switch to another app.

### 3. Accept a request

The request appears on top of whatever you're doing. Choose **View Screen** or **Decline**. On an iPhone, QuickShare has to be open to get a request.

<a href="docs/media/phone.mp4"><img src="docs/media/phone.gif" width="260" alt="An iPhone gets a request and then shows a Mac's screen"></a>

### Shortcuts on the Mac

These work in every app. Change them under the gear, in **Keyboard Shortcuts…**, where you can also give a device its own shortcut.

| Shortcut | What it does |
|---|---|
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>S</kbd> | Choose a device to share to |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>A</kbd> | Accept a request |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>D</kbd> | Decline a request |
| Hold <kbd>⌥</kbd><kbd>⌘</kbd> | Draw on your shared screen |

### Draw on your screen

While you share a whole screen from a Mac, hold <kbd>⌥</kbd><kbd>⌘</kbd>. Drag to draw, or click to add a text bubble. The menu at the top switches between the pen, lines, rectangles and circles, changes the color, and clears everything. Lines snap to horizontal or vertical when they are close. Bubbles stay after you let go, so you can type in them, move them, and resize them.

## Limit who can reach you

QuickShare listens only on your Tailscale address, on TCP port 47800, so nothing is open on Wi-Fi or the internet. Your Tailscale policy decides which devices in the tailnet can reach that port.

To allow only certain people, open [Access controls](https://login.tailscale.com/admin/acls) and use a group:

```jsonc
{
  "groups": {
    "group:quickshare": ["you@example.com", "friend@example.com"],
  },
  "grants": [
    {
      "src": ["group:quickshare"],
      "dst": ["group:quickshare"],
      "ip": ["tcp:47800"],
    },
  ],
}
```

Rules only add access. If your policy still has the default rule that allows everything, this one limits nothing until you remove that rule. Check first what else depends on it.

[SECURITY.md](SECURITY.md) explains what protects a share and how to report a problem.

## If something doesn't work

| What you see | What to try |
|---|---|
| A device says **Can't connect** | Open QuickShare and turn on Tailscale on that device. If its address changed, for example in another tailnet, choose **Change Address…** from the device's ••• menu. |
| Still **Can't connect** | Your Tailscale policy has to allow TCP port 47800 between the two devices. |
| Something looks stuck | Click Refresh, or pull down on an iPhone. |

Still stuck? [Open an issue](https://github.com/Erobrine2811/quickshare/issues/new/choose) or ask in [Discussions](https://github.com/Erobrine2811/quickshare/discussions).

## Contributing

Issues and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) covers the setup, tests, and where things are.

## License

[MIT](LICENSE). QuickShare is an independent project and isn't affiliated with Tailscale or Apple.
