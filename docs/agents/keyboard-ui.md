# The iPhone keyboard's look and touch

The key plane, geometry, fonts, pages, key taps, the strip, the swipe trail, emoji and history panels. Read it before changing that part. Dates say when a thing was
measured or decided; where two passages disagree, the later one holds.

**The key plane is UIKit, outside SwiftUI.** `KeyPlaneView` is a direct subview of the
controller's root view, above the SwiftUI hosting view, pinned to the bottom with the height of
the keyboard less the strip. The hosting view keeps the strip and the emoji and history panels,
with a clear space where the plane is; `typing.setPlaneVisible` hides the plane while a panel
shows. Touches go from UIKit's hit test to the plane to `TypingController.handle` to
`TypingEngine`. It was a `UIViewRepresentable` first, and the owner lost letters when typing
fast. Suspected causes, all changed: SwiftUI's gesture handling on the hosting view (a cancelled
character touch types nothing), a lift that hit no key typing nothing (it now types the touch's
last key), and per-key work on the main thread (shift and suggestions are one pass per run-loop
turn, `scheduleTextRefresh`, and the strip is published only when it changed). Which one was the
cause is unmeasured, and none of them was the main one: see the next paragraph.

**The keyboard is never clear anywhere.** iOS routes a touch to a keyboard extension only where
the keyboard has drawn something. On a fully clear point the touch goes to the host app's
`_UIRemoteView` and never enters the keyboard's process: no hit test, no touch, nothing in any
log of ours. The key plane was clear between its keycap layers, so a fast tap that landed in a
6 pt gap, on a keycap's edge or in the strip gap above the first row was lost. Measured on
2026-11-25 with a typing lab in the app (since removed), which logged touches in the app's own
windows while a lab field was typed in: two Murmur lines lost eight letters, the app saw exactly eight touches
in `_UIRemoteView`, each at the lost key's place and each in a gap or within a point of a
keycap's edge. Apple's keyboard and Gboard typed the same sentence 41 for 41, and Murmur with
the warm microphone and haptics off still lost four, so neither of those is involved. Ruled out
on the way: SwiftUI cancelling touches, a busy main thread (0 stalls over 34 ms), two fingers at
once (`alllll` typed while `a` was held), the system's double-tap recognizer and the strip's
redraws. The root `UIInputView` and `KeyPlaneView` are therefore filled with
`DS.Keyboard.touchBackingUIColor` (alpha 0.001), and the plane overrides `draw(_:)` with an empty
body so its layer has a bitmap. **Do not set either back to `.clear`, and do not remove the empty
`draw`.** Whether a fill that faint counts as drawn is unverified until a lab run shows no
`_UIRemoteView` touches; if it does not, raise the alpha or draw the keyboard's own backdrop.

