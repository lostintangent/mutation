# Mutation's design

**Mutation is one sheet of glass with one row of controls on it.** The terminal's canvas is the window, lit faintly by whatever is behind it, and it runs edge to edge under a single strip of Liquid Glass that holds the window buttons, the tabs, New Tab, the palette's button and Settings. There's no title bar, no second row and no status bar. This document says how it looks and moves.

![A terminal tab in Dark and Light. One strip of glass holds the window buttons, four tabs with their shortcuts, New Tab, and the palette and Settings in a capsule at the corner, over a canvas that takes a soft wash of color from the desktop behind it.](window.png)

Every image here comes from a native prototype on macOS 27.2, with a mock grid in the library's metrics over a stand-in wallpaper. [The glass beside a plain background](#glass) and [the native window tabs](#the-strip) are captures of its window, with the system's own material and glass. The prototype draws every other board offscreen, where the system gives it no material and no glass, so both are imitated there with a blur of what's beneath, a rim and a shadow. The same prototype plays the strip's and the splits' motions, and their numbers were settled by stepping recordings of it frame by frame. The timings of [the strip's menus and a tab's sound](#the-strip), [a page that hasn't loaded](#the-web-tab), [the location field and New Tab's list](#the-location-field), [a moving split](#moving), [a float](#floating), [a command's bar](#commands), [the close sheet](#closing-a-running-program), [the quick terminal](#the-quick-terminal), [the command palette](#the-command-palette), [the list of themes](#themes), [the paste sheet](#pasting) and [the release notes](#updates) haven't been stepped in a recording.

Four rules shape the rest.

- **The canvas is the window.** Content fills every pixel, and the only chrome is glass that floats on it.
- **Every part is the system's.** The material, the glass, the window buttons, SF Symbols, the accent color, focus rings, menus and springs are AppKit's and SwiftUI's own, so the app changes when macOS does.
- **Color is quiet and means something.** A tab's tint names its project, and a mark says something happened. The amber stays the cursor's.
- **Motion follows the hand.** Things start where they were asked for and end where they land, at the pointer's rate, and any motion can be interrupted by the next.

## Glass

The canvas is three layers. At the back is the system's under-window material, `NSVisualEffectView` with `.underWindowBackground`, blending behind the window and always active. Over it the theme's background draws at 70% opacity. The grid draws on top, fully opaque: text, a cell's own background, the selection, find's matches and the cursor. A default background a program sets with OSC 11 is opaque too, since the program chose its inks against that color. A web page is opaque and its colors are its own.

[Glass in Thrush](https://github.com/lostintangent/thrush/blob/main/docs/design/glass.md) keeps the library's grid opaque because a window showing through at 92% made text hard to read. The material is why this glass reads where that didn't. Both halves below sit over the same window of 13 pt text in the opposite appearance, which is the worst thing a desktop puts behind a terminal.

![The same listing drawn twice over a window of text, in Dark and in Light. On the left, with the background at 92% and no material, the text behind shows through between the terminal's own lines. On the right, at 70% over the system material, the canvas is one even color.](glass.png)

Plain transparency passes every edge behind the window, at the same size as the terminal's own glyphs. The material does two things to what's behind it before the tint is applied. It blurs it until no edge is left: across that page of text the material varies by 4 levels out of 255 in Dark and by none in Light. And it squeezes it into a narrow band, so a white window comes through as `#4E4E4E` in Dark and a black one as `#C6C4C4` in Light.

That band bounds the canvas, so the worst case can be measured. These are captures of the canvas over full-screen fields of white, black, gray and the six saturated primaries, converted to sRGB.

| | Dark | Light |
| --- | --- | --- |
| Opaque background | `#131D27` | `#FBFDFE` |
| Canvas over a white window | `#242C33` | `#F2F3F4` |
| Canvas over a black window | `#181E26` | `#EBECEC` |
| Canvas over saturated colors | `#132D25` to `#271E33` | `#E9F3EB` to `#F3ECF5` |
| Worst case for contrast | white window | black window |
| Default text, opaque and worst case | 14.03:1 and 11.66:1 | 12.54:1 and 10.81:1 |
| Lowest ink, opaque and worst case | bright black, 5.66:1 and 4.70:1 | bright white, 4.52:1, and 4.50:1 once deepened |
| Cursor on the worst canvas | 6.61:1 | 4.86:1 |

**Glass never costs an ink its contrast.** Over the worst a desktop can put behind the window, every ink keeps 4.5:1, or all the contrast it has on its theme's opaque background where that's less. One rule holds every theme to that as it loads. A theme's worst canvas is its background at 70% over the far end of the material's band, `#4E4E4E` under a dark background and `#C6C4C4` under a light one. An ink that falls short against it moves toward white in a dark theme and toward black in a light one, just far enough.

Thrush's Dark comes through unchanged. In Light the two white inks sit at 4.5:1 on the opaque background, with no room to give, so the rule deepens them: white from `#6D767C` to `#646C72` and bright white from `#757575` to `#6B6B6B`. Below 65% Dark's bright black falls under 4.5:1 too, so 70% is the most glass the palette affords with a margin.

A split that doesn't take keys draws its background at 86%, as [focus](#focus) describes.

**Reduce Transparency** and **Increase Contrast** draw the opaque theme, and all the app's own glass, from the strip to a split's handle, the lists and the palette, becomes the theme's opaque backing with its outline. The backing is the theme's background lifted 7% toward its text, the treatment [Glass in Thrush](https://github.com/lostintangent/thrush/blob/main/docs/design/glass.md) gives Latest.

![The same window in Dark and Light with Reduce Transparency. The canvas is the theme's opaque background, and the tabs' capsule, New Tab and the corner's capsule are opaque with an outline.](reduce-transparency.png)

**Hairlines** in the glass, between a capsule's parts and between a list's groups, are the label color at 20% in Dark and 30% in Light, about 1.6:1 against the glass beside them in both and on the opaque backing.

The material stays active in a window that isn't key, so a build you're watching beside a browser keeps its look. The strip dims with the system's toolbar glass and the cursor draws hollow, which is how an inactive window reads. The window server draws the material, so the app still draws no frames while nothing changes.

## The strip

The big call is where tabs live, and the design puts them in a glass strip in the toolbar row rather than in native window tabs.

![The same window with macOS's native window tabs. A title bar carries the window buttons and a title, and a second row under it holds four equal tabs with titles only.](native-tabs.png)

Native window tabs are free, and they're wrong for this app in three ways the capture shows.

- **They cost a row.** The title bar and the tab bar are two rows, and the title is shown twice. The strip is one row, and the selected tab is the title.
- **A tab can say only its title.** Each tab needs a kind, a tint, a progress ring and an activity mark. `NSWindowTab` has a title and one accessory view.
- **Each tab is a window.** The strip's motion needs tabs that grow, slide and shrink under the app's control, and a strip that holds still under the pointer. The system animates its tab bar its own way.

What native tabs give for free the app builds: dragging a tab out into a window and into another window's strip, Merge All Windows and Move Tab to New Window in the Window menu, and ⌃Tab, ⌃⇧Tab, ⇧⌘[ and ⇧⌘]. The system's tab overview has no equivalent in version one. The window's title, for Mission Control and the Window menu, is its selected tab's.

![The strip in Dark and Light with every state: two pinned tabs, the selected tab, a tab with a progress ring, a hovered tab with its close button, a tab with an activity dot, a bell, a failed command and a finished one, each with its shortcut, then New Tab with its chevron, a local address button, and the palette and Settings in the corner's capsule.](strip.png)

From the leading edge, the strip holds the window buttons, one glass capsule with every tab, and New Tab. Settings and the palette share a capsule in the trailing corner. Beside it the trailing end belongs to the selected tab, and holds a page's controls, a local address a terminal offers, or the location field. The row between, up to the edge of whatever the trailing end shows, is empty and drags the window, and a double click there zooms it, as on any title bar. The app draws the strip itself, in the window's content under an empty unified toolbar that seats the window buttons in the row, so it owns every frame of the strip's motion. Each capsule is the system's regular glass.

| Part | Size |
| --- | --- |
| The row | 52 pt tall, the unified toolbar's height |
| A terminal's grid | Starts right under the row, in a window and in full screen |
| The tabs' capsule | 36 pt tall, regular glass, 92 pt from the window's leading edge, 8 pt from New Tab |
| The first tab | 96 pt from the window's leading edge, where the system puts a toolbar's first item |
| In full screen | The window buttons leave the row, so the tabs' capsule starts 8 pt from the window's leading edge and the first tab 12 pt. It travels there with Glide as the window enters and leaves full screen, and the row never keeps room for buttons that aren't there. |
| A tab | 28 pt tall, 4 pt inside the capsule, 2 pt apart, a 16 pt icon and a 13 pt title |
| A tab's width | 140 pt, selected or not, down to 100 pt on a full row, and 34 pt when pinned |
| A tab's shortcut | 12 pt in the tertiary label color at the tab's trailing end, 9 pt in, on a tab 120 pt or wider |
| New Tab | a glass capsule 36 pt tall and 60 pt wide, with `plus` in its leading 36 pt, a hairline 16 pt tall, and `chevron.down` at 9 pt in its trailing 24 pt |
| The corner's capsule | 36 pt tall and 64 pt wide, regular glass, 8 pt from the window's trailing edge, with `command` in its leading half, a hairline 16 pt tall, and `gearshape` in its trailing half |
| The trailing end | what the window keeps past New Tab, which the tabs' capsule never enters: 156 pt in a window of only terminals and 388 pt in one that holds a page, as [room in the row](#room-in-the-row) says |

**Every tab is one width.** A tab is 140 pt, selected or not, so selecting moves only the selection. On a full row every tab gives up width together, down to 100 pt, as Safari's do, and only then do the tabs scroll, as [room in the row](#room-in-the-row) says. So a row never cuts a tab while it could show them all. A title that doesn't fit fades out at its end.

**Shortcuts.** A tab shows the shortcut that selects it at its trailing end, ⌘1 through ⌘8 and ⌘9 on the last, as Mac window tabs do, so a row of short titles never looks empty. A pinned tab, a window's only tab and a tab past the eighth that isn't the last show none. Nor does a tab narrower than 120 pt, so a full row gives its room to titles, and since tabs scroll only at 100 pt, a shortcut never shows on a tab cut at an end without its title. A shortcut fades out over 0.1 s as its tab narrows past 120 pt, and back in as it widens.

**The selected tab** has a brighter fill inside the glass, as the selected segment of a segmented control does, washed with the tab's tint. That fill is the selection. In Light it has a hairline edge and a soft shadow, so it reads over a white page too. Its title is the primary label color at medium weight, and the others are the label color at 72% at regular weight, which reads at 4.5:1 on the glass where the secondary label color doesn't. Every frame shows one selected tab. As the selection travels, the tab it leaves keeps the selected title until the wash is halfway, and the tab it reaches takes it in that frame, by when a new tab has grown in.

**A window's only tab has no fill.** The capsule around it already says it's the tab you're in, and a fill inside it would be a pill within a pill on the first window a new install shows. Its icon and title are a selected tab's. As a second tab opens, the fill fades in over 0.15 s on the tab that's selected, and it fades out as the tabs go back to one.

![A window with one tab in Dark and Light. The tab has no fill of its own, so the capsule is the tab.](one-tab.png)

**Under the pointer**, everything in the strip that takes a click shows one fill, as a Mac toolbar's grouped buttons do. It's the label color at 10% in Dark and 7% in Light, a system glass button's own hover, in a capsule 4 pt inside the glass's top and bottom and as wide as what it covers. A tab that isn't selected takes it, and so do each half of New Tab and of the corner's capsule, a local address, and each control in a page's capsule, where the icon and host take one fill together. A disabled control takes none. The fill comes and goes at once, as the system's does.

**Icons.** A terminal's icon is a chevron in its tint, and a page's is its favicon, or `globe` until it has one. A favicon draws with 3.5 pt corners, so a square one with its own background sits on the glass as softly as the icons beside it. A tab's title is the spec's: the program's title, or else the running program, or else the folder, unless a person has given the tab one, which no program's title replaces.

**The title card.** Resting the pointer on a tab for 0.5 s hangs a card of glass under it, 6 pt below the tabs' capsule with its leading edge on the tab's. It holds the tab's whole title at 13 pt and medium weight in the label color. Under that, at 12 pt in the secondary label color, is a terminal's folder with `~` for home, or a page's address without `https://` or `www.`. A tab of several splits shows its focused split's. Every tab has a card, pinned tabs included, so a title that fades out at its end is a rest away and a title that fits still says where it is. The card is as wide as its longer line, never narrower than its tab and at most 320 pt. A longer title wraps to three lines, and a folder or address too long for the card is truncated in the middle, as Finder does. It stays 8 pt inside the window and never takes a click. It's the tab's only tooltip, and on the sound mark it steps aside for the mark's own. [Tabs in motion](#tabs-in-motion) shows how it comes and goes. VoiceOver doesn't read the card, since the tab speaks its title, and the folder or address is the tab's help.

![The title card in Dark and Light, on a strip of 140 pt tabs. In Dark the pointer rests on a terminal tab whose title, a running swift test command, fades out after “swift test --”, and the card under it reads the whole command over ~/Desktop/mutation. In Light the pointer rests on Spotify's tab, and the card reads “Spotify – Web Player: Music for everyone” over open.spotify.com.](title-card.png)

**Renaming.** A double-click on the selected tab's title, or Rename Tab in its menu, the Window menu or the palette, turns the title into a field right in the tab, with the title selected so typing replaces it, and an accent ring around the tab as around the location field. Its placeholder is the automatic title. Return or a click away keeps what's typed, and Escape puts the title back. Clearing the field gives the tab its automatic title again. Nothing opens a dialog. A pinned tab shows no title, so it offers no Rename.

**Tint.** A tab's hue is one of the theme's own, so the chrome always belongs to the terminal's palette and follows a theme change. It comes from the tab's project, which is the nearest folder above it with a `.git`, hashed over the theme's blue, magenta, green and cyan, so a project keeps its color across tabs, windows and launches. A project is never red or yellow, because in the strip those mean Failed and Bell, and a red chevron would read as an alarm on a tab where nothing is wrong. Tabs in the home folder have no tint, and a page takes the tint of the tab that opened it. Tab Color in a tab's menu sets any of the six by hand, red and yellow included, or goes back to the project's. The tint colors only the icon, the selection's wash at 16% in Dark and 10% in Light, and the slab that shows where a split will land.

**Marks** take the icon's place, and the icon returns when the tab is selected and seen. A tab shows the first of these that applies, and a muted split raises none but Progress, as muting below says.

| Mark | When | Looks like |
| --- | --- | --- |
| Close | The pointer is over a tab that isn't pinned or the window's only one | `xmark` in a 16 pt circle, where the icon was |
| Progress | The program reports progress with OSC 9;4 | A 12 pt ring in the tint, filling clockwise. An error turns it red, and indeterminate progress turns it. |
| Failed | A command [failed](#commands) in a tab you weren't looking at | `exclamationmark.circle.fill` in the theme's red |
| Bell | The program rang the bell or posted a notification in a tab you weren't looking at | `bell.fill` in the theme's yellow, which swings twice as it arrives |
| Finished | A command that ran for 10 s or more ended without failing in a tab you weren't looking at | `checkmark.circle.fill` in the theme's green |
| Activity | Output arrived in a tab you weren't looking at | A plain 7 pt dot in the tint, as an unread message has, with no ring |

**Pinned tabs** sit first, as icons 34 pt wide, with a hairline between them and the rest. They keep their marks and have no close button.

**Sound.** A tab with a page that's playing sound shows four bars at its trailing end, between the title and the shortcut. Both stay, so the title gives up 22 pt and nothing else in the tab moves. The bars are 2.5 pt wide with round ends, 1.5 pt apart, in a 16 pt square on the title's line, and each grows from its middle. They take the tab's tint, or the accent color when it has none, as the Activity dot does, so the strip gains no color of its own for sound. WebKit says only whether a page plays, never how loud, so the bars keep [a rhythm of their own](#tabs-in-motion) and don't pretend to follow the music.

The bars are a button. A click mutes the tab without selecting it, and `speaker.slash.fill` takes their place, at 12 pt and medium weight in the secondary label color, or the label color at 85% on the selected tab and under the pointer. It stays for as long as the tab is muted, whether or not anything plays, through every page the tab visits and from one launch to the next. A click on it unmutes the tab. Under the pointer the button has a 22 pt circle of the label color at 12%, the close button's fill, and takes a click anywhere in it. Its tooltip is “Mute Tab” or “Unmute Tab”. A press that travels 4 pt picks the tab up, as it does anywhere on a tab. The dots that stay for a moment after the sound stops aren't a button, since there's nothing left to mute.

A page that mutes itself, as a video that plays on its own does, isn't playing sound, so its tab shows nothing. A tab of several splits shows the bars while any page in it plays unmuted, and otherwise the muted symbol only once every split in it is muted. A pinned tab shows the bars or the muted symbol in the icon's place when no mark has it. A click there selects the tab, as it does anywhere on a pinned tab, so a pinned tab mutes from its menu. The button is hidden while the title is a field. VoiceOver reads the tab's value as “Playing sound” or “Muted”, and the button as “Mute Tab” or “Unmute Tab”.

**Muting** is for any split, and a muted split never asks for your attention. A muted page plays no sound. A muted terminal raises no Activity dot and no Failed, Bell or Finished mark, sounds no alert and posts no notification, so a program that redraws on its own, such as lazygit, can sit in a background tab without lighting it up. Its Progress ring still shows, since that says where a program is rather than calling you. Muting takes away the split's marks and notifications, as seeing them does, and nothing that happens while it's muted is kept for later.

- Mute Tab, in the tab's menu, the palette and the Window menu, mutes every split in the tab, and so does a click on a page's bars. Once every split is muted it reads Unmute Tab.
- Mute Split or Unmute Split, in every split's right-click menu, acts on that split alone. A tab with only some splits muted looks like any other.
- A tab whose splits are all muted shows `speaker.slash.fill` in the bars' place, terminals and pages alike, so one symbol always means muted.
- A split opened in a muted tab starts muted, and a split moved to another tab keeps its mute. Mute is saved with the split and outlives a relaunch.

![The strip in Dark and Light, and in both with Reduce Transparency. A pinned tab shows four blue bars in its icon's place and the next a slashed speaker. After the selected tab, a page tab shows the bars between its title and ⌘4, a muted one shows the slashed speaker before ⌘5, and a tab with a magenta tint, under the pointer, shows its close button and magenta bars in a circle.](sound.png)

![One tab at six moments, in Dark over Light. Sound starts: four dots, the first two already rising. Playing: four bars of different heights. Sound stops: four dots. The pointer on it: the bars in a circle, with the tab's close button showing. Muted: a slashed speaker in the bars' place. Reduce Motion: four bars standing still.](sound-steps.png)

**A local address.** When a terminal in the selected tab prints an address on this Mac, such as a dev server's `http://localhost:5173/`, the strip's trailing end offers it as a glass button with `globe` and the host and port. A click opens it in a split beside the terminal that printed it, [maximized](#maximizing) in the same Settle, so the page fills the tab with its server running underneath and ⇧⌘↩ shows them side by side. An Option-click opens it in a tab beside the terminal. The button leaves once the page is open, in a tab, a split or the float, or the server stops answering, and it shows the globe alone when the row is short of room.

**New Tab** is two buttons in one capsule, as a Mac toolbar's button is when it has an action of its own and a menu. `plus` opens a terminal at once, and it sits where it would in a circle, so the capsule only adds the chevron beside it. The chevron, or a secondary click on either half, opens [New Tab's list](#the-location-field). The hairline between them is the one after the pinned tabs, and it says the halves do different things, where a chevron alone would make the whole button a menu. Each half takes the fill under the pointer, and the chevron's keeps it while the list is open. Their tooltips are “New Tab” and “More ways to open a tab”.

**The palette and Settings** share the corner's capsule, two buttons in one as New Tab is. `command`, the palette's button, opens [the palette](#the-command-palette) and closes it, and `gearshape` opens [Settings](#settings) and closes it. Each half takes the fill under the pointer, and holds the selected tab's fill, 4 pt inside the capsule, while what it opens is open. The capsule shows on every tab and never moves, so it's a place the hand learns, where New Tab slides along with the tabs, and `gearshape` keeps the corner itself. So the strip ends as it begins, with a capsule of two buttons and a glass list under it. Their tooltips are “Command Palette” and “Settings”. While [Keep Awake](#settings) is on, `gearshape` wears a small cup.

**A tab's menu** is the system's menu, so it looks the way macOS draws a contextual menu. On macOS 27 that's titles alone. The system shows a menu item's image only where it chooses to, and the app's contextual menus give no shortcuts, as the system's own don't, since a shortcut acts on the selected tab or the focused split and the menu acts on the one clicked. The app still gives every action one symbol, the same in the menu bar, a tab's menu, New Tab's list and [the palette](#the-command-palette), so the palette's rows and any menu where macOS does show an image can't drift apart.

| Item | Symbol |
| --- | --- |
| New Tab After | `plus` |
| Move Tab to New Window | `macwindow.on.rectangle` |
| Split Right and Split Down | `rectangle.split.2x1` and `rectangle.split.1x2` |
| Split Right (Web) and Split Down (Web) beside a terminal, or Split Right (Terminal) and Split Down (Terminal) beside a page | `globe`, or `apple.terminal` |
| Rename Tab | `pencil`, on a tab that isn't pinned |
| Pin Tab, or Unpin Tab | `pin`, or `pin.slash` |
| Mute Tab, or Unmute Tab | `speaker.slash`, or `speaker.wave.2` |
| Tab Color | `paintpalette`, with a submenu of Project and the six hues, with a checkmark on the one in use |
| Add to Favorites, or Remove from Favorites | `star`, or `star.slash` |
| Close Tab and Close Other Tabs | `xmark` on Close Tab, which stands for both |

A separator follows Move Tab to New Window, Split Down (Web) or Split Down (Terminal), and the favorite.

![A tab's menu in Dark and Light, with its thirteen items in four groups: New Tab After and Move Tab to New Window, the four splits, the tab's own settings with a chevron beside Tab Color, then Close Tab and Close Other Tabs. It shows no symbol and no shortcut.](menus.png)

### Room in the row

![The same window at four widths, with a pinned terminal and four pages, Toy Box selected and its address in the page's capsule. In Dark at 1161 pt every tab shows at 140 pt with its shortcut, and the empty row is down to 40 pt. In Light at 1006 pt the four pages share the row at 101 pt with no shortcuts, all of them whole. In Dark at 860 pt they're at 100 pt and scroll: the pinned terminal stays, the end of GistPad's title fades under the leading end, Toy Box shows whole and Spotify's icon fades under the trailing end, and the page's capsule is unchanged. In Light at 600 pt the capsule holds the pinned terminal and Toy Box at 100 pt, the empty row has closed to 8 pt, and the host fades out after “localhost:31”.](room.png)

**The trailing end always shows.** Past New Tab a window keeps room for its trailing end, so nothing there hides on a crowded row and selecting a tab or focusing a split never moves one.

| Window | What it keeps past New Tab |
| --- | --- |
| Of only terminals | 156 pt: 40 pt of empty row, 36 pt for a local address's globe, and the corner's capsule with 8 pt on either side |
| That holds a page, in any tab or split, an empty web tab included | 388 pt: 40 pt of empty row, 268 pt for the page's capsule, and the corner's capsule with its margins |

The 40 pt is the row's least gap, which always drags the window and zooms it on a double click. A local address shows in full where the row has room for it beside that gap, and as its globe otherwise, with its address in the tooltip. With a terminal selected in a window that holds a page, the page's room is empty row, or a local address in full. The room grows as the window's first page opens and shrinks as its last one closes, with Slide, as a tab opens or closes.

**Past that, the tabs narrow, then scroll.** The tabs' capsule wraps every tab at 140 pt while they fit. Past that it stops growing, and the tabs share its room at one width, down to 100 pt, so a full row narrows its tabs before it cuts one. At 100 pt they scroll inside it, so neither a narrower window nor one more tab narrows them further. Pinned tabs and their hairline stay at the capsule's leading end, and the rest scroll beside them. Where tabs run past an end, they fade out over its last 24 pt, so a tab cut there reads as more of the row and not a broken one. The fade grows in over the first 24 pt of scroll rather than appearing at once, and the end the row is scrolled to is sharp. The selected tab always shows whole: a click, a shortcut or a new tab scrolls the row just far enough to bring it 24 pt clear of a faded end, in the motion that selects it, and where the capsule is too narrow for that, the fade beside it gives way. A swipe or the scroll wheel over the strip scrolls it, and the shortcuts reach a tab that's out of sight.

**When one tab is all that fits.** When the capsule is down to the pinned tabs and one more at 100 pt, at 656 pt in a window that holds a page and 424 pt in one of only terminals, both without pinned tabs, the trailing end gives way, in this order, so the page's address goes last:

1. The empty row closes to 8 pt.
2. The host shortens, fading out at its end. When the capsule is down to 200 pt the host goes, leaving back, forward, the page's icon and reload, 132 pt, so a page can always go back and open its address in the field.
3. Last, the tabs' capsule gives up the rest, pinned tabs included, and once it's narrower than the selected tab it keeps that tab's leading end, so its icon shows. At the window's least width, 420 pt, a window that holds a page shows the selected tab's leading 32 pt.

## Tabs in motion

Four springs carry every tab motion and a split's grip, given as SwiftUI's duration and bounce.

| Spring | Duration | Bounce | Carries |
| --- | --- | --- | --- |
| Slide | 0.35 s | 0.15 | Tabs making room, closing a gap and settling after a drop |
| Glide | 0.25 s | 0.10 | The selection moving between tabs, and a drop's slab moving between edges |
| Lift | 0.20 s | 0.30 | A tab or split leaving its place under the pointer |
| Grow | 0.20 s | 0.10 | A split's grip growing into its handle and shrinking back |

Springs keep their velocity when a new motion interrupts them, so closing three tabs quickly or dropping a tab mid-slide never restarts or snaps anything. With Reduce Motion nothing travels: every change below becomes a 0.15 s cross-fade in place, and a dragged tab still follows the pointer.

| Moment | What moves | Reduce Motion |
| --- | --- | --- |
| **New Tab** with ⌘T or the button | The tab grows from no width at the end of the capsule, so it comes out of New Tab, which slides along ahead of it, and the selection travels to it. Slide. Its icon and title fade in over 0.2 s as it grows. On a full row New Tab stays where it is, and the tabs narrow as the new one grows, or at 100 pt scroll to their end, in the same Slide. The canvas changes at once, with no fade, because a new terminal must feel instant. The new tab shows no close button until the pointer moves, so a double click on New Tab can't close it. | The tab fades in at full width |
| **A tab from a link** or an Option-click on a local address | The same, growing from the trailing edge of the tab that opened it | The tab fades in beside it |
| **Select** | The selection glides to the tab and its wash turns to that tab's tint on the way. Glide. Nothing else in the strip moves. The canvas changes in the same frame as the click. | The selection cross-fades |
| **Close** | The tab's icon and title fade in 0.1 s as its width closes to nothing and its neighbors close the gap. Slide. If it was selected, the tab that takes its place is. A click on a close button doesn't select its tab first. In a scrolled row the tabs after it close the gap, or the tabs before it once the row is scrolled to its end. On a row narrowed below 140 pt the rest widen in the same Slide to take back the room, except after a click on a close button. Then they keep their width while the pointer stays on the tabs' row, so the next close button comes under it, as in Safari, and widen with Slide once it leaves or the window loses focus. | The tab fades out and the rest move at once |
| **Close several** | The rest close up at once, however a tab closes. A closing tab gives up its clicks the moment its close begins, so each click lands on whatever is under the pointer then. | The rest move at once |
| **Reopen** with ⇧⌘T | The tab grows back where it was, as a new tab does | The tab fades in |
| **Pick up** | A press selects the tab. After 4 pt of travel it lifts to 104% onto its own capsule of glass with a soft shadow, so the tabs it passes over don't show through its title. Lift. The capsule keeps a gap its size. | No scale, the glass and shadow fade in |
| **Reorder** | The tab follows the pointer exactly, along the strip and inside the capsule. Each neighbor slides aside once the tab covers half of it. Slide. A tab stays among its own, pinned or not, and stops at the hairline, so it never changes width in hand. Pin Tab in its menu is what moves it across. In a scrolled row, a tab within 24 pt of a faded end scrolls the row toward it. | Neighbors change places at once |
| **Tear off** | Past 24 pt above or below the strip, or past the window's side, the tab leaves the capsule, which closes its gap, and a trackpad gives the generic tick. An emptied capsule fades as it narrows past its height. Its window goes back to the tab it showed before the press. When that was the tab in hand, it shows the one that would take its place had it closed, or an empty canvas when it was the only tab. So what's under the chip is what a drop there would change. The tab stays in hand as it lifted, and from there it moves as [a split does](#moving). A cancel puts it back in its gap, selected again, and a window whose only tab lands somewhere else closes. | The same |
| **Drop** in a strip | The strip opens a gap as the tab comes near and the tab settles into it. Slide. | The tab fades into place |
| **Drop** anywhere else | It lands as a split or a window, or goes back to its gap, as [moving](#moving) describes | |
| **Cancel** with Esc | The tab flies back to its gap. Slide. | The tab reappears in place |
| **The title card** | After a 0.5 s rest on a tab, its card fades in over 0.12 s as it drops 4 pt from under the capsule. While it shows, the pointer on another tab sends it there at once, with no rest. Glide. Its size moves with it, and its text cross-fades in the first 0.1 s. It stays while the pointer is anywhere on the tabs' row, the gaps and the hairline included. Off the row it waits 0.3 s, so a slip past the edge doesn't lose it, then fades out over 0.15 s. A press, a keystroke or the window losing focus hides it at once, and that tab shows it again only after the pointer has left it. | It fades in where it hangs, and cross-fades to the next tab in 0.15 s |
| **A mark arrives** | It scales up from 60% in 0.2 s. A bell swings 12° each way twice in 0.4 s. | It fades in, and the bell holds still |
| **A mark goes** | As its tab comes in front, the mark cross-fades to the tab's icon in 0.15 s while the selection arrives | The same |
| **Sound starts** | The title makes room at once and the bars fade in over 0.2 s as four 2.5 pt dots. Each rises to its low in turn, 0.06 s after the one before, in 0.25 s with ease out. From there each swings between its low and its high for as long as the sound plays, with ease in and out: 5 and 11 pt in 0.36 s each way, 7 and 14 pt in 0.48 s, 5 and 12 pt in 0.42 s, and 4 and 9 pt in 0.54 s. No two bars share a period, so the shape takes a minute to come round again, and no bar ever jumps. | The bars fade in over 0.15 s and stand still at 7, 13, 9 and 5 pt |
| **Sound stops** | Each bar eases down to its dot in 0.4 s. The dots hold for 2 s, so the quiet between two songs never blinks the bars away, then fade out over 0.25 s, and the title takes its room back. Sound that returns while the dots show raises the bars from where they are. | The bars stand for the same 2.4 s, then fade out over 0.15 s |
| **Mute** and **Unmute** | The bars fall to their dots in 0.12 s as they cross-fade to the muted symbol over 0.15 s. Unmuting cross-fades back over 0.15 s as the bars rise the way they start, and when nothing is playing by then the symbol fades out alone. On a tab playing nothing, muting fades the symbol in alone over 0.15 s. | A 0.15 s cross-fade |

## The web tab

![A web tab in Dark and Light. The tab is like any other, and a glass capsule at the strip's trailing end holds back, forward, the page's icon and address, and reload, beside the corner's capsule. The strip's row is the page's own color.](web.png)

A page has no second row either, and its tab is a tab like any other, with the page's icon and title. What the page needs sits at the strip's trailing end in one glass capsule: back and forward, the favicon and the address's host, with its port when it has one, and reload. The capsule is 268 pt wide, and a host too long for it fades out at its end, as a tab's title does. It's always in sight while a page has the keyboard, since its address is how you know where you are, and [room in the row](#room-in-the-row) says how the row keeps a place for it. A two-finger swipe goes back and forward, as in Safari. The page's split has [a handle](#the-handle) as a terminal's does, a small grip at its top center until you ask for its buttons, so a site's own Sign in or avatar in its corner is never covered, and its navigation only while you're using them.

![A page in a tab of three splits, at the top right beside Vim and over the dev server, in Dark and Light. The page's capsule in the strip holds back, forward, its address and reload. In Dark the pointer is a hand on the site's own Sign in in the page's top corner, and the page's grip, a small glass capsule with an ellipsis, shows at its top center, clear of the site's name and links. In Light the pointer has rested on the grip, which has grown in place into the handle over the start of the site's Docs link, and the pointer is on Split Down with its tooltip showing.](web-splits.png)

While the page loads, reload turns to stop and a 2 pt line in the accent color fills along the capsule's bottom edge, so a click on a link always answers. VoiceOver and Full Keyboard Access reach its buttons. In a tab of several splits it belongs to the focused split, so it acts on the page that has the keyboard, and the pointer over another split changes nothing. With a terminal focused, its place is empty row.

Zoom In, Zoom Out and Actual Size zoom the focused page as Safari does, a step at a time through Safari's levels from 50% to 300%, and Zoom In or Zoom Out turns off at its end of them. The zoom belongs to the split rather than the site, as a terminal's font size does, so the page keeps it as it goes to other addresses and when the workspace opens again.

A page at the window's top runs up under the strip, as a terminal's canvas does. Its content starts below the strip, and scrolls up under it, and a sticky header sticks just below it, as in Safari. The strip's row takes the page's color, so the row and the page read as one surface from the window's top edge: its theme color, else the background at its top edge, so a page whose color is on an inner element or a sticky header shows it, else the page's own canvas, white for a page that sets none. Each capsule in the strip then draws in the appearance the row under its middle asks for, whatever the Mac's: Dark over a row where white text has more contrast than black, below a relative luminance of about 0.179, and Light over any other, so a white page under a Dark window gets dark titles on light glass. In a tab whose top edge holds a terminal and a page, the tabs can follow the terminal while the page's controls follow the page, as each piece of the system's glass reads what's under it. A capsule changes as one, its glass, titles, symbols and fills, in the same fade as the row's color. What hangs under the strip, such as the title card and the glass lists, sits over the page rather than the row and keeps the Mac's appearance.

**An empty web tab is part of the window.** Until its first page has painted, a web tab shows the canvas a terminal has, the theme's background over the window's glass, and its row is the strip's glass over that canvas, as over a terminal. So a new web tab looks right from its first frame in Dark and Light, and nothing of WebKit's own white ever shows. Its tab shows `globe` and “New Web Tab”, the item that opened it, until it goes to an address. The first page fades in over the canvas in 0.15 s once it has painted, with Reduce Motion too, and the row takes the page's color in the same fade. From then on a page stays until the next one has painted, as in Safari. The row takes each page's color as it paints, and again when the page moves to another address, sets a theme color or the Mac changes appearance.

A local address that doesn't answer yet is common, since the page often opens before its server is up. The tab then shows the canvas a terminal has, the theme's background over the window's glass, with the system's small spinner in its middle and "Waiting for localhost:5173" 12 pt below it, at 13 pt in the label color at 72%, as the tabs' titles are, since the secondary label color reads under 4.5:1 on a light canvas. It loads the moment the server answers.

Any other failure shows on the same canvas, centered in the same place, and nothing in it is colored, because a page that didn't load isn't an alarm.

| Part | Looks like |
| --- | --- |
| The symbol | `exclamationmark.triangle` at 28 pt in the secondary label color |
| The title | "Can't open" and the address's host, 10 pt below, at 15 pt semibold in the label color |
| The reason | The system's own words for the failure, such as "A server with the specified hostname could not be found.", 4 pt below, at 13 pt in the label color at 72%, centered and wrapped at 360 pt |
| Try Again | The system's glass button at its regular size, 14 pt below. ⌘R does the same. |

The tab keeps `globe` and shows the address's host as its title. In a split too narrow for 360 pt the text wraps 16 pt inside the split's edges.

![A page that hasn't loaded. In Dark the canvas shows a spinner over "Waiting for localhost:5173". In Light it shows a failure: a triangle, "Can't open staging.acme.dev", the reason and Try Again.](waiting.png)

A terminal waits on the same canvas as a page when the server already runs as many terminals as it allows, each with a window or a running program. Under the spinner it says "Waiting for a free terminal" and, 4 pt below, wrapped at 360 pt, "Mutation is running as many terminals as it can. Close one, and this one starts." It starts the moment another terminal closes.

⌘F shows the system's find bar along the page's top, below the strip, since WebKit's public find reports no count and highlights only one match, so it can't drive the terminal's find bar. Safari's Develop menu inspects the page, since an app can't open the Web Inspector itself.

## The location field

![The location field at the strip's trailing end, beside the corner's capsule. In Dark "loc" is typed and completed to localhost:5173, over a glass list of a favorite page behind a quiet fill, another local address and a folder. In Light nothing is typed, and the list shows two favorites with filled stars and five recent pages and folders, with an xmark and an outlined star on the recent under the pointer.](field.png)

⌘T opens a terminal at once, since that's what a new tab is nine times in ten, so nothing stands between the key and the prompt. The field is how a tab becomes anything else. ⌘L, or a click on a page's address, opens the field at the strip's trailing end, where a toolbar's search field opens on the Mac. It's a glass capsule 300 pt wide with the system's focus ring and `magnifyingglass` at its leading edge, and it takes an address, a folder or a command. Empty, it says so with the placeholder "Address, folder or command".

- Open Location, from ⌘L, the File menu or the palette, starts the field empty, over a page as over a terminal, and a terminal's cursor goes hollow. Return opens a tab beside the selected one: a page for an address, a terminal in that folder for a folder, and a terminal running it for a command. ⌥Return opens the same in a split. It never replaces what the tab shows, so the same keys always do the same thing.
- A click on a page's address opens the field holding that address, selected, and Return loads what's typed in that page, as Safari's address field does. New Web Tab opens [an empty web tab](#the-web-tab) at the end of the strip with the field open on it and empty, so what's typed loads there, as Safari's New Tab does. Split Right and Split Down on a page open the same empty page beside it instead, and so do Split Right (Web) and Split Down (Web) beside a terminal, in the File menu, a tab's menu and a split's. ⌥ on New Web Tab opens it to the right.
- A glass list hangs under the field and filters as you type: your favorites, then addresses this window's terminals printed, then recent pages and folders, the latest first. Folders complete as paths do in Go to Folder. With nothing typed it lists your favorites and the five pages and folders opened last. Up and Down move through it and the field completes inline. A row is 30 pt tall with its icon, its address or path at medium weight and, in [the palette's secondary text](#the-command-palette), a page's title or “New terminal here” beside a folder, and the selected row has [the palette's fill](#the-command-palette) in a 10 pt rounded rectangle.
- A favorite is a page or a folder you keep. Each row has a star at its trailing end, filled for a favorite and shown for the rest on the selected row or under the pointer. A click on the star keeps the row as a favorite or lets it go. A tab's menu does the same for its page or folder, with Add to Favorites or Remove from Favorites.
- Recents are the last 50 pages and folders opened in any window, kept across launches. A recent on the selected row or under the pointer shows `xmark` on its star's leading side, so the stars stay in one column, and a click forgets it. The rows below close up and the next recent comes in at the foot, so the next xmark lands under the pointer. Clear Recents, in New Tab's list, the File menu and the palette, forgets them all and keeps your favorites.
- Esc closes the field and gives the keyboard back. On a new web tab or web split that hasn't loaded anything, Esc closes it too, so empty pages don't pile up.

**New Tab's list.** New Tab's chevron, or a secondary click on New Tab, opens the same list without the field, for a tab that's one click away. It hangs 6 pt under New Tab with their leading edges together, 300 pt wide, and stays 8 pt inside the window. New Terminal Tab, with `plus` and ⌘T at its trailing end, and New Web Tab, with `globe`, come first. Under a hairline are your favorites and the five pages and folders opened last, drawn as the field's rows are, and under a second hairline is Clear Recents, with `clock.badge.xmark`, while there are recents to clear. It's the app's glass list and not a menu, because a menu's row can't hold the xmark that forgets a recent. The row under the pointer is the selected row, as in a menu. Up and Down move the selection, Return or a click opens the row in a tab beside the selected one, ⌥ opens it in a split, and Esc or a click anywhere else closes the list. It fades in over 0.12 s, as the field's does, and a terminal's cursor goes hollow while it's open.

![New Tab's list in Dark and Light, hanging under New Tab's chevron. New Terminal Tab and New Web Tab sit over two favorites with filled stars and five recents, and Clear Recents is the last row. In Dark the pointer is on a recent, which shows an xmark and an outlined star on the palette's fill. In Light the pointer is on a recent's xmark.](new-tab.png)

The field grows from beside the corner's capsule with Glide, or out of the page's controls when they're showing, and the list fades in 0.12 s. It takes 300 pt and leaves 8 pt of row before it. In a window that holds a page that's the room the row already keeps, so no tab moves. In a window of only terminals the tabs' capsule gives up what the field needs in the same Glide, its tabs narrowing and then scrolling as in a narrower window, with the selected tab kept in view, and takes it back as the field closes, which it does the way it came, going back into the trailing end in Glide as it fades out over 0.15 s. The field never covers a tab or New Tab, so the tab you're in stays in view while you type. With Reduce Motion the field fades in at full width, leaves at once, and the capsule changes width at once.

## Splits

![A tab split three ways in Dark and Light: Vim on the left, the page it edits at the top right and the dev server under the page. Vim's split is the clearer glass with a solid cursor, and the server's is nearer the opaque theme with a hollow cursor. The page's own color runs up under the strip beside Vim's canvas, and no handle shows.](splits.png)

Splits are panes of the same sheet. A hairline in the separator color divides them, 1 pt wide. Each split's canvas runs up under the strip, and a column's divider runs up with it to the window's top, as a Mac split view's divider runs up through the toolbar, passing under the capsule's glass where the capsule crosses it. The line stops 12 pt short of the window's edges and fades in over its next 24 pt, so it dissolves into the glass rather than ruling the window into a grid, and at the top it dissolves behind the strip. Where it meets another divider it runs on to it at full strength, so a T stays a T. Past its ends, where the line doesn't run, the canvases on either side meet as a single canvas does. Lit, dragged or snapped, the line keeps the same ends. The pointer takes a divider along its whole length below the strip, and the strip keeps it above, so the strip still drags the window. A right-click in a terminal or a page offers what its handle does after its own items, in three groups between separators. First Split Right and Split Down, then the same with the other kind, Split Right (Web) and Split Down (Web) in a terminal or Split Right (Terminal) and Split Down (Terminal) in a page. Then Maximize Split or Restore Split, shown but disabled in a tab of one split as it is in the menu bar, Float Split, disabled in a window's only split, and Mute Split or Unmute Split, which the handle leaves out. Last, Close Split, which in a tab of one split closes the tab. Each acts on the split clicked rather than the one with focus. Nothing else is drawn around a split: no border, no header, no gap. The selected tab shows the focused split's icon and title, and the strip's trailing end holds that split's controls when it's a page.

### Focus

The split that takes keys is marked two ways, neither of which dims its neighbors' text.

- **The glass.** The focused split is glass at 70%, and the others step back to 86%, nearer the opaque theme. Text keeps its inks, so in the worst case an unfocused split's default text still reads at 12.9:1 in Dark and 11.6:1 in Light, and a build stays easy to watch there.
- **The cursor.** The library already draws it solid and blinking where keys go and hollow elsewhere.

⌥⌘ and an arrow moves focus to the split in that direction, and a click focuses the split it lands in. The glass cross-fades in 0.15 s.

### The handle

![A tab of three splits in Dark and Light, with the dev server focused. In Dark the pointer has rested on the build's grip, which has grown in place into its handle, a small glass capsule at the split's top center, and the pointer is on Split Down with the system's tooltip naming it. In Light the pointer moves as an I-beam over the server's output, and the server's grip, a smaller capsule with an ellipsis, shows at its top center over the middle of its first row.](handle.png)

Every split has a handle, a capsule of glass with the split's five buttons, and dragging it [moves the split](#moving). It sits at the split's top center, where an iPad window keeps its controls, and waits there as a small grip until you ask for its buttons, since a program draws its tabs, meters and headers along its first row and a site keeps its navigation there. It's hidden at rest and shows while the pointer moves over its split, as the Mac's scroll bars show while you scroll, so you always find a split's buttons where you'd look and the canvas is one quiet sheet while you type. In a split you're not in, it stays while the pointer is there. In the focused split, and in a tab of one split, it goes once the pointer rests off it, so it's out of the way as you stop to read or type. Every split has one, in a tab of one split and on a maximized split too.

| Part | Looks like |
| --- | --- |
| The grip | Regular glass 40 × 18 pt, 5 pt below the split's top or the strip and centered on the split, with `ellipsis` at 11 pt bold in the label color at 70%. It covers about 5 columns in the middle of the first row. |
| The handle | Regular glass 28 pt tall, grown from the grip in place, so its top and center are the grip's |
| Its buttons | Split Right with `rectangle.split.2x1` and Split Down with `rectangle.split.1x2`, a hairline 14 pt tall, then Maximize Split with `arrow.up.left.and.arrow.down.right`, [Float Split](#floating) with `pip.enter` and Close Split with `xmark`. Each is 26 pt wide and as tall as the handle, its symbol at 11.5 pt, or 10.5 pt for the arrows and the xmark, in the label color at 85%. 1 pt of glass at each end centers each end's circle on the handle's end. |
| Its size | 145 pt wide, so while it shows it covers about 19 columns in the middle of the first row and the tops of the second's |
| A button under the pointer | A 22 pt circle of the label color at 16% in Dark and 9% in Light, and after a moment the system's tooltip with its name |
| In a tab of one split | It leaves out Maximize Split and is 119 pt wide, and Close Split closes the tab. A window's only split leaves out Float Split too and is 93 pt wide. |
| On a maximized split | Restore Split, with `arrow.down.right.and.arrow.up.left`, in Maximize Split's place |
| While Option is down | Split Right and Split Down wear the other kind's symbol as a badge at their bottom trailing corner, `globe` at 7.5 pt or `apple.terminal` at 7 pt, semibold, cut out of the glyph by a 1.5 pt ring |

| When | The grip |
| --- | --- |
| At rest, and while you type or scroll | Nothing shows. A keystroke or a scroll hides it until the pointer moves. |
| The pointer has been in the split below the strip for 0.1 s | It fades in over 0.1 s with ease in, so a pointer sweeping across splits on its way to a tab shows nothing |
| The pointer leaves the split, or rests 0.5 s in the focused split off the grip | It fades out over 0.15 s |
| A selection, a divider or the chip is dragged | It hides until the drag ends |

**It never appears under the pointer.** A pointer that comes right where the grip sits gets it only once it rests there 0.15 s, so a click that focuses a split near its grip always reaches the terminal or the page. The grip only watches the pointer, and a click, a selection or a scroll there goes to the terminal or the page unless it's on the grip's or the handle's own glass, where the pointer is the arrow. A pointer within a divider's reach is the divider's alone. The grip rides its canvas, so a new split's comes in with its divider.

**Its buttons act on its own split,** not the one with focus, as the right-click menu does. Split Right and Split Down open more of the split's kind, as they do from the menus and ⌘D: a terminal in its folder beside a terminal, and an empty page with the field open on it beside a page. A split never changes kind, since a terminal's shell or a page's history would go with it. A click acts, and a press that travels 4 pt [picks the split up](#moving) instead. On a maximized split, Split Right and Split Down restore the tab and split the split in one Settle.

**The grip grows as soon as you reach it.** The pointer on its glass, or a click on it, grows it in place into the handle, anchored at its top center: the glass changes size with Grow as the ellipsis cross-fades into the buttons in 0.12 s. The buttons wait for a fresh click, so a double click on the grip only grows it. As soon as the pointer leaves the handle's glass it shrinks back into the grip the same way, and from then on only the grip takes the pointer. So the buttons cover the split only while the pointer is on them, and a click meant for the program or the site never lands on Close Split. A press on the grip or the handle that travels 4 pt picks the split up.

**The other kind is a key or a hold away.** While Option is down, Split Right and Split Down open the other kind, a page beside a terminal or a terminal beside a page, and each wears that kind's badge. The split glyph and its direction stay as they were, so Right and Down never look alike. The badges come in with the system's Appear symbol effect as Option goes down and leave with Disappear as it comes up, and the buttons' tooltips and VoiceOver labels read Split Right (Web), Split Down (Terminal) and so on. Maximize, Restore and Close don't change. A press that holds still on Split Right or Split Down for 0.5 s, longer than any click, opens a menu under the button, only as wide as its titles, with both kinds, the split's own first: Terminal and Web, with `apple.terminal` and `globe` as in the menus. Letting go on one, or clicking it, splits that way, and Esc or a click elsewhere closes it with nothing split. The handle stays open while its menu is, and a press that travels 4 pt before the menu opens picks the split up as always.

![The handle's other kind up close. In Dark, Option is down, so Split Right and Split Down each wear a small globe at their bottom trailing corner, and the pointer on Split Right shows the tooltip Split Right (Web). In Light, a press held on Split Right has opened a menu under it with Terminal and Web, and the pointer is on Web.](handle-other-kind.png)

![The handle up close in four states, each under the strip. In a tab of one split in Dark it holds Split Right, Split Down, Float Split and Close Split, and the pointer on Split Right shows its tooltip. On a maximized split in Light the pointer is on Restore Split. With Reduce Transparency the grip in Dark and the handle in Light are the theme's opaque backing with an outline, as the corner's capsule above them is.](handle-states.png)

With Reduce Motion the grip fades as it always does, it cross-fades with the handle in place in 0.15 s rather than changing size, and Option's badges cross-fade in 0.12 s. VoiceOver offers Split Right, Split Down, the same with the other kind, Maximize Split or Restore Split, Float Split, Mute Split or Unmute Split, and Close Split as custom actions on every split, a page's included, whether its grip shows or not.

### Creating, resizing and closing

Split motions use one more spring, Settle, at 0.30 s with no bounce. A divider must never overshoot, because the text beside it would reflow twice.

**A moving divider is the edge of the canvas on each side of it.** Two canvases never overlap, which would double the glass and show one split's text through another's, and they never part, which would show the bare material.

| Moment | What moves | Reduce Motion |
| --- | --- | --- |
| **Split** with ⌘D or ⇧⌘D | The divider enters at the focused split's trailing or bottom edge and travels to the middle. Settle. The new split's terminal starts at its final size, so the divider uncovers a grid that never resizes. The old terminal reflows on every frame as it narrows, anchored at its top leading corner, and never scales. Focus moves to the new split. | The split appears at once, at its size |
| **Reach for a divider** | A divider takes the pointer within 9 pt of width and shows the resize pointer there. A 2 pt line in the label color at 40% fades in over the hairline in 0.1 s with ease in, so a pointer that only crosses it shows nothing, and fades out in 0.15 s. No divider lights while the chip is in hand. | The same |
| **Drag a divider** | The divider stays under the pointer on every frame, with no easing, and keeps its line until the drag ends. Both sides reflow each frame, as Thrush's live resize provides. | The same |
| **Step** with ⌃⌘ and an arrow | The focused split's divider on the side the arrow faces, or the far side where that edge is the tab's, moves one column or row of the focused terminal and repeats with the key. It follows at once, as under a drag, and the size badge shows. VoiceOver reads each divider as adjustable, with the size of the terminals beside it, and moves it a column or row of the split before it at a time. The items are in the Window menu after Focus Split. | The same |
| **Snap** | Within 8 pt of giving the splits on its two sides equal room, the divider holds there, a trackpad gives the alignment tick, and its line turns the accent color until the pointer pulls away. Holding ⌘ turns snapping off. | The same |
| **Where dividers meet** | The 15 pt square where a row's divider ends at a column's takes both. Both lines show, the pointer becomes four arrows, and a drag moves every divider that meets there along its own axis, each snapping on its own. A double click evens them all. | The same |
| **Size** | While a divider is dragged or stepped, or the window's edge is dragged, a glass badge in the middle of each terminal that's changing reads its size, such as 54 × 32, in SF Mono. It fades in over 0.1 s, and out over 0.25 s once the size has held for 0.6 s. Opening, closing and maximizing a split show no badge, and Settings can turn the badge off. | The same |
| **Even** | A double click on a divider evens every split along it. Settle. | They change at once |
| **Close** | The split's text fades in 0.1 s while its canvas stays, and its neighbors' dividers travel across it. Settle. Focus moves to the neighbor that took the most. | The split goes and its neighbors change at once |

A split is never narrower than 20 columns or shorter than 4 rows, counted below the strip, and a divider stops there.

![A tab of three splits. In Dark the pointer is on the divider beside Vim, which shows as a gray line 2 pt wide that runs up through the strip's empty row and dissolves short of the window's top and bottom. In Light the pointer is four arrows where the two dividers meet, and both show as gray lines, the row's dissolving short of the window's trailing edge.](dividers.png)

![A tab of three splits in Light with a divider held where the splits beside it are equal. The line is drawn in the accent color and passes under the tabs' capsule, and a glass badge in each of the three terminals reads its size.](arranging.png)

### Moving

A split moves by its handle and a tab by itself, and they move the same way. What's in hand is always the chip: the tab it would be in a strip, lifted onto its own glass as a dragged tab is. What shows beside the chip says what a drop there will do. Until the drop nothing else changes, so a hover moves no canvas and no terminal takes a new size.

![A tab of three splits in Dark and Light with the dev server's split in hand over Vim's trailing edge. A slab of glass in the tab's blue covers the trailing half of Vim's canvas, inset from its edges, with the split's icon and title at its center. The chip sits under the pointer, and the server's split is still in its place.](moving.png)

| Moment | What moves | Reduce Motion |
| --- | --- | --- |
| **Pick up** | A press on a grip or a handle focuses its split. After 4 pt of travel it grows into the chip, centered under the pointer. Lift. The split stays where it is, without its grip. In a tab of one split the grip lifts the tab, which tears out of its strip as a dragged tab does. A tab pulled out of its strip is the chip already. | The chip fades in |
| **Over an edge** | In the third of a canvas nearest one of its edges, a slab of glass shows what a drop will fill, half of that split or half of a stack of splits [at every level](#every-level), and a trackpad gives the alignment tick. It fades in over 0.12 s as it grows from 96% of its size. | It fades in at its size |
| **Between edges** | The slab glides to the next half or level, on the same canvas or another, changing size on the way, and a trackpad gives the alignment tick. Glide. | It cross-fades |
| **Over a strip** | The slab fades out in 0.12 s and the strip opens a gap as the chip comes near. Slide. | The gap opens at once |
| **Off every window** | The slab fades out in 0.12 s and a small window of glass grows under the chip, which sits in it as its tab. Lift. | The window fades in |
| **Anywhere else** | Over the middle of a canvas, or the split's own canvas, the slab fades out in 0.12 s and there's only the chip. | The same |
| **Drop** on an edge | Everything moves at once. The splits under the slab give up what it covers: a divider travels in from the edge and uncovers the split, which is already there at its final size. Where the split left, its neighbors' dividers travel across the empty canvas. Settle. The slab grows the last 6 pt to the split's edges as it fades out in 0.2 s, and the chip fades in 0.1 s. The split keeps the keyboard. | The splits change at once, and the slab and chip fade out |
| **Drop** on a strip | The chip settles into the gap as a tab. Slide. Where a split left, its neighbors' dividers travel across the empty canvas. Settle. | The tab fades into place, and the splits change at once |
| **Drop** off every window | The small window grows into a window where it was dropped, at the size the split had or the size of the window a tab left, 0.4 s with 0.10 bounce. Where a split left, its neighbors' dividers travel across the empty canvas. Settle. | The window fades in |
| **Cancel** with Esc, or a drop where there's only the chip | The chip flies back into the grip, which stays 1 s before its own rules take over. Settle. A tab flies back to its gap. Slide. | The chip fades out |

![Six moments of one move in Dark. The server's grip has grown into the chip under the pointer. A slab shows the trailing half of Vim's canvas. The slab has glided to the bottom half. A tenth of a second into the drop, the divider is partway across Vim, uncovering the server's text under a slab that's fading, and the build's divider is partway down the canvas the server left. The server sits between Vim and the build, which fills its column. Off the window, a small sheet of glass holds the chip at its top leading corner.](moving-steps.png)

**The slab** is the system's regular glass in the shape of what a drop will fill, below the strip and inset 6 pt, with a soft shadow. Its corners are 10 pt, the window's 16 pt less the inset, so a slab in a corner of the window follows it. The glass is washed with the split's tint as a selected tab is, and at its center are the split's icon at 20 pt and its title at 15 pt. A slab too narrow for its title shows the icon alone. The chip is glass above the slab, so the icon and title blur away where it covers them. The slab keeps its tint when it's opaque.

![The same hover in Dark and Light with Reduce Transparency. The slab and the chip are opaque with an outline, the slab keeps its blue, and nothing shows through either.](moving-reduce-transparency.png)

A level shows no slab when a drop there would leave the splits arranged as they are, or would leave any split narrower than 20 columns or shorter than 4 rows. A drop there cancels.

**The small window** is the canvas of the window it becomes, the theme's background over the window's glass as a focused split shows it, 240 by 150 pt with 12 pt corners, with the chip at its top leading corner where its first tab will be. So when it has grown, the window takes its place without a change of color. It shows only off every window, the one place a drop makes a window, and says so before the drop does. Inside a window a drop that misses an edge and a strip changes nothing, so a near miss never opens a window.

**What each terminal sees.** A hover resizes nothing. On the drop the moved split's terminal takes its final size once, and its grid holds still while the dividers uncover it. A split whose size changes reflows on every frame of its divider's travel, anchored at its top leading corner. A split that only changes place keeps its grid and travels with its dividers. No terminal is ever scaled, and the split's old place keeps an empty canvas until its neighbors have crossed it.

A tab of several splits moves as one. Its arrangement lands in the half the slab showed, and each of its terminals takes its final size once.

#### Every level

A split lands beside one split or beside a whole stack of them, at any depth of the arrangement, and the pointer's distance from the edge says which.

![Six moments in a tab that's a stack of three, the build over the dev server over a shell, with the shell in hand. In the inner part of the server's trailing third the slab covers the server's trailing half. Nearer the window's edge it covers the trailing half of the whole tab at full height, and it holds still with the pointer further up the edge, over the build. Landed, the shell fills the trailing half at full height beside the build over the server. In Light, a tab pulled from the strip over the server's leading edge, which is the divider beside Vim, shows a slab over the stack's leading half. The last frame colors the zones: blue for half of a split along every edge, purple for beside the stack in a straight band down each side of the window, and the middles clear.](moving-levels.png)

- **The levels.** Each edge of a split lies on a line, a divider or the tab's edge, and the same line can bound larger stacks on the split's side. Each stack whose stretch of the line is longer than the last one's is a level. A stack on the split's own axis shares its stretch, so it adds none. In a tab that's a stack of three, a split's trailing edge has two levels, the split and the whole stack. In a split beside a stack, the divider between them has two on the stack's side and one on the split's.
- **Where they are.** An edge's third holds all its levels in equal parts, the largest stack nearest the line, so in the stack of three the inner half of the trailing third takes half the split and the outer half puts it beside the whole stack. An edge with one level gives its whole third to half the split. At the narrowest split a part is about 31 pt deep with two levels and 21 pt with three.
- **Straight along the line.** A stack's part runs straight along its line rather than meeting the split's other edges at the corners, so it's unbroken past every split that shares the line. Running down the window's edge, the slab holds still from split to split.
- **What the slab shows.** It covers exactly what the drop fills, across every divider inside it. Half a split stops at that split's dividers, and a stack's runs its full length, so the slab alone tells the two apart.
- **What a drop takes.** Half of what it lands beside, which is what the slab covers. Beside the whole tab that's half the tab, and the splits that make room keep their shares among themselves. A double click on the new divider evens them.
- **Without the split in hand.** Levels and halves are measured on the tab as it will be once the split in hand has left. Beside the stack it came from, it takes half of what's left of that stack. When it's the only split on its side of a divider, the other side fills that room once it leaves, so the slab can run over the split's own place, which is where the drop will reach.

The middle of a canvas still means nothing, and the strip's gap stays above the strip. Between levels the slab glides with the alignment tick, and with Reduce Motion it cross-fades, as between edges.

### Maximizing

Maximize Split, ⇧⌘↩, fills the tab with the focused split. Its dividers travel to the tab's edges with Settle and cover the other splits, which keep their size underneath and so never reflow. What a divider has covered isn't drawn, so nothing shows through the maximized split's glass. Nothing cross-fades, because two sheets of glass passing through each other show as a darker band. A maximized split's handle offers Restore Split in Maximize Split's place, and a drag from it can land only in a strip or a window of its own, since the tab shows no other split. The tab shows `arrow.up.left.and.arrow.down.right` beside its title until Restore Split, the same key, brings the dividers back. A page opened maximized from [a local address](#the-strip) comes in as a new split does, its divider entering at the tab's trailing edge with the page behind it at its full size, and travels all the way across in one Settle. The terminal it covers keeps its size until the page has crossed it and then takes its half out of sight, so its text never reflows in view and ⇧⌘↩ uncovers it at its final size. A tab stays maximized when the workspace opens again, after a relaunch or an update. With Reduce Motion it changes at once.

### Floating

Float Split lifts one split out of its tab into a small sheet of the window's glass that stays over every tab, so a dev server, a build or an agent stays in sight while you work somewhere else. A window has one float at most.

![The float in Dark and Light. In Dark, Vim and a dev server share a tab, and an agent floats in the bottom trailing corner with a bell in its row, waiting to be allowed to push. In Light, Vim fills the tab and the site's localhost preview floats in the same corner, its row in the page's own color with its favicon and title.](float.png)

| Part | Is |
| --- | --- |
| The sheet | A piece of the window's own canvas: the same under-window material with the theme's background at 70% while it has the keyboard and 86% while it doesn't, as a split's, so its text keeps the contrast [Glass](#glass) measures whatever is under it. It has 8 pt corners, the window's 16 pt less its margin, the window's rim and the small window's shadow. |
| Where it sits | In one of the window's four corners, 8 pt inside the window's sides and bottom and 8 pt below the strip's glass. It opens in the bottom trailing corner. |
| Its size | 400 × 260 pt, about 48 columns by 12 rows at 13 pt. It's never more than half the window's width or half its height below the strip, since past that it covers the layout rather than floating over it, and never less than 20 columns by 4 rows, as a split, which wins in a short window. The two edges that face into the window and the corner between them resize it within those bounds as a window's do, with the size badge. The window keeps the size for its next float. |
| Its text | The split's own font size, since a smaller one makes a build hard to read at a glance. ⌘+ and ⌘− change it while the float has the keyboard, as in any split. |
| Its row | 28 pt across its top, a tab's height, with the grid starting under it as the window's starts under the strip. At its leading end is its tab as the strip would draw it, 12 pt in so the icon lines up with the text: the icon or a mark in its place, and the title, a selected tab's while the float has the keyboard and an unselected tab's while it doesn't, fading out before the grip. A page's row is the page's own color, and its title takes the appearance that color asks for, as the strip's capsules do over a page. Under a page the whole sheet is that color, so a page smaller than the sheet in flight shows no band of canvas. |
| Its marks | Progress, Failed, Bell and Finished, as its tab would show them, so a running build shows its ring and a waiting agent its bell. Activity shows only while it's tucked, since otherwise its output is in sight. |
| Its grip | At the row's center, 5 pt from its top, showing and growing by a split's rules, and hidden while the row drags the float. Its handle is Put Back with `pip.exit`, a hairline and Close Split, 67 pt wide. A press on the grip or the handle that travels 4 pt picks the split up as the chip. A press anywhere else on the row drags the float itself. |

**Floating a split.** Float Split, with `pip.enter`, is in every split's handle and right-click menu, the Window menu and the palette, and ⌥⌘F floats the focused split. A window's only split has nothing to float over, so there it's left out of the handle and disabled in the menus. A tab's only split takes its tab with it: the strip closes the gap with Slide and the tab beside it is selected, as when a tab closes, and Put Back opens the tab again where it was. A split that had the keyboard gives it to the neighbor that took the most room, so a float starts out being watched.

| Moment | What moves | Reduce Motion |
| --- | --- | --- |
| **Float** | The split's canvas lifts off the sheet and travels into its corner, shrinking as it goes, while its neighbors' dividers cross the place it left. Settle for both. Its terminal takes the float's size once, at the start, and its text rides at the sheet's top leading corner, clipped and never scaled, starting where the split showed it and moving down under the row as the row fades in. | It fades out of its place as the neighbors change at once, and fades in at the corner, in 0.15 s |
| **Drag** | A press on the row lifts it to 102% with a deeper shadow. Lift. It follows the pointer on every frame, cut off at the window's edge rather than leaving it. | The same, without the lift |
| **Throw** | On release it travels to the corner nearest where its speed would carry it, as picture in picture does. Slide. | It fades into the corner |
| **Tuck** | Dragged more than half its width past the window's leading or trailing edge, it becomes the sliver in hand: over 0.15 s the sliver's glass comes in, its row and text fading out before the chevron or mark fades in where the sliver shows it, and a trackpad gives the generic tick, as when a tab tears off. Dragged back within half its width, it changes back, the mark going first. Released or thrown past half its width, it slides off that side until 24 pt shows, arriving as the sliver. Slide. | The same in hand, and released or thrown it fades into the sliver |
| **Show** | A click on the sliver, or a drag out of it, brings it back to its corner, changing back as Tuck does. Slide. | It fades in |
| **Resize** | Its inner edges follow the pointer on every frame, and its terminal reflows as a split's does beside a divider | The same |
| **Put Back** into the selected tab | It flies from its corner into its place as the dividers there open it onto an empty canvas. Its row goes at once, and its text flies from where the float showed it. Settle. | It fades out, and the splits change at once |
| **Put Back** into another tab | It becomes the chip and settles into its tab in the strip, as a dropped chip does. Slide. | It fades out |
| **Close** | Its text fades in 0.1 s and the sheet fades out in 0.15 s | The same |

![Six moments in Dark. Resting on the build's grip has grown its handle, and the pointer is on Float Split. A tenth of a second in, the build's sheet is partway to the bottom trailing corner and the server's divider is partway up the column the build left. The build floats in the corner with its progress ring in its row, over Vim and the server, and the pointer over it shows its grip. Dragged by its row, it's lifted on a deeper shadow on its way up. In the top trailing corner its grip has grown into its handle, and the pointer is on Put Back. Floating the build while an agent floats sends the agent back as the chip toward its tab in the strip.](float-steps.png)

**Corners and tucking.** A float always rests in a corner, and the throw picks which. Tucking is for when you want the whole window back without losing the float. **The sliver** is the 24 pt that stays at the window's edge, the float's full height in the strip's regular glass. At its middle is `chevron.compact.left` pointing back into the window, or `chevron.compact.right` on the leading edge, at 13 pt medium in the label color at 70%, as the grip's ellipsis is. Any mark its tab would show takes the chevron's place, the first that applies as in the strip, so a tucked build shows its ring, a tucked agent its bell and a tucked server its Activity dot. It never shows the tab's icon, since a terminal's chevron on the trailing edge would point the wrong way. Resting on it shows its tab's [title card](#the-strip) beside it, 6 pt from the sliver and level with its middle, sliding 4 pt out of the sliver as it fades in. The float keeps its corner while tucked, so it comes back where it was. A tucked float can't take the keyboard, and tucking one that has it gives the keyboard back to the layout.

![The agent tucked off the window's trailing edge, a sliver of glass with its bell, in Dark and Light. In Light the pointer rests on the sliver, and the title card beside it reads codex over ~/Desktop/mutation.](float-tucked.png)

**The keyboard.** A click in the float gives it the keyboard, and a click in any split gives it back, as between splits, with the glass and the cursor showing which has it. ⌥⌘ and an arrow move it too. The float sits past the layout's edges on its corner's two sides, so from a split along those edges the arrow toward the float reaches it, and any ⌥⌘ arrow from the float goes back to the split that had the keyboard. Esc and every other key go to the program, since Vim and agents need them, and the float takes no key a program would get.

**Putting it back.** Put Back, in its handle, its right-click menu, the Window menu and the palette, or ⌥⌘F while it has the keyboard, returns the split to where it came from without changing tabs: beside the split it left, on the same side, at the share it had. When that split has gone, it goes beside the one that took its place, and when its tab has closed, it becomes a tab of its own after the selected one. A drag from its grip puts it anywhere else a split can go, a split's edge, a strip or a window of its own, as [moving](#moving) shows. While any chip is in hand the float fades to 25%, so the slabs under it show, and it takes no drop. ⌘W while it has the keyboard, or Close Split, closes it, with [the close sheet](#closing-a-running-program) when a program is running.

**One per window.** Floating a split while another floats puts the first back as the second flies out, in the same Settle, and the second takes the corner and size the window keeps.

**Pages float too,** such as a localhost preview over Vim. A floated page keeps its zoom and history, and while it has the keyboard the strip's trailing end holds its controls, as it does for a focused page.

**The edges.**

- **Full screen** keeps the same corners, under the strip.
- **A small window.** As the window shrinks, the float keeps its size until it reaches half the window's width or height below the strip, then shrinks with it, down to 20 columns by 4 rows. As the window grows again, the float grows back toward the size it was given.
- **The last tab.** A window always has a tab, so when its last one closes or moves away, the float becomes the window's tab, and flies into it as Put Back does. Merge All Windows brings each float along as a tab.
- **The quick terminal** hangs over every app, the window's float included, and never floats, since it's one terminal with no tab to float from.
- **Reduce Transparency** draws the float as the opaque theme with the outline for its rim, and its grip, handle and sliver as the opaque backing with its outline.
- **VoiceOver** reads the float as a group named Float and its title, after the tab's splits, with Put Back, Close Split, the three other corners and Tuck Away as custom actions. The sliver is a button named Show and the float's title.
- **The workspace** saves a float with its window, its corner, size and tuck included.

![The agent's float with Reduce Transparency in Dark and Light. The sheet is the opaque theme with an outline, and its grip in Dark and its handle in Light are the opaque backing with an outline.](float-reduce-transparency.png)

## Commands

A shell that marks its prompts gives the app each command as one thing: its prompt, what was typed and what it printed. The app uses that to jump between commands, to select one's output and to show which failed. All of it is quiet. A terminal where nothing failed and the pointer is elsewhere looks exactly as it does without the marks.

**The command bar** and a failed command's dot are the only things drawn, both in the middle of the grid's leading padding. The bar is 3 pt wide with round ends, and runs beside a command from 2 pt inside the top of its prompt's first row to 2 pt inside the bottom of its last row of output. The dot is 5 pt across in the theme's red, at the middle of the prompt's first row. A dot reads as a status, as a tab's Failed mark does, where a line beside a prompt would read as a caret. Neither takes a cell or moves text.

| When | What shows |
| --- | --- |
| At rest | Nothing |
| The command failed | Its dot, for as long as the row lasts, in history and after a resume too |
| The pointer is in the padding beside a finished command | The whole bar in the label color at 22%, and the pointer is the arrow. It fades in over 0.1 s and out over 0.15 s. |
| ⌘↑ or ⌘↓ landed on the command | The whole bar in the accent color for 1 s, which then fades over 0.25 s |

A failed command's dot is the head of its bar. The dot stays red, and the bar starts at the dot's middle, so nothing shows above it.

![Four small windows. In Dark, a failed test run with a red dot beside its prompt, and then the pointer in the padding beside it, with the command's bar showing in gray from the dot down. In Light, the next command's three rows of output selected after a click, and then a command scrolled to the top row with its bar in the accent color and Latest at the bottom.](commands.png)

**Failed** means the command ended with a status other than 0. A command you stopped with ⌃C, which ends with 130, isn't marked, and neither is a prompt you abandoned, which has no status. The same rule sets a tab's [Failed mark](#the-strip).

**Jumping.** ⌘↑ scrolls to the nearest prompt above the top row and ⌘↓ to the nearest below it, and the prompt lands on the top row, below the strip. It's the animated scroll Latest makes, and a jump with Reduce Motion. Past the last prompt, ⌘↓ goes to the latest. The bar shows the whole command the press landed on in the accent color, and a press during the scroll goes on from where the scroll was headed.

**Selecting output.** A click on a finished command's bar selects its output: every row after the command line through the last row before the next prompt, rows outside the view included, in the selection's colors. ⌘C copies it. The bar runs the height of the command, so the click works beside any row of it, with the prompt scrolled far out of view. A press that drags selects text as it always does. Select Output in the Edit menu, ⇧⌘A, selects the output of the command at the top of the view, or of the last finished command when the view is at the latest. A right-click in a finished command offers Select Output and Copy Output above Copy.

A command that's still running has no bar to click, and one that printed nothing selects nothing. When ⌘↓ lands on the running command, its bar runs through the cursor's row. A full-screen program has no prompts, so the keys and the padding do nothing there, and the same goes for a shell that sends no marks.

**Moving the cursor.** A plain click, or a tap on the iPhone, in the line you're typing at a zsh prompt moves the cursor there. The shell marks where its prompt ends, and the click sends the left or right arrows that walk the cursor to the character under it, one press for each character, as the program's cursor keys mode says. A click on the right half of a wide character lands on it, and a click past the end of what's typed lands at the end. It works across a line that wraps, and the same in the browser. A press that drags selects as it always does, and a click with a modifier, in a program that reports the mouse or in a terminal another client has taken back does what it does anywhere else. bash and fish don't mark where their prompts end, so a click at their prompts doesn't move the cursor.

## Notifications

A terminal asks for attention three ways: its program rings the bell, its program posts a notification with OSC 9 or OSC 777, or a command that ran for 10 s or more ends. A command that fails sooner asks more quietly, with its tab's mark alone. What the app does depends only on whether the split is in front of you, which means its tab is selected, or it's its window's float and isn't tucked, no maximized split covers it, its window is key and Mutation is the active app. A split [muted](#the-strip) with Mute Tab or Mute Split does none of it, in front of you or not.

| What happened | In front of you | Anywhere else |
| --- | --- | --- |
| **The bell** | The system's alert sound, at most once a second | The tab's Bell mark. With Mutation active, the alert sound as well. With another app active, a notification. |
| **A program's notification** | Nothing | The tab's Bell mark and a notification |
| **A long command ended** | Nothing | The tab's Finished or Failed mark and a notification |
| **A shorter command failed** | Nothing | The tab's Failed mark, with no notification |

A command fails as [Commands](#commands) says: it ends with a status other than 0, and the 130 of a command stopped with ⌃C isn't a failure.

The alert sound is `NSSound.beep()`, so it's the sound and volume the Mac is set to, and it flashes the screen for people who've asked for that. A notification is the system's too, so its banner, its sound and Focus are set where every app's are.

| Notification | Title | Body |
| --- | --- | --- |
| The bell | The split's title, as its tab would show it | "Bell" |
| A program's | The program's title, with the split's title as the subtitle. When the program gives none, the split's title. | The program's text |
| A long command | The title the split had while the command ran, such as "swift" | "Finished in 2 min 14 s", or "Failed with exit status 1 after 2 min 14 s" |

A tab a person has given a title lends it to every notification from its splits, in place of the split's title.

**A click** on a notification brings its window forward, selects its tab and gives its split the keyboard, restoring a maximized split that covers it.

**Nothing lingers.** A split's notifications stack together in Notification Center, and a newer one of the same kind replaces the last. When the split comes in front of you, its notifications leave Notification Center as its tab's mark goes. The Dock icon's badge counts the tabs showing a Bell, Finished or Failed mark.

The app asks to send notifications the first time it has one to send, never at launch. Without permission the marks, the badge and the alert sound still work.

## Closing a running program

A tab, split or window whose terminals are all at their prompts closes at once. One that's running something else asks first, in the system's alert as a sheet on its window.

| Part | Says |
| --- | --- |
| Title | What would close, as `Close "vim"?` for a tab or split, "Close this window?" or "Close 4 tabs?" |
| Text | What would end, by name up to three: "vim is still running.", or "vim, npm and 2 other programs are still running." Then: "They keep running for 30 seconds, and ⇧⌘T brings them back until then.", or "It keeps running" and "brings it back" for one. |
| Buttons | Close, which Return presses, and Cancel, which Esc presses |
| Checkbox | The alert's own, "Don't ask again". Settings turns it back on with "Ask before closing a running program". |

![A tab of three splits in Dark and Light under the system's alert. The window is dimmed, and the alert shows the title Close "vite"?, the two programs still running and how long they keep running, a "Don't ask again" checkbox, Cancel, and Close in the accent color at the trailing end.](closing.png)

Close is the default and isn't drawn as destructive, because for 30 s it can be undone. Quit never asks, since every terminal outlives the app. Quit and Close All Terminals does, in an alert that counts the programs it would end, with Close All drawn as destructive and Cancel as the default, because nothing brings those back.

A terminal closes on its own when its program ends, however it ends, as ⌘W would close it: its split with the Close motion, its tab with its last split and its window with its last tab. Nothing is left for ⇧⌘T to bring back. A terminal that has only lost its connection stays open.

## The quick terminal

The quick terminal is one terminal that's a keystroke away from any app. It's a sheet of the same glass as a window, with no strip and no window buttons, that hangs under the menu bar of the screen you're typing on.

| Part | Is |
| --- | --- |
| The sheet | 8 pt inside the screen's sides and 6 pt under the menu bar, with the window's 16 pt corners, its shadow and its canvas. It floats over every app and every full-screen space. |
| Its height | 45% of the screen's at first. Its bottom edge drags to resize it, and it keeps the height per screen. |
| The hotkey | None until Settings records one, since any default would take a key from another app. Its row's tooltip in Settings says ⌃\` is the usual choice. It works from any app. The app in front stays in front, and has the keyboard back when the sheet leaves. |
| The menu bar item | Mutation's mark as a template image. A click summons the sheet, as Quick Terminal in the palette does, and a Control-click or right-click offers Settings and Quit. Settings can hide it. |
| The terminal | Starts in the home folder the first time and keeps running while the sheet is away, as any of the app's terminals does. When its program ends, the sheet leaves and a new one starts behind it, so a summon never finds it empty. |

| Moment | What moves | Reduce Motion |
| --- | --- | --- |
| **Summon** with the hotkey, the item or the palette | The sheet slides down from under the menu bar by its own height as it fades in. Settle. Its text is already there, and it takes the keyboard in the first frame, so typing never waits for the motion. | It fades in over 0.15 s |
| **Dismiss** with the hotkey, the item, ⌘W or a click in another window | It slides back up and fades in 0.2 s, and the app that had the keyboard has it again | It fades out |

![The top of a screen in Dark and Light with a browser in front. The quick terminal hangs under the menu bar across the screen's width, a sheet of the window's glass with one terminal and no strip, and Mutation's item sits among the menu bar's own.](quick-terminal.png)

## The command palette

⇧⌘P, or the button at the strip's trailing corner, opens a panel of regular glass over the window that runs every action, goes to any open tab and opens a favorite or recent folder. Its actions are the menu bar's commands, each with its symbol and the shortcut its menu shows, so a command added to a menu is in the palette too.

| Part | Size |
| --- | --- |
| The panel | 600 pt wide, or the window's width less 48 pt, centered, its top 96 pt below the window's. 14 pt corners and a soft shadow. |
| The field | 48 pt tall, with `magnifyingglass` and 17 pt text. The placeholder reads "Actions, tabs and folders". |
| A row | 32 pt tall, with a 16 pt icon, a 13 pt title and a trailing detail in the secondary text. A symbol draws at 13 pt and medium weight in the secondary label color, so it holds its own beside the title. The detail is an action's shortcut, a tab's window when there are several, or a folder's path. An action that's a toggle, such as Secure Keyboard Entry, shows `checkmark` at 13 pt and medium weight in its shortcut's place while it's on, as its menu does. A tab's icon is the one its tab shows, in its tint with its mark. |
| The list | Up to 9 rows under a hairline, then it scrolls. Tabs, Actions, Settings and Folders each sit under a header 28 pt tall, in 11 pt semibold in the secondary text. |
| The secondary text | The headers, a row's detail and “No matches” are the label color at 72% in Dark and 85% in Light, since the secondary label color reads under 4.5:1 on glass, and a list's frosting draws the label color lighter in Light. On a fill, the selected row's or the hotkey's field, they're the whole label color. Every glass list's secondary text is drawn this way, and a symbol keeps the secondary label color, since the title beside it names it. |
| The selected row | A fill of the label color at 14% in Dark and 10% in Light, in a 7 pt rounded rectangle inset 6 pt from the panel's edges. The row's title and icon keep their colors, so a tab's tint and mark still read on it. It starts on the first row. |

![The palette over a tab of three splits. In Dark nothing is typed, so it lists the other tabs, each with its tab's icon, and then actions with their shortcuts, with a quiet fill behind the first row. In Light "sp" is typed, and it lists three actions and two folders with their paths, with the matched letters in bold. The first tab shows the Finished mark in the strip and in its row, and the palette's button holds its fill.](palette.png)

With nothing typed it lists the other open tabs, most recently used first, then the actions used last, so ⇧⌘P and Return go back to the tab you were last in, the way ⌘Tab goes back to an app. Typing matches letters in order, and a match at the start of a word ranks above one inside it. The letters a row matched draw bold. When nothing matches, the list is one centered row that reads "No matches" in the secondary text, and Return does nothing. ↑ and ↓ move the selection, Return acts and Esc, ⇧⌘P or a click outside closes. A click on a row acts on it, and the pointer alone never moves the selection. Return on a tab selects it, in any window. On a folder it opens a tab there, and with ⌥ a split. On an action it runs it on the focused split.

The panel grows from 96% as it fades in over 0.12 s and fades out in 0.1 s, and only fades with Reduce Motion. The list changes at once as you type, with no motion. With Increase Contrast the selected row's fill is deeper and has a 1 pt outline, so the selection never rests on a faint fill alone.

**Settings are in the palette too.** Typing finds each of [Settings](#settings)' rows under its own header, drawn as an action's row with the setting's value where a shortcut would be. With nothing typed none of them list. Return on a choice turns the palette into that choice's list, as Theme always has: the selection starts on the one in use, ↑ and ↓ preview it on the terminals, Return keeps it, and Esc puts back the one you had. Return or a click flips a switch and leaves the palette open, since the next one may want flipping too. Font Size steps with its two buttons, and with − and + while its row is selected, which then don't type into the field. The hotkey records in its row. Theme in the View menu is the Theme setting, so the palette lists it once, with its value. Settings itself, with ⌘, beside it, is an action that opens the list under the gear.

![The palette finding a setting. In Dark “font” is typed, and Font and Font Size list under a Settings header with their values, with Font selected. In Light the palette is the list of fonts, each in its own face with a sample, SF Mono has the checkmark, Menlo is selected, and the terminals are drawn in Menlo. The palette's half of the corner's capsule holds its fill.](palette-settings.png)

**Every list selects the same way.** The list of themes, Settings and the location field's list use this fill too. The system's accent would be the loudest thing in the window and would say only "selected", and it would turn a tab's tint, a mark and a theme's hues white on the one row you're about to choose.

## Themes

Thrush's own light and dark themes follow the system, and they're what a new install shows. The gallery holds the others, and it's the palette: Theme in the View menu, or Theme found in the palette, turns the palette into the list of themes. [Settings](#settings) lists the same rows on Theme's page.

| Part | Is |
| --- | --- |
| The field | The palette's, with the placeholder "Theme" |
| A row | The palette's 32 pt row, with a 16 pt swatch of the theme's background, its name, and six 8 pt dots in its red, yellow, green, cyan, blue and magenta. It ends in a 16 pt slot with `checkmark` on the theme in use. |
| A theme with a light and a dark | Follows the system as Thrush's does. Its swatch is cut corner to corner, light above and dark below. |
| A theme with one appearance | Gives its windows that appearance while it's in use, whatever the system's is, so the strip's glass, a sheet and a page all match the canvas |
| The list | Thrush first, then the themes with both appearances, then the rest, each group by name. The selection starts on the theme in use, so opening the list changes nothing. |

![The palette as the list of themes over a tab of three splits, in Dark and Light. Each row has a swatch cut corner to corner, the theme's name and six dots of its hues, and Dracula's swatch is one dark square. Gruvbox is selected behind a quiet fill that leaves its hues their colors, and the terminals behind are already drawn in it. Thrush, the theme in use, has the checkmark.](themes.png)

**The preview is your own terminals.** As ↑ and ↓ move the selection, or typing narrows the list to its first match, every terminal in every window redraws in the selected theme in the same frame, and each tab takes its tint from that theme's hues. No thumbnail shows a theme as well as the build you were just reading. Return keeps the theme. Esc, ⇧⌘P or a click outside puts back the one you had.

Every theme draws over the glass as Thrush's do, with its background at the same 70%, and its colors are its own. [The glass's rule](#glass) holds each one as it loads, so glass costs no theme its contrast: an ink the worst desktop would leave short is deepened just enough to keep what its theme gave it. With Reduce Transparency or Increase Contrast the theme is opaque and every ink is the original.

## Pasting

A paste goes straight to a program that has turned bracketed paste on, since it then knows the text was pasted and holds it for you, as zsh and fish do at their prompts. Without that, every line of a paste arrives as if you'd typed it and pressed Return. So a paste of several lines, or of text that ends with a new line, asks first, in the system's alert as a sheet on its window. Dropped text asks the same way.

| Part | Says |
| --- | --- |
| Title | "Paste 12 lines into bash?", naming the program that would take them, as the close sheet names what's running. For one line that ends with a new line, "Paste into bash and press Return?" |
| Text | "bash takes each line as if you'd typed it and pressed Return." |
| The paste | Under the text, in the terminal's font at 12 pt, in a box that scrolls and is exactly 8 lines tall with its insets, so no part of a ninth line shows. Lines don't wrap. A character that wouldn't show, such as an escape, is drawn as its control picture, such as ␛, so nothing in a paste is hidden. |
| Buttons | Paste and Cancel. Cancel is the default, which Return and Esc press, because a Return typed out of habit after ⌘V mustn't run anything. ⌘V again presses Paste. |
| Checkbox | The alert's own, "Don't ask again". Settings turns it back on with "Ask before pasting several lines". |

![A terminal at a bash prompt in Dark and Light under the system's alert. The window is dimmed, and the alert shows the title Paste 12 lines into bash?, what bash would do with them, the paste's first eight lines in a box in the terminal's font with each escape drawn as a small ESC, a "Don't ask again" checkbox, Paste, and Cancel in the accent color at the trailing end.](pasting.png)

## Updates

An update never interrupts. The app looks at Mutation's releases when it opens and once a day, downloads a newer one in the background and installs it when the app quits, so the next launch is the new version. Nothing asks, and no window or panel opens until you ask for one.

The terminals move to the new version too. As the new version opens, before any window shows, the server that kept them running runs the new version in its own place, in a moment and as the same process, and every terminal comes back with its program running and its screen as it was. So a fix in the server reaches the terminals that were already open, and no terminal says it's reconnecting.

| When | What shows |
| --- | --- |
| An update is ready | Check for Updates in the Mutation menu becomes Restart to Update…, and the palette lists it. One notification, the system's, says "Mutation 0.14 is ready" and "It installs when you quit, and every terminal keeps running.", with a Restart button. It's sent once for a version. |
| A click on the notification, Restart to Update… or its row in the palette | The update's release notes open over the front window, with Later and Restart |
| Check for Updates | A newer release's notes open at once, as above, while it downloads in the background, and it sends no notification. Otherwise the system's alert says "Mutation is up to date", with the version, or why it couldn't look. |
| Restart, in the notes or on the notification | The app quits and opens again as the new version, with every window, tab and split where it was and every terminal still running. It never asks about running programs, as Quit doesn't. Before the update has downloaded, the system's small spinner takes Restart's title until it has, then it restarts. |
| What's New, in the Help menu | The running version's release notes, with Done |

**The release notes are a page you read, so they're a panel of the palette's glass.** The close and paste sheets are the system's alert because each asks a question before something happens, and an alert's narrow column holds a sentence or two. Notes are headings, bullets and code, and they read best at a page's width.

| Part | Is |
| --- | --- |
| The panel | 520 pt wide, or the window's width less 48 pt, centered, its top 96 pt below the window's, with the palette's glass, 14 pt corners and shadow. It grows with the notes to the window's height less 144 pt. |
| The header | Mutation's icon at 48 pt, then the title in 17 pt semibold over a line of 13 pt in the secondary label color, inset 24 pt. An update's says "Mutation 0.14 is ready" and "It installs when you quit, and every terminal keeps running." What's New's says "What's new in Mutation 0.14" and the day it was released, as "Released December 7". |
| The notes | The release's Markdown, inset 24 pt, so a line holds about 75 characters. They're 13 pt in the label color, as written. A Markdown heading such as New Features or Bug Fixes, or a paragraph that's all bold, is 13 pt semibold. Bullets hang from a dot in the secondary label color. Bold is semibold, inline code is the terminal's font at 12 pt on a fill of the label color at 8%, and a link is the accent color. Images, tables and HTML show only their text. |
| Spacing | 14 pt after a list, 10 pt between paragraphs, 8 pt before a list and 6 pt between its bullets |
| Scrolling | Notes longer than the room scroll between the header and the buttons, which stay. They pass under the system's soft scroll edge at both, and the overlay scroller shows as the panel opens. The arrow keys, Space and Page Up and Down scroll them. |
| The buttons | The system's glass buttons at the trailing end, 28 pt tall. An update has Later and Restart, and Restart is the default in the accent color, since restarting loses nothing. What's New has Done alone. |

![Release notes over a tab of three splits. In Dark, an update: Mutation's icon beside "Mutation 0.14 is ready" and that it installs when you quit, a New Features list and a Bug Fixes list with inline code, and Later beside Restart in the accent color. In Light, What's New for the same version, released December 7, with a link in the accent color and notes longer than the panel fading under its bottom edge beside the scroller, over Done.](release-notes.png)

Return presses the default button. Esc, ⌘W and a click outside the panel close it as Later or Done do. A click on a link closes the panel and opens the link in a web tab beside the selected one. The panel grows from 96% as it fades in over 0.12 s and fades out in 0.1 s, as the palette does, and only fades with Reduce Motion. With no window open, it's a window of its own of the same glass, centered on the screen.

What's New opens the panel at once, with the system's small spinner in the notes' place until they arrive from GitHub. When GitHub can't be reached, that place says "The notes couldn't load." in the secondary label color, with a link to the release's page.

**VoiceOver** reads the panel as a dialog named by its title. It reads the header, then the notes in order with their headings and links in the rotor, then the buttons.

**The new version never shows its notes on its own.** You read them, or chose not to, before you restarted, and a panel at launch would stand between you and the terminals you came back to. What's New is there when you want them.

## The icon

**The icon is the wood thrush of Mutation's mark, in Liquid Glass.** Three wings fan out behind it in russet, copper and gold, a mutation of thrushes in flight, and the prompt's white chevron sits on the front wing. The body is gold, with a cream breast, dark spots and an eye ring.

![Mutation's icon in each of macOS's looks, at 400, 128 and 32 pt. In Default and Dark the thrush is in its own colors on forest green, darker in Dark. In Clear Light and Clear Dark it's frosted glass, and in Tinted Light and Tinted Dark it takes the tint, its three wings still separate panes.](icon.png)

| Part | How it's made |
| --- | --- |
| The layers | Four groups of glass, back to front: the back wing, the middle wing, the body and the front wing. Each wing is a whole wing, so macOS lights its edge and casts its shadow on the one behind. The body's group holds the tail, the body, the breast, the spots, the beak and the eye, lit as one piece. The chevron is a layer of the front wing's group with its own lit edge. |
| The ground | Forest green, `#21503F` to `#0E2A22` from top to bottom, and `#173A2E` to `#07140F` in Dark. It's the understory a wood thrush sings from, the complement of the bird's golds, and dark, as a terminal is. |
| The colors | The mark's, with the tail and the beak a lighter brown, `#7C6652` and `#8A7460`, so they hold against the green |
| Small sizes | At 32 pt the spots read as speckle and the chevron still shows. At 16 pt it's a gold and cream bird on green. |

`Bundle/Mutation.icon` holds the groups in `icon.json` and each layer as an SVG on Icon Composer's 1024 pt canvas, and the build compiles it with `actool`. The board is drawn by Icon Composer's own renderer.

## Finder and the Dock

| From | What happens |
| --- | --- |
| New Mutation Tab Here, in Finder's Services menu for a folder or a file | A tab opens in the folder, or in the file's folder, in the window used last, and Mutation comes forward. With no window open, one opens. |
| Folders dropped on the Dock icon | The same, with a tab for each and the last one selected. Nothing dropped is ever run. |
| The Dock icon's menu | New Window and New Tab, then the favorites and recents New Tab's list shows |

The tab arrives as any new tab does, at the end of the capsule. The Dock icon's badge is [the count of marked tabs](#notifications).

## The CLI

Every shell in Mutation has `mutation`, the app's CLI, so a script or an agent in one split can find the others, run a command in one and get back what it printed, see what one shows and type into it, or open a terminal or a page beside itself. It's made for programs, so it prints plain text, never asks anything, and says on stderr why it refused.

| Command | What it does |
| --- | --- |
| `mutation list` | One row per split, in window and tab order and then the quick terminal's: its ID, its tab's title, its folder or page, the program it's running or `-` at a prompt, and its title. `*` marks the split it ran in. |
| `mutation split` | Opens a terminal in a split beside the split it ran in, as ⌘D does there, in that split's folder and at its font size, or from anywhere else beside the focused split of the window used last. It prints the new split's ID once its shell is at a prompt, so `run` can use it right away. |
| `mutation run <split> <command>` | Types the command and Return at the split's prompt, waits for it to end, prints what it printed and exits with its status |
| `mutation wait <split>` | The same for the command running there now, or the last command's result when none is |
| `mutation read <split>` | Prints what the split shows now, a line for each row down to the last that holds text: a program's screen such as Vim's, or the shell's with what's typed at its prompt. It leaves out the history above and wherever you've scrolled. |
| `mutation send <split> <text>` | Types the text and returns at once. Nothing presses Return unless the text holds one. |
| `mutation open <url>` | Opens an http or https page in a web split beside the split it ran in, or in a tab as a link would from anywhere else |

A split goes by its ID, or by any start of it that no other split's ID shares, in upper or lower case, so the 8 characters `list` shows are enough.

**What it refuses.** `run` types only at a prompt it can see. It refuses a split that's running something, and names the program. It refuses one whose shell hasn't marked a command yet, or that hasn't shown since Mutation started, and says `mutation send` types into it anyway. zsh, bash 4.4 and later, and fish 4 once it has run a command mark their commands. `wait` refuses a split with no commands for the same reasons, `read` refuses one that hasn't shown since Mutation started, which has no screen yet, and every command that names a split refuses a web split. `run` can't see text already on the prompt's line and types after it, so send ⌃U, `$'\x15'`, first if something might be there. `split` waits up to 10 s for the new shell's first prompt, as long as the CLI waits for the app to open, though zsh is there in a fifth of a second. A shell that hasn't marked one by then, as fish hasn't before its first command and bash 3.2 never does, keeps its split, and `split` still prints the ID, says why `run` can't use it yet and exits 125. A shell that ends first takes its split with it, and `split` says so.

**Its exit status** is the command's for `run` and `wait`, as the shell reports it when the command ends, so a command that erases what it printed, as `clear` does, prints nothing and still gives its status. Its own is 125, as `timeout` exits when it fails itself, for a refusal, a command that ended without a status or an app that didn't answer. Nothing but `split` times out. Stopping `run` or `wait`, as an agent's own timeout does, leaves the command running, and `read` shows how far it's got.

**How it reaches the app.** The CLI is Mutation's own executable, reached through a link at `Contents/Resources/bin/mutation`. The server puts that folder last on each shell's PATH, so a `mutation` installed anywhere else comes first, and gives each shell its split's ID in `MUTATION_SPLIT`. The CLI sends its arguments to the app as a line of JSON over a Unix socket in the app's folder in Application Support, which only you can open, and prints the reply. It holds the connection open until the reply, so when it's stopped, the app stops answering rather than keep the connection until the command it waited for ends. When the app isn't running, as when you quit it and its terminals kept running, the CLI opens it in the background, without bringing it forward, and waits up to 10 s for it. A split's client connects a moment after the app opens, so a request gives it up to a second.

## Tools

Every shell has the team's command line tools, [`tern`](https://github.com/lostintangent/tern), [`toy`](https://github.com/lostintangent/toy-box-cli) and [`toy-box`](https://github.com/lostintangent/toy-box), before they're installed. Each name is a stand-in, a link to the app's executable beside `mutation`, so a copy installed anywhere earlier on PATH comes first.

The first time one runs, it says on stderr that Mutation is installing it from its GitHub repository, runs that repository's `scripts/install.sh` once, with nothing on stdin and its output on stderr, and then runs the tool with the same arguments. Nothing asks first, since running the tool is asking for it. `tern`'s and `toy`'s scripts install into `~/.local/bin`, which the server puts on each shell's PATH just before Mutation's folder. `toy-box`'s installs it with npm, into the folder of npm's global commands. With Homebrew's Node or nvm's, that's the folder npm itself is in, so the tool is on PATH wherever npm is. Without npm on PATH, or when that folder needs sudo, as the Node installer's `/usr/local` does, the script says so and installs nothing, and `npm config set prefix ~/.local` puts npm's global commands in `~/.local/bin`. Once a tool is installed, the shell finds it itself. A shell that remembers the stand-in's path from before the install reaches the tool through it, without installing it again.

The stand-in downloads the whole script before it runs it, so a failed download never runs half of one. When the download or the script fails, or the script ends without the tool on PATH, it says so and exits with that status, or 1, and never retries.

## Settings

Settings is a list in the window, with no window of its own. `gearshape` in [the corner's capsule](#the-strip) opens it, and so do ⌘,, Settings in the Mutation menu, Settings in the menu bar item's menu and Settings in the palette. It's the app's glass list, the one New Tab's chevron opens, at the strip's other end. It hangs 6 pt under the capsule with their trailing edges together, 340 pt wide, and stays 8 pt inside the window, scrolling when the window is shorter than it. It sits in the window's corner so the terminals it changes stay in view beside it.

![Settings as a glass list under the gear at the strip's trailing corner, in Dark and Light. Eleven rows in three groups each show a value: a choice with a chevron, a size between two buttons, a hotkey in a field, and four switches. In Dark the pointer is on Font. In Light the hotkey's row is selected and its field reads “Type a hotkey” inside an accent ring.](settings.png)

Each of its twelve rows shows its value, and a hairline divides them into three groups.

| Row | Symbol | Shows | A click or Return |
| --- | --- | --- | --- |
| Theme | `swatchpalette` | The theme in use | Opens the themes |
| Font | `textformat` | The family in use | Opens the monospaced families this Mac has, SF Mono first |
| Font Size | `textformat.size` | The size between `minus` and `plus` | Each button steps it a point, and so do − and + on the keyboard while its row is selected |
| Cursor | `character.cursor.ibeam` | Block, Underline or Bar | Opens those three |
| Option as Meta | `option` | Off, Left Option Key, Right Option Key or Both Option Keys | Opens those four |
| Quick Terminal Hotkey | `keyboard` | The keys in a field, or “Record Hotkey” | Records. The field reads “Type a hotkey” inside an accent ring, and the next keys typed with a modifier are the hotkey. Esc stops, and Delete clears it. The row's tooltip reads “Works from any app. ⌃\` is the usual choice.” |
| Shell | `terminal` | The shell new terminals start | Opens your login shell, which is the default, the other shells in `/etc/shells`, and Other, which closes the list and picks one in the system's open panel |
| Keep Awake | `cup.and.saucer` | Off, Mac, or Mac and Display | Opens those three |
| Show Quick Terminal in Menu Bar | `menubar.rectangle` | A switch | Flips it |
| Show size while resizing | `ruler` | A switch | Flips it, so a resize shows [the size badge](#creating-resizing-and-closing) or doesn't |
| Ask before closing a running program | `xmark.circle` | A switch | Flips it |
| Ask before pasting several lines | `doc.on.clipboard` | A switch | Flips it |

A row is 30 pt tall, as in New Tab's list, with a 16 pt symbol in the secondary label color, a 13 pt title at medium weight, and its value at its trailing end in [the palette's secondary text](#the-command-palette). A choice ends in `chevron.right`, and a switch is the system's smallest. The row under the pointer is the selected row, as in a menu, on the palette's fill.

**A choice's page** takes the rows' place, under a header with `chevron.left` and the setting's name in semibold. A click on the header, ← or Esc goes back. A page opens with the choice in use selected, so opening it changes nothing. Each choice ends in a 16 pt slot with `checkmark` on the one in use, because here the selection follows the pointer and can't say which is yours. A theme's row has its swatch and its six hues, as in [the palette's list](#themes). A font's row is drawn in its own face with `0O 1lI {} ->` at its trailing end, so two families can be told apart before either is tried. A cursor's row ends in its shape as the terminal draws it at 13 pt, in the theme's cursor color: a filled cell, a line along the cell's bottom or a bar at its leading edge. Four pages end in a note, in 11 pt in the palette's secondary text under a hairline. Option as Meta's reads “A Meta key sends Escape and the key, for shortcuts such as ⌥B and ⌥F at the prompt and in Emacs. An Option key that isn't Meta types characters such as é and ∂.” Shell's reads “The next terminal that opens starts it, and open ones keep theirs.” Cursor's reads “A program can still ask for its own, as Neovim does while you insert, and yours comes back when it exits.” Keep Awake's reads “Stays on after you quit Mutation. It uses more battery, and closing the lid still puts your Mac to sleep.” A page shows up to ten choices and then scrolls under its header.

![A choice's page in Dark and Light. In Dark the list shows nine themes under a header with a back chevron, Thrush has the checkmark, the pointer is on Gruvbox, and the terminals and the tabs' tints are already Gruvbox's. In Light it shows eight fonts, each in its own face with a sample, SF Mono has the checkmark, the pointer is on Menlo, and the terminals are drawn in Menlo.](settings-choices.png)

**The preview is your own terminals.** On Theme's page, Font's and Cursor's, every terminal in every window redraws in the selected choice in the same frame, as [the list of themes](#themes) does. ↑ and ↓ preview at once. The pointer previews a row once it has rested there for 0.1 s, so crossing the list on the way to a row flashes nothing, and the terminals go back to the one in use when it leaves the page. A click or Return keeps the choice and goes back to the rows, and going back any other way keeps the one you had. Font Size redraws every terminal on each step. Every change is made as it's shown, with nothing to save and nothing waiting for the list to close.

**Keep Awake** keeps this Mac from sleeping while it's idle, as `caffeinate` does, and Mac and Display keeps the display on too. Mutation's server holds it, so it lasts after you quit Mutation, and after the Mac restarts it comes back when Mutation opens. It doesn't stop a closed lid from sleeping, which only the system decides. While it's on, `gearshape` in the corner's capsule wears `cup.and.saucer.fill` small at its bottom trailing corner, cut into the gear in the gear's own ink, as the handle's buttons wear their kind's badge, and the two choices look the same. The button's tooltip reads “Settings, keeping your Mac awake” or “Settings, keeping your Mac and display awake”, and VoiceOver reads it as Settings with the rest as its value, as a muted tab reads.

**Opening and closing.** The list fades in over 0.12 s, as New Tab's does. ⌘, opens it with its first row selected, and the gear opens it with none selected until the pointer or an arrow reaches one, so a stray key changes nothing. With no window open, ⌘, opens one first, and from the menu bar item Mutation comes forward with it. Esc on the rows, ⌘,, the gear or a click anywhere else closes it. Going to a page and back, the rows cross-fade in 0.12 s while the list's height travels with Glide and its top and trailing edges stay put. With Reduce Motion the height changes at once. A terminal's cursor goes hollow while the list is open.

**Keys and VoiceOver.** ↑ and ↓ move the selection, Return acts on a row, → opens a choice as Return does, and typing selects the row that starts with what's typed, as in a menu. VoiceOver hears a list named Settings. A row reads its name and its value, “Font, SF Mono”, a switch is a switch, and on a page the choice in use reads as selected.

![The list with Reduce Transparency, in Dark and Light. In Dark it's opaque with an outline, with Theme selected. In Light it shows Option as Meta's four choices, with Left Option Key selected and checked, over the note about what a Meta key sends.](settings-reduce-transparency.png)

[The palette finds every setting too](#the-command-palette), for whoever would sooner type its name.

**Secure Keyboard Entry** is a checked item in the Mutation menu under Settings, as it is in Terminal, with `lock.shield`, and it's saved like a setting. While it's on and Mutation has the keys, in a window or the quick terminal's sheet, macOS keeps every other app from reading what's typed. It turns off whenever Mutation loses the keys, so no other app inherits it.
