[中文](README.md) | English

<div align="center">
  <img src="AppScope/resources/base/media/app_icon.png" width="88" height="88" alt="OrcaNext icon">
  <h1>OrcaNext</h1>
  <p>Pick up Orca tasks from your computer on a HarmonyOS phone, foldable, tablet, or MateBook.</p>
  <p>
    <a href="#key-features">Key features</a> ·
    <a href="#native-harmonyos-experience">Native HarmonyOS experience</a> ·
    <a href="#getting-started">Getting started</a> ·
    <a href="#installation">Installation</a> ·
    <a href="#screenshots">Screenshots</a>
  </p>
</div>

OrcaNext is a native HarmonyOS NEXT companion app built with ArkTS and ArkUI, based on the design of the upstream [Orca](https://github.com/stablyai/orca) mobile client. Your workspaces and files stay on the paired computer, where your agents run. OrcaNext connects directly over your local network or through Orca’s official relay. Once paired, all communication is end-to-end encrypted.

## Key features

- **Connect to multiple computers.** Scan a QR code or paste a pairing code, then choose **Auto**, **LAN only**, or **Relay only** for each computer. OrcaNext gives brief interruptions time to resolve before showing a reconnect notice. Errors that need your attention appear immediately. Turn on connection diagnostics to see anonymized connection and page load times.
- **Activity and Sessions.** Activity shows active conversations, bot avatars, and a count of active conversations per computer. You can pin bots, group chats, and folders. A skeleton screen appears on first load, and you can pull down to refresh. In Sessions, open the right drawer to switch tabs, access project tools, or change workspaces on the same computer. The **Done** status and unread indicators update in place, even when you mark multiple conversations as read. The Sessions tab supports all 47 agent launch IDs, including Pi.
- **Bot chats, group chats, and items.** Answer single or multi-question **Needs your decision** cards directly in a chat or in Items. Drafts persist as you switch between the list and an item’s details. Manage group members, edit facts in a bot’s memory, review its memory history, and browse a read-only list of tools.
- **Browse photos and view details.** Multiple photos in one message appear as a stack of cards. Swipe through them or expand the stack into a two-column grid. In both direct and group chats, swipe between photos at 1× zoom or drag to pan when zoomed in. Paste several images from the clipboard, upload photos in advance, and reuse local previews of sent images. If an older message contains only a photo summary, OrcaNext fetches the image on demand.
- **Workspaces, project tools, and terminals.** Browse and edit files with conflict checks before saving. Review Git changes, pull request checks, and read-only workflow summaries in chat. Filter Tasks across repositories or search through your computer. The terminal supports Chinese input, line-by-line and direct input. Wide windows can display two terminals side by side. Manage remote browser tabs from the right drawer in a bot chat.
- **Usage, automations, and preloading.** Usage displays the first subscription update as soon as it arrives, remembers your **Used** or **Remaining** preference, and unsubscribes when the page is hidden, the app moves to the background, or the app locks. You can collapse consecutive runs of the same automation. OrcaNext preloads read-only data during idle time only when the app is visible in the foreground, you’ve accepted the privacy policy, the app is unlocked, and the connection is stable. Each channel has its own rate limit, and user actions take priority. At the service layer, developers can disable preloading for directories, avatars, and recent conversations individually or all at once.

## Native HarmonyOS experience

- **Native ArkTS and ArkUI interface.** The app uses native controls throughout. Only the terminal grid (`xterm.js`) and static visualization previews with networking disabled use a `Web` component, loaded on demand.
- **Layered home screen icon and separate launch image.** The foreground and opaque background of the home screen icon both retain their original 1024×1024 resolution. The cold start screen uses a separate 256×256 icon.
- **Foldables and multi-window layouts.** Pages leave room for the status bar, display cutouts, gesture bar, and on-screen keyboard without counting the keyboard height twice. Layouts adapt as you fold or unfold the device. Two-in-one devices support a custom title bar and window controls.
- **Secure storage.** Asset Store manages keys. AES-256-GCM protects local snapshots, session archives, 128×128 avatar thumbnails, and drafts kept for 30 days. When you clear data or replace a pairing, the app discards stale reads so deleted content can’t reappear.
- **System integration.** Use the system photo and file pickers, share sheet, QR scanner, and on-device dictation. Unlock the app with a fingerprint, face recognition, or your lock screen passcode. The interface supports English and Chinese, light and dark themes, and reduced motion.
- **Scrolling and status indicators.** Lists and scrollable areas hide bulky scrollbars while retaining normal scrolling. A native progress ring (`ProgressType.Ring`) indicates a running task. A static waveform indicates monitoring. The top bar changes color to match the page.

## Getting started

You’ll need a computer running [Orca desktop](https://github.com/stablyai/orca/releases) and a phone, foldable, tablet, or two-in-one device running HarmonyOS 5.0.1 (API 13) or later. Features such as bot items, memory, and browser tabs depend on the APIs available in your desktop version of Orca.

### Installation

| Channel | How to install |
| --- | --- |
| [Huawei AppGallery](https://appgallery.huawei.com/app/detail?id=com.leoneast.orcanext) (stable, recommended) | Install directly from the app listing. You can also enable automatic updates in AppGallery. |
| [Huawei AppGallery Invite Test](https://appgallery.huawei.com/link/invite-test-wap?taskId=68689fb18dd1665b5bc7d420bd17e22f&invitationCode=8xFkyN8GjfU) (early access) | Open the link in the system browser on HarmonyOS NEXT and tap **Start testing** (开始测试). If this is your first time, accept the invitation to join the test group, then install the app through AppGallery. When testing ends, you can switch to the stable release. |
| [HAP Store (Qingqi Store)](https://www.sydxky.cn/detail.php?id=1432) (third-party store) | Check the version listed on the store page and follow its installation instructions. |
| [GitHub Releases](https://github.com/real-LEONEAST/OrcaNext/releases/latest) (self-signing) | Download the latest unsigned HAP and `SHA256SUMS.txt`, then verify and sign the package as described below. |

#### Verify and sign the GitHub package

**You must sign the unsigned HAP before installing it.**

Open PowerShell in the download directory and replace `<unsigned.hap>` with the actual filename.

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath '<unsigned.hap>'
```

Check that the hash matches the entry for that file in `SHA256SUMS.txt`. Then sign the HAP with the SDK’s `hap-sign-tool.jar sign-app` and signing credentials for the target device. Install the signed file with `hdc install <signed.hap>`.

### Pair your computer

1. Open mobile pairing in Orca’s settings on your computer.
2. In OrcaNext, tap **Scan to pair** or paste the full pairing code. Check the computer details and tap **Pair and connect**. On devices without scanning support, the input field opens automatically.
3. Open an active conversation in **Activity**, or go to **Sessions → Workspaces** and select a project. Keep the computer online. For a direct LAN connection, the two devices must be able to reach each other over the network.

To add another computer, tap **Pair computer** in Activity. The pairing screen groups instructions into cards that guide you through getting a code and confirming the computer. It also explains how to resolve camera permission issues, expired codes, and connection failures.

Manage each computer under **Settings → Computer preferences**. If the pairing includes Orca’s official relay, you can choose **Auto**, **LAN only**, or **Relay only**. If you have trouble connecting, see **Settings → Connection diagnostics**.

## Screenshots

These illustrations use fictional computers, projects, and conversations to protect privacy. The latest interface may look slightly different. In the phone examples, Sessions has been moved ahead of Bots.

| Activity and active conversations | Bot items and a single question | Multiple questions in dark mode |
| :---: | :---: | :---: |
| <img src="docs/screenshots/phone-home.png" width="270" alt="Activity with four columns of avatars, active conversations, and a floating bottom bar"> | <img src="docs/screenshots/phone-session.png" width="270" alt="A cover image sent to a bot and a choice of color schemes on an item card"> | <img src="docs/screenshots/phone-request-dark.png" width="270" alt="Multiple selections for the second question, with a running task and the message field below"> |

**On wide screens, Activity and a bot chat can sit side by side.** The navigation rail floats on the left. On the right, you can compare two image previews in a Markdown table.

<img src="docs/screenshots/desktop-immersive.png" width="920" alt="Activity and a bot chat side by side in dark mode, with window controls at the right of the title bar">

Open **Settings → About OrcaNext**. Details appear in the right pane on wide screens and on a separate page on phones. In the standard build, you can visit the [project repository](https://github.com/real-LEONEAST/OrcaNext), [upstream Orca](https://github.com/stablyai/orca), and [LEONEAST’s GitHub profile](https://github.com/real-LEONEAST). Tap **Check for updates** to look up the latest stable release on GitHub.

<img src="docs/screenshots/desktop-about.png" width="920" alt="Two-pane Settings in light mode showing project details and Check for updates under About OrcaNext">

## Known limitations

- Status notifications are silent, local notifications. They update only while the app process is running. Remote push notifications are unavailable after the process exits.
- The remote browser has been tested over a LAN. We still need to retest the browser display over the official relay on a physical device. See the [browser test notes](docs/remote-browser-check.md).
- Tasks and Artifacts are primarily for viewing. You can’t edit pull requests in OrcaNext yet. Add, remove, configure, and sign in to bot tools on your computer.

## Build from source and run tests

On a fresh checkout, copy [build-profile.example.json5](build-profile.example.json5) to `build-profile.json5` in the project root. Keep your existing local configuration if you already have one. Open the project in DevEco Studio and sync dependencies. Configure debug signing under `File → Project Structure → Signing Configs`, then run `entry`. See [Huawei’s guide to debugging on a physical device](https://developer.huawei.com/consumer/cn/doc/harmonyOS-faqs/app-debugging-faq-0005/).

The project targets HarmonyOS 26.0.0 (API 26). This Windows example uses DevEco Studio 26 to build a debug HAP without signing or parallel builds. Enter the DevEco Studio installation directory when prompted.

```powershell
$devEco = Read-Host 'DevEco Studio installation directory'
$env:DEVECO_SDK_HOME = "$devEco\sdk"
$env:JAVA_HOME = "$devEco\jbr"
$env:Path = "$devEco\tools\node;$env:JAVA_HOME\bin;$env:Path"

& "$devEco\tools\ohpm\bin\ohpm.bat" install --all
& "$devEco\tools\hvigor\bin\hvigorw.bat" assembleHap --mode module -p product=default -p module=entry@default -p buildMode=debug --no-daemon --no-parallel
```

The unsigned package is at `entry/build/default/outputs/default/entry-default-unsigned.hap`. Keep signing credentials and `build-profile.json5` local.

Automated tests require Node.js 22.15 or later.

```powershell
npm --prefix tests ci
npm --prefix tests test
```

## Documentation, feedback, and license

- [Protocol and pairing](docs/protocol-checklist.md) · [Orca API mapping and acceptance checklist](docs/week4-contract-and-device-checklist.md) · [UI design and acceptance reviews](docs/ui-top-down-redesign.md) · [Feature gaps with the official mobile client](docs/official-feature-parity-gap.md)
- [Open an issue](https://github.com/real-LEONEAST/OrcaNext/issues/new/choose) with your version, device type, and steps to reproduce the problem. Remove pairing codes, keys, and private conversation details before submitting.
- OrcaNext is licensed under the [MIT License](LICENSE). Included upstream assets, icons, and third-party components retain their respective licenses.