**The top row reaches into the strip while typing.** For `DS.Keyboard.typingStripReachSeconds`
(0.35 s) after any finger lands on the key plane, the plane also takes a touch in the strip's
lowest `typingStripReach` (12 pt) and types the top-row key under it (`KeyPlaneView.point(inside:with:)`;
the touch-down is clamped to the row's top edge and logged as `reach`). On 2026-11-25, with the
lost taps fixed, a pangram came out 41 for 41 at 7 keys a second, and in the free sentence after
it the `e` of "the" landed 0.3 pt above the plane, went to the strip's SwiftUI view and was not
typed. One sample; the reach and the window are guesses, unverified on a device. A suggestion
tapped in its lowest 12 pt within 0.35 s of a key types a letter instead, which is the cost.

**The keys follow the iOS 26 keyboard.** Measured from a screenshot of the stock keyboard on
2026-11-25: every key has one flat fill (`DS.Keyboard.key`, RGB 68 in dark), with no drop shadow
and 10 pt continuous corners. The punctuation page's seven keys
(`@ . , ? ! ' -`) are the stock letter width (`characterKeyWidth`, 33 pt, shrinking to fit a
375 pt phone), between shift at the leading edge and delete at the trailing one, as in the stock
keyboard's bottom letter row, so the gaps either side match it (six keys left 26 pt gaps); the digit and symbol pages fill
the row. Return shows the `return.left` glyph for a plain new line and a symbol when the field names
a job (`KeyPlaneView.returnSymbols`: arrow up for send, arrow right for go, a magnifying glass for
search, a check for done), on the stock blue key (`prominentUIKey`); next is a grey key with a chevron.
Compared with Apple's keyboard on the owner's iPhone on 2026-12-30. Light mode uses white keys, which is inferred, not measured.

**Geometry is measured from the owner's screenshots (iPhone 15 Pro, 393 pt, 2026-11-25).** Stock
keycaps are 43 pt tall on a 54 pt row pitch (11 pt between rows), 32.7 pt wide with 6 pt gaps;
stock lowercase letters have a 12.3 pt x-height (`letterUIFont` is 24.5 pt) and are centred on
the keycap by that x-height. The strip is 44 pt and its gap 8 pt, so the first row starts 52 pt
below the keyboard's top edge, where the stock keyboard's starts (51 pt), and the portrait
keyboard is 44 + 8 + 4 x 43 + 3 x 11 = 257 pt. A first measurement through the SwiftUI-hosted
plane showed about 16 pt of extra space above the keyboard and the strip was cut to 30 pt to
compensate; once the plane was a UIKit subview that space was gone and the strip sat against the
panel's top edge (2026-11-25), so it went back to 44. Landscape
keeps the older 44 + 6 strip and 32 pt keys (`stripHeightLandscape`). The m circle and the
recording capsule are 36 pt (`mCircleDiameter`, `recordingCapsuleHeight`). The m is lifted by
`DS.Keyboard.mGlyphLift` so its x-height, not its line box, is centred in the circle. A
first-row pop-up has only the strip plus gap (38 pt) above its key inside the view, so its head
is shorter than the stock one; unverified on a device. Key glyphs are placed by optical band
(`KeyPlaneView.textFrame`): x-height for a lowercase letter, cap height for anything else.

**The keyboard's height constraint is required, and the panel fits the height it gets.** On
2026-11-22 the emoji panel on an iPhone 15 Pro showed five rows with the top one cut in half,
no section title and no category bar. The keyboard had stayed 168 pt (the key page) while
`KeyboardView` forced a 260 pt frame, so SwiftUI centred the content and the keyboard clipped
46 pt off each end: padding, title, spacing and 16 pt of the first row above, spacing, bar and
padding (exactly 46) below. The height constraint on the controller's `view` (the
`UIInputView`) was at priority 999. The first size the system measures honoured it (the key
page came out at 168), but the system also pins the input view with its own required
`UIView-Encapsulated-Layout-Height` (other keyboards' conflict logs show it, for example
KeyboardKit issue 88), and an optional constraint never beats a required one, so changing the
constant did nothing and logged nothing. That mechanism is inferred from the screenshot's
geometry and those logs, not traced on this device. The constraint is now required, as Apple's custom keyboard guide writes it
("change its primary view's height constraint"); UIKit logs a constraint conflict while the
system's size and ours differ, and that log is expected. Separately, `KeyboardView` fills the
height it is given instead of a fixed frame, and `EmojiPanel` keeps the search field and bar at their
sizes and gives the grid the rest, dropping rows so none is under `DS.Keyboard.emojiMinCellHeight`
(40 pt), down to `emojiMinRows` (3): a 168 pt keyboard shows three rows, not a clipped panel.
The grid's vertical offset is pinned to 0 in `scrollViewDidScroll`. The key page, and so
every panel, is 257 pt in portrait, and the owner's phone reported 257 requested and 257 shown
on 2026-11-26, so the required constraint does resize the keyboard there. (The report that
showed it went with the diagnostics.)

**The strip is 44 pt and untrimmed; the space above it belongs to iOS and varies by app.**
iOS 26 puts a third-party keyboard inside its own rounded panel and, in some host apps, keeps a
margin above the keyboard's view that the extension can neither draw in nor remove (other
keyboards report the same; LimeIME's `docs/SAFARI_EXTRA_SPACE.md` traces it to the host's
`UIInputSetHostView` and finds that it depends on the focused field). Measured on 2026-11-25
from the owner's screenshots: in one app the m's top was 20 pt under the panel's edge (16 pt of
margin plus the strip's own 4 pt above the 36 pt m), in Notes it was about 4 pt (no margin). The
owner tuned a temporary "top trim" setting (0 to 4 pt, live on an open keyboard), settled on the
look with the stored value at 0, and saw that other apps did not follow, which is that margin.
The setting, its card and its signal are gone and `DS.Keyboard.stripHeight` stays 44: a trim
that suits a 16 pt margin would press the m against the panel's edge where there is none. What
stays from that work: `KeyboardView` places the strip directly above a clear space exactly as
tall as the plane, both from the keyboard's bottom edge, so a height iOS has not applied yet
shows as space above the strip and never between the strip and the keys. The strip is inside the
keyboard's own view, so it cannot cover the host app's content: the app is told the keyboard's
whole height, as for any keyboard.

