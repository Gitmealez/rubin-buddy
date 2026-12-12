# Otto for iPhone

Otto on your home screen and Lock Screen: one of his lines, a new one every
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

The medium widget is the one made for the home screen: Otto beside a speech
bubble, under a sky that follows the time of day — dawn, paper, golden hour,
dusk, and night with stars. A short line gets big type; a long one wraps and
shrinks to fit. On a Clear or Tinted home screen the bubble turns to an
outline and Otto keeps his colours.

The app has him animated at the Mac app's own timings, his line, Another
thought, Keep (a kept-thoughts list), and Share as a picture.

## Less consuming, more making

The widgets nudge you off the phone, not onto it. Everything below works from
the widget without opening the app.

- **One thing today.** Name one thing in the app (or tap "What's your one
  thing today?" on the widget). The widget shows it under his line with a
  circle to tick it off and headphones to start a studio hour for it. From six
  in the evening it asks instead: **Did it** or **Not today**. Not today costs
  nothing; there are no streaks.
- **He reacts.** Tick it off and he fist-pumps for twenty minutes ("Made, not
  consumed."); let it go and he nods ("Fine. Tomorrow."). Thirty of his lines
  ask you to do something ("Go outside. Notice one thing."); those get a
  **Did it** of their own, once a day each (`actions.txt` lists them, word for
  word from `lines.txt`).
- **His room fills up with what you make.** Everything you tick off, and
  everything you say you made in a studio hour, puts one more thing in his
  room: a plant, records on the wall, a guitar, books, a lamp, string lights —
  24 in all. The large widget shows the room; the sofa in the app lists what
  put each thing there (swipe to take one back out). Nothing ever leaves on its
  own.
- **Studio hour.** 25 or 50 minutes, started from the app, the widget's
  headphones, the **Studio hour** control (Control Center, the Lock Screen, or
  the Action button on phones that have one). A Live Activity counts down on the
  Lock Screen and in the Dynamic Island with him grooving in headphones. When
  it's up he asks "What did you make?" (and a notification does, if you allow
  it); the answer goes in the room.
- **Nightstand.** The small widget in StandBy (phone on its side, charging):
  asleep under the stars at night, his line in big type by day.
- **The idea jar.** Catch an idea the moment you have it: the lightbulb in the
  app, the **Idea jar** button on the Lock Screen, the **Catch an idea** control
  (Control Center or the Action button), or Siri ("Give Otto an idea"). On a
  day you haven't named a thing, the widget and the app offer one back — a
  different one each day — and **Today** makes it the day's one thing. Your own
  ideas come before his lines to go and do.
- **Naming the day without opening the app.** Turn on **Ask me each morning**
  in the idea jar and a notification asks at the time you pick; answer it right
  there, or take the jar's idea with one button. Days you've already named
  aren't asked about. Siri works too ("Tell Otto my one thing", "Tell Otto I
  did it", "Otto, studio hour"), and so does answering the studio hour's "What
  did you make?" notification.
- **On the Lock Screen.** The rectangle shows today's thing (or the jar's idea,
  or done); the inline one too. Two round ones: **Studio hour** starts one with
  a tap and shows its ring counting down, **Idea jar** opens the app ready to
  write.

All of it lives on the phone. Your day is shared between the app and the
widgets in the keychain (see below); the full list of what you made is kept in
the app's own storage.

The art and his words are the Mac app's: `../frames` and `../lines.txt` are
copied into the app and the widget when they're built, so there's one set of
each for every Otto. The quotes are the iPhone's own, in `quotes.txt`.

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
four days or so, picks them up too). A line with no "who" is skipped, so a quote never shows as Otto's own.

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

An iPhone widget is a series of snapshots, not a running view. Otto's widget
works out a day of them ahead — a line for each hour, a pose for each quarter
hour — so it stays right even when iOS rarely wakes it. When one snapshot gives
way to the next, the new line slides in and the new pose fades in; that's as
much movement as a widget gets. He won't walk, groove or jump on the home screen; the app does
animate.

## Building it yourself

