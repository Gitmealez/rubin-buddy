# Rick for iPhone

Rick on your home screen and Lock Screen: one of his lines, a new one every
hour, and a still of him doing what the hour has him doing — tea in the
morning, thinking and stroking the beard by day, meditating in the evening,
asleep with Z's rising at night. The seasonal hat by date, the same as on the
Mac. An **Another** button on the widget for a different line without opening
anything; tapping the widget opens the app on that same line.

The app has him animated at the Mac app's own timings, his line, Another
thought, Keep (a kept-thoughts list), and Share as a picture.

The art and the words are the Mac app's: `../frames` and `../lines.txt` are
copied into the app and the widget when they're built, so there's one set of
each for every Rick.

## Widgets can't animate

An iPhone widget is a series of snapshots, not a running view. Rick's widget
works out a day of them ahead — a line and a pose for each hour — so it stays
right even when iOS rarely wakes it. He won't walk, groove or jump on the
home screen; the app does animate.

## Building it yourself

Needs a Mac with Xcode (and its iOS platform), [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`), and an iPhone.

1. Sign in to Xcode with your Apple ID: **Settings → Accounts → +**. A free
   Apple ID works (see below).
2. Connect the iPhone with a cable, trust the Mac, and in **Window → Devices
   and Simulators** tick **Connect via network**. Turn on **Developer Mode** on
   the phone (**Settings → Privacy & Security**).
3. `cp ios/local.env.example ios/local.env` and fill it in: your team ID, a
   bundle ID prefix of your own, and the phone's identifier
   (`xcrun devicectl list devices`). It's gitignored.
4. `sh ios/install.sh` builds, signs and installs.
5. On the phone, trust your certificate once: **Settings → General → VPN &
   Device Management → Apple Development → Trust**.
6. Long-press the home screen → **Edit → Add Widget → Rick**.

`sh ios/install.sh --simulator` builds for the iOS Simulator without signing.

## A free Apple ID expires the install after 7 days

Apple's rule for apps signed by a free account. Rebuilding issues a new
profile with a new 7 days, so the fix is to reinstall before it runs out.
`sh ios/install.sh --if-expiring` does nothing until under 3 days remain, then
rebuilds and reinstalls over Wi-Fi — the phone can be locked. Run it daily from
a LaunchAgent and the widget never lapses:

```xml
<key>ProgramArguments</key>
<array>
    <string>/bin/sh</string>
    <string>/path/to/rubin-buddy/ios/install.sh</string>
    <string>--if-expiring</string>
</array>
<key>EnvironmentVariables</key>
<dict>
    <key>PATH</key><string>/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
    <key>DEVELOPER_DIR</key><string>/Applications/Xcode.app/Contents/Developer</string>
</dict>
<key>StartCalendarInterval</key>
<dict><key>Hour</key><integer>4</integer><key>Minute</key><integer>15</integer></dict>
```

A failed renewal posts a Mac notification and logs to `ios/build/install.log`;
the app's footer says when the current install expires, in red once it's
close. A paid Apple Developer membership makes installs last a year instead.

Three things learned the hard way:

- **Build for the phone, not "any iOS device".** Only a build whose destination
  is the phone registers it with your team; otherwise the profile doesn't list
  it and the phone refuses the install (`0xe8008012`).
- **Drop the cached profile before rebuilding.** Xcode reuses a cached profile
  while it's still valid, so a rebuild would carry the old expiry. `install.sh`
  deletes Rick's cached profiles first and checks that the expiry moved.
- **Mark the sprite full colour.** On a Clear or Tinted home screen iOS
  recolours a widget's images to the theme, and pixel art turns into a white
  blob. `widgetAccentedRenderingMode(.fullColor)` (iOS 18+) keeps his colours.

## How it's put together

| Path | What it is |
| --- | --- |
| `project.yml` | The Xcode project, for XcodeGen. `Rick.xcodeproj` is generated, not committed. |
| `Shared/RickCore.swift` | Which line, which pose, which hat — Foundation only. |
| `Shared/RickViews.swift` | The sprite (whole points per pixel, so it stays crisp), his line, colours. |
| `Rick/RickApp.swift` | The app. |
| `RickWidgets/RickWidgets.swift` | The widgets, their day of snapshots, and the Another button. |
| `install.sh` | Build, sign, install, and renew. |
| `check-core.sh` | Checks `RickCore.swift` against the real `lines.txt` and frames with a plain `swiftc`. |
| `make-icon.swift` | Draws the app icon from his idle frame. |

The widget shares nothing with the app — no App Group, which a free Apple ID
may not offer — so its Another taps and the app's are counted separately. The
deck is seeded by the week, so both deal the same lines in the same order: no
repeats within a week, a new shuffle the next.