**Capitals on the keys are a narrowed SF Pro.** The stock keyboard sets its keys in SF Compact,
which an app cannot ask for and may not bundle. Fitted on 2026-11-25 to letter widths measured
from the owner's screenshots, SF Compact matches the stock capitals at about 23 pt and the stock
lowercase at about 24.5 pt, both to 0.2 pt. In SF Pro at 24.5 pt the capitals were 10% taller and
about 18% wider than stock (2.4 pt off on average). The semi-condensed named width at 23 pt
(`UIFont.Width(rawValue: -0.1)`, which iOS honoured as `wdth` 80) came out 0.7 pt too narrow on
the phone and a little tall, and the owner called it weird. Capitals are now
`DS.Keyboard.capitalLetterUIFont`: SF Pro at 22.25 pt (the stock capitals' 15.6 pt height) with
the variable font's `wdth` axis set to 90 through `kCTFontVariationAttribute`, because a named
width snaps to a step. On the Mac the straight letters are within 0.4 pt and the round ones (O,
Q, G, C) about 1 pt wide: SF Compact flattens their sides and no width of SF Pro does. Whether
iOS honours the axis set this way is unverified on a device; if it does not, the capitals are
standard width at the smaller size. Lowercase stays `letterUIFont`, already within 0.5 pt.

**The number and symbol pages follow the stock keys** (owner's screenshots, 2026-11-26).
Digits and symbols use `capitalLetterUIFont`, the stock capital height; at the lowercase size they
were about 10% taller. The quote keys are labelled with the typographic marks (” and ’) and still
type what the field's smart-quote setting says. The second symbol row ends `¥ £ €`, `#+=` is
`symbolsSwitchUIFont` (13.25 pt, smaller than `123`), and `•` is `bulletUIFont` (40 pt) so its dot
matches the stock one. Checked on the phone the same day.

**Number and decimal fields open on a number pad** (2026-11-26; unverified on a device). They
open on `Page.numberPad`, a stock 3x4 pad of digits with their letters. A decimal field puts `.`
at the bottom left; a number field with the globe shows the globe there, and otherwise that cell
is empty. It is the same height as the other pages, and has no pop-ups, accents, page switching,
autocorrect or swipe. A phone pad and a name phone pad get iOS's own keyboard, because iOS never
shows a custom keyboard there. A space typed after a character on the numbers or symbols page
returns to letters in the same effect batch (`typedOnSymbolPage` in `TypingEngine`); a space with
nothing typed on that page stays where it is.

The pad's geometry is Apple's decimal pad measured on the owner's iPhone 15 Pro (393 pt, dark
mode, 1.641 screenshot px per pt, 2026-11-26). Apple's: keys 48 pt tall on a 54 pt pitch (6.4 pt
gap), three equal columns about 123.7 pt wide with 6 pt between and about 5 pt side margins; digit
keys RGB 87 on a RGB 55 board (Murmur's letter keys are 68); the bottom-left slot (`.`, globe or
empty) and delete have no fill, only `0` does. Every digit's cap top is 11 pt below its key's top
(0.229 of the key height), the same for 1 and 0, so digits are not centred vertically; the digit
cap height is 15.8 pt (22 pt regular). Letters under 2 to 9 have a 6.7 pt cap height (9.5 pt
semibold), a cap top 35.3 pt down (0.735 of the key height in Apple's screenshot; Murmur uses 0.75 after a device comparison), and "ABC" spans 23 pt (Murmur uses 24 after the same comparison), centred. The
`.` sits on the digits' baseline and the delete glyph is about 25 pt wide. Murmur keeps the
keyboard's height, so the four rows share the same 205 pt as the letter rows (4 x 43 + 3 x 11):
keys 46.5 pt tall with 6.33 pt gaps (`KeyboardMetrics.numberPadKeycapHeight`, `numberPadRowGap`),
5 pt margins and 6 pt gaps, with text placed by the fractions above of the shortened key
(`DS.Keyboard.numberPadDigitCapTop`, `numberPadLettersCapTop`). The unfilled slots are drawn
with `touchBackingUIColor`, not clear. The light-mode digit fill (white) is inferred, not
measured. Unverified on a device.

**Checked against Apple's custom keyboard guides** (2026-11-25: "Creating a custom keyboard",
"Configuring a custom keyboard interface", and the Human Interface Guidelines page "Virtual
keyboards"). Done as they say: the four `NSExtensionAttributes`, the required height constraint,
the globe key only while `needsInputModeSwitchKey` and wired to `handleInputModeList` for all
touch events, the input click, `UILexicon`, the proxy's traits (autocorrection, spell checking,
capitals, smart quotes and dashes, the return key's job), the double-space period, caps lock, and
setup and settings in the app, not in the keyboard. Fixed on that day: `hasDictationKey` is true,
because the m is a dictation key and iOS otherwise shows its own microphone under the keyboard.
Set in `viewDidLoad` and then in `init` it changed nothing on the owner's phone (the microphone
still showed; the owner has the system's dictation switched on). The last try overrides the
property so it always reads true and sets it again at each appearance. The owner does not mind
the microphone: if it still shows, leave it and do not try further.
The letters page's bottom row
follows the field's keyboard type, as the stock keyboard's does (`KeyboardLayout.rows(for:showsGlobe:field:)`,
`TypingEngine.setField`): an email field has the space bar, `@` and `.`; a web address field has
`.`, `/` and `.com` and no space bar; a web search has the space bar and `.`; a number field opens
on the number page. `.com` keeps its case under shift, darkens when pressed and has no pop-up.
Unverified on a device. **Open gap:** there is no `didReceiveMemoryWarning`
handling (the word model is memory-mapped and Bark is deliberately kept, so there is little to
release). The keyboard is iPhone only (`TARGETED_DEVICE_FAMILY = 1`),
so iPad's floating and regular widths do not apply.

**Small stock behaviours** (2026-12-30; built and tested on the Mac, unverified on a device).

- **Long press.** The characters and their order are Apple's US English tables on macOS 27
  (`TypingEngine.alternates(for:field:regions:)`). `TypingEngine.AccentRow` is the one source of the
  cells for drawing and choosing, laid out as the stock keyboard's on the owner's iPhone: the key's own
  character stays over the key, the accents that do not fit towards the farther edge go on the other
  side, and a long set (`a`) takes two lines. Entry 0 is the key itself and stays chosen until the
  finger moves `accentSlop`, so a press held too long still types the key.
- **Web endings.** `.com .org .edu`, two endings from the phone's region and languages, then `.net`:
  on `.com` in an address field, on `.` in an email or web search field, where a plain hold types
  `.com`. An address field has no space bar, so holding its `.` or `/` is the cursor trackpad. All
  three were seen on the stock keyboard.
- **Back to letters.** After something typed on the numbers or symbols page, a space or a return goes
  back; an apostrophe always does. A finger already down for the next character moves to the letters
  with the page, and its pop-up with it.
- **Trackpad.** It forgives 10 pt of roll before the hold. Vertical movement moves by lines
  (`CursorLines`): a line break is exact, a wrapped paragraph is estimated from the keyboard's width
  because an extension cannot see the host's wrapping. A line move keeps the cursor's place across
  the line (letter widths at 17 pt, `goal` through short lines), not its count of characters, as the
  stock cursor does: from under "four fiv" it goes up to "one tw". Only mostly vertical movement counts, or a
  sideways sweep's arc would jump lines. `TrackpadCursor` reads the text once per hold, because the
  host's context is stale for about 0.1 s after a move, and steps over whole emoji.
- **Return.** It ends the word as a space does: a pending correction and a text replacement apply, and
  closing marks expand replacements too. Where the field sets `enablesReturnKeyAutomatically` the key
  is dimmed and does nothing while the field is empty. `ReturnKeyGate` keeps it live after typing
  until the host reports a change, and for good in a host that never reports text: a wrong answer
  there is a dead return key.
- **Selected text.** The first `deleteBackward` takes the selection, so every rule that deletes back
  from the cursor checks `hasSelection` first. A mark typed over a selection only replaces it.
- **Fields.** `.twitter` has `@` and `#` beside the space bar, `.numbersAndPunctuation` opens on the
  numbers page. A field's `keyboardAppearance` is not read: overriding the style on the root view was
  taken out with the white-keys fix below, so the keys follow the trait collection iOS hands over.
- **Emoji in the strip.** A typed word that names an emoji offers it in the right cell (`EmojiWord`:
  one-word CLDR names less ambiguous ones, plus a short list), unless a correction is pending. Mid-word
  a tap swaps the word for the emoji; just after the word's space it adds the emoji beside it.

**Key taps.** Every ordinary key gives the input click and a light haptic tap
(`UIImpactFeedbackGenerator`, `.light`, at strength 0.7) at touch-down, as the stock keyboard does, through
`KeyFeedback` (`ios/Keyboard/KeyFeedback.swift`). SwiftUI buttons get it from `KeyPressStyle` or
`PlainKeyStyle` (the emoji category bar) when `isPressed` turns true, so the feedback no longer
waits for the release; the delete key (on each repeated deletion too), the globe key
(`.touchDown`), emoji cells, the tone row and history rows call it themselves. The talk key keeps
only the click, because its start pattern follows within moments. `Settings.hapticsEnabled` gates
the tap; the system's Keyboard Clicks setting governs the click. Unverified on a device.

**Typing felt heavy, and what was cut.** With the lost taps fixed the owner called typing
accurate but heavier than the stock keyboard (2026-11-25). Read off three diagnostics sessions:
a touch-down reached the keyboard a median 16 to 18 ms after it happened, and a lift's letter was
handed to `insertText` 20 to 24 ms after the lift, both about one 60 Hz frame; fingers stay down
a median 63 to 71 ms; the view was laid out 1.6 times per key. The stock keyboard runs inside
the host app, so some of the gap is the price of an extension. Changed, each unverified on a
device: (1) an ordinary letter or digit is sent straight to `insertText`; `typeInsert` used to
read `documentContextBeforeInput`, a round trip to the host on the main thread, before every
key, and now does so only for marks, the space, and when a suggestion's or a swipe's space is
waiting. (2) The plane's display link asks for 80 to 120 Hz (it asked for at most 60), and the
keyboard's `Info.plist` sets `CADisableMinimumFrameDurationOnPhone`. (3)
`viewDidLayoutSubviews` works the geometry out again only when the width, the orientation, the
globe key or the top trim changed. The owner then called typing perfect (2026-11-26); the
delays were not measured again. **The key tap is the light
impact at 0.7** (`DS.Keyboard.keyTapStrength`, in `KeyFeedback`): the owner tried light, soft and
rigid at strengths from 0.1 to 1 through two temporary settings and chose it by feel on
2026-11-25, because "heavy" was partly the tap at full strength. The settings are gone. Do not
change it without the owner.

**The swipe trail is a soft ribbon that relaxes behind the finger, and its width is a
setting.** Three versions, each from the owner's words (2026-11-25). An even 8 pt stroke of the
last 0.45 s of the path was static and rigid beside the stock keyboard's soft grey comet and
Gboard's thin fading line. A tapered outline at 35% of the label colour with a blurred shadow of
the same colour was still shiny and rigid: the shadow doubled the colour into a glow, and the
shape traced every touch sample. The trail is now `SwipeTrail` (`Sources/MurmurTyping/Input`), a
pure type that `KeyPlaneView` feeds and draws. A sample lives 0.6 s (`swipeTrailSeconds`) and the
width eases from `swipeTrailWidth` under the finger to nothing at the tail. At every frame each
sample but the newest moves a little towards the middle of its neighbours, more the older it is
(`swipeTrailRelaxRate`), so corners round off and the tail straightens as it ages: that is the
flow. The outline is one closed shape with a disc at each sharp turn (a swipe reverses at most
letters, and an outline alone folds into a hole there) and under the finger. It is drawn as four
filled copies (`SwipeTrail.layers`), each a little narrower and shorter than the last, at 5.5% of
the m's orange each (`swipeTrailUIColor`: `DS.Keyboard.wordmark` at `swipeTrailLayerOpacity`,
9% on dark keys and 16% on white ones): about 30% in the middle on dark keys with a soft edge,
and no shadow or blur anywhere. The first soft version was the label colour at 5.5% a layer; the
owner liked the shape and asked for the m's colour. The plane's display link redraws it at every frame while a finger is
down, and after the lift keeps running while the trail runs out and fades over
`swipeTrailFadeSeconds`. `Settings.swipeTrail` picks the width at the finger (thin, regular,
thick, bold: 6, 11, 15 and 19 pt), a `ChoiceKeys` card in the phone's Settings tab shown while
swipe typing is on. The look was checked on the Mac, not on the phone:
`MURMUR_TRAIL_PREVIEW=<folder> swift test --filter trailPreview` draws the trail over a dark
keyboard for three of the owner's real swipes. How it moves, and what four shape layers redrawn
at 120 Hz cost on a phone, are unverified.