Needs a Mac with Xcode (and its iOS platform), [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`), and an iPhone on iOS 18 or later.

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
6. Long-press the home screen → **Edit → Add Widget → Otto**.

`sh ios/install.sh --simulator` builds for the iOS Simulator without signing.
The widget buttons, the Live Activity and the control need the keychain group,
so for those build for the Simulator signed with your team.

Launch arguments for checking the design: `-widgetGallery` shows the medium
widget at every time of day and the longest lines; add `-day` for the day's
states (named, did-you-do-it, did it, not today, studio hour, an action line)
or `-room` for the room at 0, 8 and 24 things and the nightstand.
`-studioTestMinutes 1` adds a one-minute studio hour, to see the end without
waiting.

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

**More than one phone.** List them all in `RICK_DEVICE`, separated by spaces
and in quotes. The Apple ID signed in on each phone doesn't matter: the app is
signed with the one in Xcode on the Mac, so one free team covers every phone
you've paired with this Mac (Developer Mode on, this Mac trusted). Each phone
gets its own build and its own 7 days, recorded in `build/expires-<n>`, and
the daily job renews each one when its time is short. A phone that can't be
reached is reported and the others still go ahead.

Three things learned the hard way:

- **Build for the phone, not "any iOS device".** Only a build whose destination
  is the phone registers it with your team; otherwise the profile doesn't list
  it and the phone refuses the install (`0xe8008012`).
- **Drop the cached profile before rebuilding.** Xcode reuses a cached profile
  while it's still valid, so a rebuild would carry the old expiry. `install.sh`
  deletes Otto's cached profiles first and checks that the expiry moved.
- **Mark the sprite full colour.** On a Clear or Tinted home screen iOS
  recolours a widget's images to the theme, and pixel art turns into a white
  blob. `widgetAccentedRenderingMode(.fullColor)` (iOS 18+) keeps his colours.

## How it's put together

He was called Rick until December 2026. The targets, bundle IDs, keychain
group and `rick://` links kept the old name, so an install updates in place
with everything you made.

| Path | What it is |
| --- | --- |
| `project.yml` | The Xcode project, for XcodeGen. `Rick.xcodeproj` is generated, not committed. |
| `Shared/RickCore.swift` | Which line, which pose, which hat — Foundation only. |
| `Shared/RickViews.swift` | The sprite (whole points per pixel, so it stays crisp), his line, colours. |
| `Shared/MediumRick.swift` | The medium widget: the sky by hour, the speech (or thought) bubble, the stars. |
| `Shared/RickLife.swift` | Your day — the one thing, what you made, a reaction, a studio hour — and what each moment makes of it. Foundation only. |
| `Shared/Glance.swift` | What a widget shows at a moment: his line, or what he says about your day; the strip under it. |
| `Shared/RoomArt.swift` | His room, drawn pixel by pixel, with as many things in it as you've made. |
| `Shared/Nightstand.swift` | The small widget in StandBy. |
| `Shared/StudioHour.swift` | Starting and ending a studio hour: the Live Activity and the reminder. |
| `Shared/Mornings.swift` | The morning question and the studio hour's "What did you make?", answered in the notification. |
| `Shared/RickIntents.swift` | The buttons: Did it, Not today, an action line's Did it, Start a studio hour. |
| `Rick/RickApp.swift` | The app: his line, the Today card, the top bar. |
| `Rick/TodayCard.swift`, `StudioSheet.swift`, `RoomSheet.swift` | Naming the one thing; a studio hour; the room and what put things in it. |
| `Rick/IdeasSheet.swift`, `OttoShortcuts.swift` | The idea jar and the morning time; what Siri and Shortcuts offer. |
| `Rick/MadeArchive.swift` | Everything you've made, kept in the app's own storage. |
| `Rick/WidgetGallery.swift` | Widgets laid out side by side (`-widgetGallery [-day|-room|-jar]`) for checking the design without a home screen. |
| `actions.txt` | His lines that ask you to do something, and so get a Did it. |
| `quotes.txt` | Attributed public-domain quotes: `the words \| who \| where \| link`. |
| `my-quotes.example.txt` | The start of your own `my-quotes.txt` (gitignored). |
| `add-quotes.py` | Fills in `#@` lines in `my-quotes.txt` from their links, then runs `install.sh`. |
| `RickWidgets/RickWidgets.swift` | The widgets, their day of snapshots, and the Another button. |
| `RickWidgets/StudioWidgets.swift` | The studio hour's Live Activity (Lock Screen and Dynamic Island) and its control. |
| `RickWidgets/LockWidgets.swift` | The round Lock Screen buttons (studio hour, idea jar) and the Catch an idea control. |
| `Shared/SharedStore.swift` | What the app and the widgets share, in the keychain: the Another count and your day. |
| `install.sh` | Build, sign, install, and renew. |
| `check-core.sh` | Checks `RickCore.swift` and `RickLife.swift` against the real `lines.txt`, frames, `quotes.txt` and `actions.txt` with a plain `swiftc`. |
| `make-icon.swift` | Draws the app icon from his idle frame. |

The app and the widgets show the same line: Another in either moves both.
They share two things in keychain items (`Shared/SharedStore.swift`): the
Another count, and your day (the one thing, a reaction, a studio hour, and what
the widgets made since the app last looked). A free Apple ID can't have an App
Group — Xcode switches the capability on but attaches no group to the profile —
while its profiles allow any keychain group under your team. If the keychain
can't be read, nothing is written over it. The deck is seeded by the
week, so both deal the same lines in the same order: no repeats within a week,
a new shuffle the next.
