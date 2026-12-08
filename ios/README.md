# Rick for iPhone

Rick on your home screen and Lock Screen: one of his lines, a new one every
hour, and a still of him doing what the hour has him doing — tea in the
morning, thinking and stroking the beard by day, meditating in the evening,
asleep with Z's rising at night (sleeping or meditating, his speech bubble
becomes a thought bubble). His pose changes every quarter hour. The seasonal
hat by date, the same as on the Mac. An **Another** button on the widget for a
different line without opening anything; tapping the widget opens the app on
that same line.

About one hour in four he passes along someone else's words instead of his
own: a quote, word for word, from one of 35 people who kept things simple —
Nietzsche, Einstein, Thoreau, Seneca, Marcus Aurelius, Lao Tzu, Leonardo and
others — in quotation marks, with the name where the theme usually goes. The
app shows where each one comes from.

The medium widget is the one made for the home screen: Rick beside a speech
bubble, under a sky that follows the time of day — dawn, paper, golden hour,
dusk, and night with stars. A short line gets big type; a long one wraps and
shrinks to fit. On a Clear or Tinted home screen the bubble turns to an
outline and Rick keeps his colours.

The app has him animated at the Mac app's own timings, his line, Another
thought, Keep (a kept-thoughts list), and Share as a picture.

The art and his words are the Mac app's: `../frames` and `../lines.txt` are
copied into the app and the widget when they're built, so there's one set of
each for every Rick. The quotes are the iPhone's own, in `quotes.txt`.

## Quotes, and adding your own

`quotes.txt` holds only public-domain text, because it ships in a public repo:
first published before 1931 (public domain in the US now), in a translation
published before 1931 too. Each line was checked against the full text at its
link, and famous lines that turned out to be misattributed were left out.

For anyone else — living people included — put the quotes you like in
`my-quotes.txt`. It's gitignored, so it stays on your Mac and your phone.
`install.sh` creates it the first time from `my-quotes.example.txt`. One per
line, word for word:

```
the words | who | where you found it
```

Then `sh ios/install.sh` and they join the deck (the automatic renewal, every
four days or so, picks them up too). A line with no "who" is skipped, so a quote never shows as Rick's own.

You don't have to copy a quote out by hand if its source is a web page. Write
just its first and last few words, with a link, on a line starting with `#@`:

```
#@ The first words … the last words. | who | where | link
```

Then one command fills in every such line and puts the result on your phone:

```
python3 ios/add-quotes.py
```

It opens each link, copies the passage between those words into the line,
and runs `install.sh` (`--no-install` to fill only). Lines it can't fill —
the page needs JavaScript, or the words aren't there — stay as they were, and
it names them. Videos, books and PDFs still need copying by hand.

## Widgets can't animate

An iPhone widget is a series of snapshots, not a running view. Rick's widget
works out a day of them ahead — a line for each hour, a pose for each quarter
hour — so it stays right even when iOS rarely wakes it. When one snapshot gives
way to the next, the new line slides in and the new pose fades in; that's as
much movement as a widget gets. He won't walk, groove or jump on the home screen; the app does
animate.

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
| `Shared/MediumRick.swift` | The medium widget: the sky by hour, the speech (or thought) bubble, the stars. |
| `Rick/RickApp.swift` | The app, and a gallery of medium widgets (`-widgetGallery` launch argument) for checking the design without a home screen — the shortest line, the longest, the longest quote, every time of day. |
| `quotes.txt` | Attributed public-domain quotes: `the words \| who \| where \| link`. |
| `my-quotes.example.txt` | The start of your own `my-quotes.txt` (gitignored). |
| `add-quotes.py` | Fills in `#@` lines in `my-quotes.txt` from their links, then runs `install.sh`. |
| `RickWidgets/RickWidgets.swift` | The widgets, their day of snapshots, and the Another button. |
| `Shared/SharedSkip.swift` | The Another count the app and the widgets share, in the keychain. |
| `install.sh` | Build, sign, install, and renew. |
| `check-core.sh` | Checks `RickCore.swift` against the real `lines.txt`, frames and `quotes.txt` with a plain `swiftc`. |
| `make-icon.swift` | Draws the app icon from his idle frame. |

The app and the widgets show the same line: Another in either moves both.
They share one thing, the Another count, in a keychain item
(`Shared/SharedSkip.swift`). A free Apple ID can't have an App Group — Xcode
switches the capability on but attaches no group to the profile — while its
profiles allow any keychain group under your team. The deck is seeded by the
week, so both deal the same lines in the same order: no repeats within a week,
a new shuffle the next.