**The emoji picker is Murmur's own, built to resemble Apple's.** `UIInputViewController` offers
no way to show Apple's emoji keyboard (only the next-keyboard and keyboard-list calls), so
`EmojiPanel` draws one, laid out as iOS 26's is (2026-11-26): a "Search Emoji" search field
at the top (a capsule with a magnifying glass; tapping it opens search mode, below), a grid that
scrolls sideways, and the category bar. There is no section title any more: the selected
category in the bar names the section. The field takes the title's place and is taller, so the
panel fits four rows in portrait and three turned, where it fitted five and three. The
panel matches the stock keyboard's size (measured 2026-11-26 from the owner's screenshots, iPhone
15 Pro, 393 pt): in portrait a 52 pt column pitch, 7 pt in, with 23 pt more between sections, so an eighth column
shows a slice (`emojiColumnPitch`, measured again 2026-12-31; it was 7 equal columns), faces 35 pt wide on
screen (a 38 pt font), a row pitch of about 54 pt, four rows, and a keyboard about 40 pt taller
than the stock letters keyboard. In portrait the keyboard is therefore `emojiExtraHeight` (48 pt)
taller while the grid shows (305 pt; `TypingController.setEmojiPanelShown`, called from
`KeyboardView.show`, added in `keyboardHeight` only in portrait and never together with search's
own extra height), which leaves the grid 215 pt, four rows of about 54 pt. Landscape is
unchanged. **Matched to Apple's screenshot, pixel by pixel** (2026-11-27, the owner's iPhone 15
Pro, both pickers in the same app): positions are measured from the keyboard's bottom edge,
because that host keeps about 17 pt of its own margin above Murmur's view and Apple's keyboard
has none, so Murmur's panel there is 9 pt taller than Apple's whatever the layout does. From the
bottom: the bar's centre 20 pt up, the last row's centre 65 pt up, a 40 pt field 9 pt from each
side and 8 pt above the grid, a 4 pt top inset (`emojiPanelTopInset` and the tokens after it).
The field reads "Search Emoji" (Apple's says so; "Describe an Emoji" was a guess) on RGB 64
(`emojiFieldFill`), with a 16 pt magnifying glass 12 pt in. The bar: ABC 13 pt from the edge,
lighter than the icons; every category icon in the label colour, medium weight at 16 pt; the
selected one on a 30 pt circle of RGB 64 (`emojiSelectionFill`) instead of a key-shaped fill; the
delete glyph alone with no keycap (`DeleteKey(bare:)`). Apple's dog face, apple and small
hatchback are private glyphs (none of the SF Symbols app's 9,524 symbols on that day), so
`DogFaceIcon`, `AppleFruitIcon` and `CompactCarIcon` (`Sources/MurmurDesign`) draw them; the data
keeps `leaf`, `fork.knife` and `car` as the symbols it names. Plain `face.smiling` already draws
as a filled disk on iOS 26, as Apple's smiley is. `MURMUR_EMOJI_BAR_PREVIEW=<folder> swift test
--filter EmojiBarPreview` draws the bar at 3x for comparing with a screenshot. Search mode keeps
its 36 pt field, unmeasured against Apple's. There is no
Genmoji button, by the owner's decision. Its data is `Sources/MurmurKit/Emoji/EmojiData.swift`,
generated by `Tools/gen_emoji.py`. **Order and membership are Apple's** (2026-11-26): the
sequence and the categories come from this Mac's private EmojiFoundation `EMFEmojiCategory`,
read by `swift Tools/apple_emoji_order.swift`, and only the resulting list of public emoji
sequences is committed (`Tools/apple-emoji-order.txt`); nothing private ships. The sequences are
matched to Unicode 17.0's `emoji-test.txt`
(`https://www.unicode.org/Public/17.0.0/emoji/emoji-test.txt`) and named from CLDR 48; the script
never downloads, and its header gives the URLs. Update with `make emoji UNICODE=<v> CLDR=<v>`
after Apple ships new emoji (usually an x.4 release, and this Mac updates). The generator fails
if Unicode is behind Apple (an Apple entry `emoji-test.txt` lacks). 41 `emoji-test` bases that
Apple hides are left out: the gendered families, the family 👪, 🧑‍🤝‍🧑 and ten flags. The glyph is
38 pt in portrait and `emojiGlyphSizeCompact` 30 pt in landscape (rows of about 37 pt), the tone
row's glyph 35 pt (26 scaled by 40 / 30) and the minimum cell height `emojiMinCellHeight` 40 pt.
The new size has not been seen on a device.
Skin tones cover single-modifier forms only, so couples and two-tone handshakes show their base
form with no variants. A long press shows the tone row; the choice is remembered per base emoji
in the shared defaults (`EmojiTonePreference`), the grid shows that form, and Frequently Used
keeps one entry per emoji, in the tone typed last (the owner's choice, 2026-11-27; Apple's keeps each tone apart).
**Frequently Used is ordered by Apple's score, not newest first** (`EmojiUsage`, 2026-12-31): each use is
worth 1 / (1 + 0.1 x emoji typed since) and the sum ranks the emoji, read off this Mac's EmojiFoundation by
typing into its list in memory. The section always holds 32, made up with common emoji, and the grid shows
only full columns of it (`EmojiGrid.counts`): five recents used to leave a half-empty column before the
smileys, which the owner called very off. The first start takes the order of the owner's stock keyboard from
`ios/TypingLM/emoji-seed.txt`, which is theirs and git-ignored: **never commit it**. The tone row cannot rise above the keyboard's top edge, so for the first
row it opens below the pressed emoji instead (above it everywhere else). **Press, hold and slide** (2026-11-26, unverified on a device): the grid's
long-press recognizer keeps reporting after it opens the row, and forwards the finger's location
in the panel's coordinates (`onToneDrag`) and its lift (`onToneRelease`). While it is down the
grid's scrolling is switched off, and the row highlights the tone under the finger (the current
tone's fill) with a `KeyFeedback` tick at each change. Lifting over a tone chooses it as a tap
does; lifting after sliding onto the row and away closes it and types nothing; lifting without
ever reaching the row leaves it open for a tap. `ToneRowLayout` in `EmojiPanel` is the one
source of the row's position and cells for drawing and hit testing. **Changing a chosen tone**
(fixed the same day): the grid shows the remembered toned form, so `showTones` always resolves
the base with `EmojiCatalog.base(ofToned:)`; it had treated a non-Frequently-Used emoji as its
own base, found no tones for a toned form and returned without opening the row.

**The grid is UIKit, not SwiftUI.** `EmojiGrid` (`ios/Keyboard/EmojiGrid.swift`) is a horizontal
`UICollectionView` with its own `EmojiGridLayout`: one section per category, each starting on a
fresh column, cells recycled as a `UILabel` with the glyph and nothing else. The first version
was a `LazyHGrid` of about 1,900 SwiftUI cells, each with a tap and a long-press gesture, and it
scrolled badly on a Release build on an iPhone 15 Pro. Category taps also failed while it was
moving, because `ScrollPosition.scrollTo(id:)` does not interrupt momentum and a 400 ms guard
(`isScrollingToSection`) then swallowed the offset updates. Do not go back to it. The grid tells
SwiftUI only three things: the section in view changed (`onSection`, called on a change and never
per frame), an emoji was chosen, or skin tones were asked for (a long press or the VoiceOver
"Skin tones" action). A category tap (`EmojiGridController.scroll(toSection:)`) stops any
deceleration or running scroll with `setContentOffset(current, animated: false)`, then animates
to the section's first column; every tap is honoured at once, and until the finger takes the
grid again the offset does not move the highlight away from the tapped section (the last
sections cannot reach the leading edge). `EmojiPanel` keeps the search field, the category bar and
the tone row. The grid reloads only when its `reloadToken` changes, which search uses for its one
row of results (`rows: 1`); the picker's own grid never changes it.

**Emoji search** (2026-11-26; nothing here has run on a device). Tapping the field switches
`KeyboardView` to its `.search` panel. The top of the keyboard becomes a Cancel button and the
field (the query drawn by the panel with its own caret, not a text field, because the keys are
Murmur's and the host's proxy is not the query), with one row of results under it
(`EmojiSearchPanel`, which reuses `EmojiGrid` with one row; Frequently Used while the query is
empty), and the key plane stays visible below on the letters page. Choosing a result types it
through the grid's path (`actions.insert`, `EmojiRecents.record`, `KeyFeedback.press`) and keeps
search open; the grid shows the user's remembered skin tone for each result, and long press on a
result does nothing. Return (the plane shows "search") and Cancel close search back to the grid,
as does the plane's emoji key, and the keyboard going away mid-search. **The seam is
`TypingController.searchSink`**: `beginSearch` sets it, and `apply` hands every insertion,
delete (repeats included), word delete and return to it before any text rule, autocorrect,
suggestion, swipe or auto-shift code runs; a touch-down while it is set does not recheck shift,
turn swiping on or ask for the next-letter bias, and `runTextRefresh` does nothing until
`endSearch`, which asks for the pass again. The m, the strip and its history button are not shown
in search, so there is no dictation. **The keyboard is taller while searching**:
`TypingController.keyboardHeight` adds `searchExtraHeight` (`DS.Keyboard.emojiSearchRegionHeight`
less the strip's 44 pt, 40 pt in portrait: 297 pt in all) and the plane keeps its own height,
through the same required height constraint as everything else, which `onHeightChange` re-lays
out. A taller keyboard after it first appeared was observed to apply on the owner's phone on
2026-11-26 (search opened and the keyboard grew by its extra height; an earlier ignored growth, on
2026-11-22, was before the constraint was required); the panel still lays out in the height it
gets, and with less than the region needs it puts the field and the results
in one row (`EmojiSearchPanel.compact`), where Cancel is missing and the emoji key and return go
back. **The engine** is `EmojiSearch` (`Sources/MurmurKit/Emoji`, pure and tested), over
`EmojiNames.swift`, which `Tools/gen_emoji.py` generates from the CLDR 48 English annotations
(`common/annotations/en.xml` and `annotationsDerived/en.xml`, Unicode License v3, in
`THIRD_PARTY.md`): each base emoji's name and keywords. Search is keyword only, with no model.
It tokenises and stems the query ("crying", "cries" and "cry" agree), drops filler words, and
scores a whole-name match above a name word, a keyword and prefixes of each (only the last query
word may be a prefix, as it is being typed), rewards matching more of the query's words, and
breaks ties by a short hand-written list of the most common emoji and by fewer words in the
entry. It is synchronous and runs on the main actor at each key, with no debounce: a query took
a median 2.5 ms and at most 5.6 ms in a debug build on the Mac (`EmojiSearchModel`). Results
show the remembered skin tone, and the results row has no long press and no tone action
(`EmojiGrid` is made without `onTones` there). **Measured on the Mac**
(`MURMUR_EMOJI_EVAL=1 swift test --filter EmojiSearchEvaluation`, 51 queries plus 20 held-out
descriptive ones): an accepted emoji is first for 45 of 51 and in the first five for 48 of 51
(94%); held out, first for 12 and in the first five for 15 of 20. The ranker was tuned on the
51 queries, so those numbers are in-sample. Vague wording ("take care", "my bad", "sounds
great") is where it misses. Unverified on a device: everything about the taller keyboard and the
look of the field.

**The history list is UIKit too.** `HistoryList` (`ios/Keyboard/HistoryList.swift`) is a
`UITableView` inside `HistoryPanel`, which keeps the header and the empty state. The SwiftUI
version, a `ScrollView` of `Button`s with `KeyPressStyle`, felt inaccurate on a device on
2026-11-22: a short flick could end as a tap that typed a row and closed the panel, and the
list did not follow the finger like a system list. That cause is inferred from how SwiftUI
buttons arbitrate inside a scroll view, not traced on the device. The table reloads only when
the rows change, so a SwiftUI pass never resets the scroll, and its iOS 26 edge effects are
hidden as the SwiftUI list's were. The emoji category bar keeps `DS.Keyboard.keySpacing`
before its delete key; without it the selected category's fill met the key's edge.
