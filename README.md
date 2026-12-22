# Jellyfin-ATV

Turn a jailbroken **Apple TV 2** (iOS 6.1.4) or **Apple TV 3** (iOS 8.4.4) into a portable, VPN-backed **Jellyfin** client with native **iOS Control Center Remote** support and automatic GitHub Releases updates.

## Packages

| Package | Description |
|---|---|
| `atv-jellyfin` | Native BackRow Jellyfin client — Movies, TV Shows, Music (no Live TV), Continue Watching, Next Up, Live Search, Quick Connect + password login, Audio/Subtitle selection, Direct Play + HLS transcode, and live VPN controls. |
| `atv-vpn` | Userspace WireGuard daemon (`atv-wg`) over `utun` reading `/etc/wireguard/wg0.conf`, with auto-reconnect across Wi-Fi/hotspot roaming and LAN multicast preservation. |
| `atv-remote` | Native **iOS Control Center Apple TV Remote** server (Companion Link `_companion-link._tcp`, HAP Pair-Setup/Verify, ChaCha20-Poly1305 OPACK, touchpad/D-pad, and iPhone keyboard input). |
| `atv-home-cleaner` | Keeps only **Jellyfin** and **Settings** on the home screen, removes iTunes Store / Computers / Send Data to Apple, and promotes **Wi-Fi** to the top-level Settings menu. |
| `atv-ota-block` | 3-layer Apple OTA update blocker (`/etc/hosts`, disabled OTA daemons, MobileSubstrate hook). |
| `atv-updater` | Checks GitHub Releases once on boot (and on-demand via **Settings → Check for GitHub Release**), automatically downloading and installing updated `.deb` packages. |

## Install

1. Download the `.deb` files for your device (`*_atv2_*.deb` for Apple TV 2 / iOS 6.1.4, or `*_atv3_*.deb` for Apple TV 3 / iOS 8.4.4) from the [latest release](https://github.com/weegeeday/Jellyfin-ATV/releases/latest), or build locally with `.\scripts\build-and-deploy-all.ps1`.
2. Copy them to your Apple TV and install:
   ```sh
   dpkg -i com.custom.atv-*.deb
   ```
3. Provision WireGuard (`/etc/wireguard/wg0.conf`, `chmod 600`) and your Jellyfin server URL (on-screen in the Jellyfin app, or `/etc/jellyfin-atv.plist`).
4. Change default SSH passwords before traveling (`passwd root` and `passwd mobile`).

## Releases

Tagging a commit (`git tag v1.1.0 && git push --tags`) triggers GitHub Actions to cross-compile, sign, and publish separate `atv2` (iOS 6) and `atv3` (iOS 8) `.deb` packages. `atv-updater` detects `hw.machine` and only installs packages matching that Apple TV generation (once on boot or on-demand via **Settings → Check for GitHub Release**).
