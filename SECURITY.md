# Security

Please report security problems privately through [GitHub's advisory form](https://github.com/Erobrine2811/quickshare/security/advisories/new), not in a public issue. Only the latest version gets fixes.

## What protects a share

- **Tailscale encrypts all traffic** between the devices. QuickShare adds no encryption of its own and has no server.
- **QuickShare listens only on the device's Tailscale address**, on TCP port 47800. The port is closed on Wi-Fi and every other network.
- **Every share needs a yes on both sides.** The sender picks what to share, and the viewer accepts.
- **Viewing is all a viewer can do.** QuickShare has no remote control and no file access.

## What it relies on

Any device that your Tailscale policy lets reach port 47800 can send you a request and see that QuickShare is open. The [README](README.md#limit-who-can-reach-you) has a policy that limits this.
