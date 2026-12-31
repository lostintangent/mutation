# Measuring Mutation

`scripts/bench.sh` measures Mutation against the bars it meets, first with 5 tabs open, the most a person keeps, and then with 20:
- The app draws its restored windows in under 300 ms, their terminals take keys in under half a second, and their tabs of 10,000 rows each restore in under a second.
- A key, click or shortcut changes the screen in the next frame, and a keystroke's echo draws within the library's budget.
- Every tab and split motion, divider drag, window resize and the quick terminal's summon and dismiss finishes each frame's main-thread work in under 8.3 ms, so it holds 120 Hz, and the display never shows a frame twice in a scripted minute of each. The reference Mac's display runs at 60 Hz, so the user confirms 120 Hz on a ProMotion display before each release.
- With nothing changing, the app draws no frames and uses no CPU, and a hidden tab streaming a build costs less than a shown one.
- Tabs of build output at 80 columns, each with 10,000 rows of history, take under 235 MiB in the app, leaving out the surfaces it has let go, and under 250 MiB in its server.

The run measures the frame, launch, idle and memory bars. Of the response bar, it measures that a key, click or shortcut changes the screen in the next frame, and Thrush's [Mac echo check](https://github.com/lostintangent/thrush/blob/main/docs/testing.md#mac) measures that a keystroke's echo draws within the library's budget.

```sh
scripts/bench.sh
scripts/bench.sh --no-build -- -NSRequiresAquaSystemAppearance YES
scripts/bench.sh -- --each 60
```

**The run.** The script builds the app with its benchmark, `MutationBench` in `Benchmarks`, which Mutation.app ships none of, and copies it under a bundle ID of its own, with its own server, folder and defaults, so it never touches the workspace or login item of a Mutation someone is using. The copy opens one window and plays every motion in [the design](../docs/design.md) at real speed, with a half-second rest after each:
- From five tabs, New Tab and Close.
- New Tab twice, pressing ⌘T and again 80 ms later, within the time AppKit flashes the menu for the first, then Close for each. Next Tab held, holding ⌘⇧] for a dozen repeats at the Mac's key repeat rate.
- Select, Type a line into the selected shell a key at a time and clear it, and Reorder by dragging a tab three places and back.
- The title card: the pointer rests on a tab until its card shows, moves to the next tab, which the card glides to, and leaves the strip, which the card waits out before it fades.
- The palette opening, two letters typed into it, and Esc closing it, then opening again with each letter timed on its own.
- Close several by clicking the second tab's close button three times, wherever the tabs closing up leave it, and Reopen three times.
- Pin and Unpin.
- Split, a divider drag, Even, a second Split and a corner drag, picking a split up by its handle and dropping it on an edge within its column and across columns and back, Maximize and restore, and Close split twice.
- Resize the window 320 pt narrower and back over 1.6 s, inside a live resize as dragging its edge makes one.
- From 20 tabs, where the row scrolls: Select at 20 between the first and last tabs clear of the faded ends, Select far to the first and last tabs, which the row scrolls to, as ⌘1 and ⌘9 select them, and Resize at 20. New Tab at 20 and Reopen at 20 play after the build.
- Summon the quick terminal with its hotkey and dismiss it, first cold, which starts its terminal and makes its sheet, then into the sheet already made.

Each round of motions ends where it began, and `--each` with a number of seconds repeats each round for that long, for the bar's scripted minute of each. Arguments after `--` reach the app, such as `-reduceMotion YES`.

**The build.** After the motions, with the window's 20 tabs, the run makes the window 80 columns wide, and has each tab's shell print a build's log of 10,100 colored lines, so each keeps 10,000 rows of history. Once the app is quiet, it reads:
- **Memory:** what the app and its server hold. Activity Monitor shows each one's physical footprint as Memory, and the app's also counts the surfaces it has let go that the window server hasn't freed yet, 1.2 to 1.5 MiB each at the run's size, which the window server keeps for a few seconds to over a minute. So the run reads the app's footprint in two parts: what it holds, the memory it maps or has compressed and its graphics memory, against the bar, and the memory it owns but no longer maps, its released surfaces, on a line of its own. A slower Mac doesn't change either, so memory over its bar fails the run on any Mac, as a moment that didn't happen does.
- **Idle:** the processor time the app uses over 5 s with nothing changing, and how often its main thread wakes, counted once the main thread has slept through a quarter second. The app rests twice, first as the last tab left it, whose cursor blinks only while the app is active, then with nothing taking typing.
- **Streaming:** the processor time the app spends each second while one tab streams the log at about 1,000 lines a second, shown and then hidden behind another tab.

**The launch.** Then the script opens the app again, which restores the 20 tabs from the server. The app times each step from the moment its process started to the display frame that shows it: its window, its selected shell taking keys, and every tab's shell attached with its history replayed. Beside each wall time it records the processor time its threads used by then, which a busy Mac doesn't stretch.

Runs on one Mac take turns. Every checkout's copy shares the bundle ID's folder, defaults and saved state, and two runs at once would time each other's frames.

**On a hosted Mac.** The [Benchmark workflow](../.github/workflows/benchmark.yml) plays the run on a hosted Apple M1 (Virtual), with the Mac a person has as the UI tests set it up. That Mac is slower and busier than the reference Mac, so its times judge a change against what came before it, never the bars. Memory over its bar still fails the run there. Given a base, it builds the base's app too and alternates the two apps' runs, so each round compares them under the same load, and the job's summary shows the median of each motion, each launch step, the app's and server's memory and the app's released surfaces as base then head. It keeps every report with the run.

```sh
gh workflow run benchmark.yml --ref BRANCH -f base=main
```

The app plays the run in process. It presses, drags and clicks the strip with events sent to its window, presses the quick terminal's hotkey and the menu keys of New Tab twice and Next Tab held with the events the system sends the app for them, and calls what the menus and keys call for the rest, so it needs no permission and never moves the pointer. For the run alone the hotkey is ⌃⌥⇧⌘F20. The run never brings the app forward, but the quick terminal's sheet has the keyboard for the second or so it shows, as it would for anyone who summons it. A motion that doesn't do what it plays fails the run, so the run never measures a motion that didn't happen.

**What it measures.** The window's display link marks each frame, and a run loop observer times each stretch the main thread is awake. For each frame, the app records:
- **Work:** the main thread's processor time. Time other processes take its core doesn't count, so a busy Mac still measures the app.
- **Awake:** the main thread's wall time, which does count them.
- **Other:** the processor time of the app's other threads, such as its clients' readers.
- **Missed:** frames the display showed twice because the main thread was still busy.

Each motion's report also holds its **first frame**, the work of the frame that carries each play's change, such as a new tab's views, as the median over its plays. It judges a change to what a motion builds better than the worst frame of all.

A motion meets the bar when its worst frame's work is under 8.3 ms and it misses no frame. The reference Mac's display runs at 60 Hz, so 120 Hz itself is confirmed on a ProMotion display before each release. Each motion is a signpost interval in Instruments' Points of Interest, and the app prints each motion's wall-clock start, so a profile or a screen recording finds its frames. The report lands in `.build/benchmarks/app.json`, with the commit, the machine and the load average before and after.

**What it holds to the design.** On the same display link, the run notes where every tab and every terminal's or page's canvas is in each frame, and where the quick terminal's sheet is on the screen, as AppKit draws the frame, once it has laid out what the frame's tick changed and before it commits it. After the motions it prints what each rule of [the design](../docs/design.md) measured at its worst, with the design's words beside one that broke:
- A spring brings everything within half a point of its place in more than half its duration and less than twice it, by the design's numbers. A play with a frame more than 50 ms late isn't timed, since that time is the Mac's.
- A divider's edge overshoots by no more than half a point. A canvas that shows nowhere it showed the frame before, as a moved split's does where it lands, starts again there.
- The grids start right under the strip, and below it the canvases never part by more than a divider's point and never overlap, but for a maximized split over the ones it covers. Each canvas counts only where it shows, inside the views that clip it, such as a new split's grid its divider is still uncovering, and the empty canvas a moved split leaves counts as one.
- Selecting a tab moves no tab.
- The press, key or command that starts a motion moves something in the next display frame, counted in frames the app commits after the input, up to the first where a tab, the selection or a canvas has moved, or the quick terminal's sheet has moved or shows. A sheet the window server holds at no opacity doesn't show yet.
- With Reduce Motion no frame falls between where a thing began and where it ended.

It reads only where things are, so how they look still takes a recording. The run moves a split the way a drop lands it, past the lift and the slab, so it can't check that a hover moves no canvas. A recording judges that: while a split is held over an edge, nothing changes outside the slab and its chip.

## Recorded measurements

Three runs at b358dfc on a 10-core Apple M1 Max with macOS 27.2.1 and a 60 Hz display, at one-minute load averages between 5 and 10. The launch at 5 tabs comes from eleven launches of the run's copy with 5 tabs to restore, at load averages between 4.4 and 5, leaving out the first, which was cold. Times are in milliseconds. A motion's worst frame moved by several milliseconds from run to run, even in work, so each motion shows its worst frame's range across the three runs and how many of them met the bar.

### At 5 tabs

| Bar | Measured | Against | Meets |
| --- | --- | ---: | --- |
| The window draws | **323** (314 to 370), work 230 | 300 | **No** |
| The selected shell takes keys | 400 (354 to 440), work 299 | 500 | Yes |
| Every tab restored | 489 (464 to 536), work 365 | 1,000 | Yes |
| A motion changes the screen | In the next frame, every motion in every run | The next frame | Yes |
| Every frame's work under 8.3 ms, with none missed | 2 motions in every run, 9 in some and **21 in none** | Every motion | **No** |

Launch times are the median of the ten launches with their range, and work is the processor time all the app's threads used by then.

| Motion | Worst frame's work | Missed | Met the bar |
| --- | ---: | ---: | ---: |
| New Tab | 8.5 to 27.2 | 0 to 8 | **0 of 3** |
| Close | 9.4 to 21.4 | 0 to 5 | **0 of 3** |
| New Tab twice | 35.9 to 89.4 | 3 to 14 | **0 of 3** |
| Next Tab held | 25.4 to 50.3 | 1 to 7 | **0 of 3** |
| Select | 9.0 to 21.5 | 1 to 3 | **0 of 3** |
| Title card | 2.8 to 15.2 | 0 to 1 | 1 of 3 |
| Title card glides | 3.2 to 11.4 | 0 to 1 | 1 of 3 |
| Title card goes | 2.5 to 3.8 | 0 | 3 of 3 |
| Type | 3.0 to 3.9 | 0 | 3 of 3 |
| Palette | 19.7 to 46.5 | 1 to 3 | **0 of 3** |
| Palette typing | 23.3 to 41.9 | 3 to 6 | **0 of 3** |
| Palette closes | 6.8 to 24.4 | 0 to 4 | 1 of 3 |
| Palette reopens | 19.2 to 39.4 | 1 to 2 | **0 of 3** |
| Palette first letter | 16.7 to 31.5 | 1 to 3 | **0 of 3** |
| Palette second letter | 9.3 to 41.2 | 0 to 3 | **0 of 3** |
| Reorder | 5.3 to 19.3 | 0 to 2 | 2 of 3 |
| Close several | 8.6 to 23.5 | 0 to 2 | **0 of 3** |
| Reopen | 9.1 to 30.5 | 0 to 7 | **0 of 3** |
| Pin | 4.6 to 23.3 | 0 to 1 | 2 of 3 |
| Unpin | 5.0 to 21.9 | 0 to 2 | 2 of 3 |
| Split | 8.8 to 21.6 | 0 to 2 | **0 of 3** |
| Drag divider | 5.2 to 12.2 | 0 | 2 of 3 |
| Even | 3.5 to 16.1 | 0 to 1 | 2 of 3 |
| Drag corner | 8.31 to 13.5 | 0 | **0 of 3** |
| Pick up split | 19.2 to 41.9 | 2 to 10 | **0 of 3** |
| Move within column | 8.5 to 23.6 | 0 to 2 | **0 of 3** |
| Move across columns | 9.1 to 25.4 | 1 to 3 | **0 of 3** |
| Maximize | 8.7 to 20.3 | 1 to 2 | **0 of 3** |
| Close split | 6.1 to 28.1 | 0 to 3 | 1 of 3 |
| Resize window | 8.31 to 12.5 | 0 to 2 | **0 of 3** |
| Drop off every window | 31.7 to 42.7 | 2 to 3 | **0 of 3** |
| Drop in another window | 15.0 to 16.7 | 1 | **0 of 3** |

Most of the 21 miss in the frame that carries the motion's change, such as a new tab's views or a split's new tree. One run's first frames took about twice another's, so even work moves with the Mac's load.

### At 20 tabs

| Bar | Measured | Against | Meets |
| --- | --- | ---: | --- |
| The window draws | **476 to 678**, work 249 to 266 | 300 | **No** |
| The selected shell takes keys | **551 to 765**, work 301 to 340 | 500 | **No** |
| Every tab restored | 877 to **1,078**, work 537 to 562 | 1,000 | In 1 of 3 |
| The app's memory with 20 tabs of 10,000 rows | 265 MiB, read with its released surfaces | 235 MiB without them | Not read yet |
| The server's memory | 129 MiB | 250 MiB | Yes |
| Processor time at rest | 0.56 to 1.0 ms a second, 4 or 5 wakes in 5 s, no cursor blinking | None | Yes |
| With nothing taking typing | 0.10 to 0.84 ms a second, 1 to 26 wakes in 5 s | None | Yes |
| A streaming build, shown | 73 to 179 ms a second | | |
| The same build, hidden | 18 to 49 ms a second | Less than shown | Yes |

| Motion | Worst frame's work | Missed | Met the bar |
| --- | ---: | ---: | ---: |
| Select at 20 | 10.3 to 25.8 | 2 to 7 | **0 of 3** |
| Select far | 11.3 to 28.2 | 5 to 14 | **0 of 3** |
| Resize at 20 | 9.4 to 22.3 | 0 to 4 | **0 of 3** |
| First summon | 4.5 to 5.3 | 0 to 1 | 2 of 3 |
| Dismiss | 2.8 to 6.9 | 0 to 2 | 2 of 3 |
| Summon | 3.1 to 3.7 | 0 | 3 of 3 |
| New Tab at 20 | 836 to 1,328 | 1,603 to 1,638 | Unreliable |
| Reopen at 20 | 9.7 to 16.6 | 1 to 2 | **0 of 3** |

**New Tab at 20 read the run, not the app, in these runs.** It plays first after the build, and their stopwatch started again with no display tick since the build began, so its first frame spanned the whole build and memory read, about 27 s, or 1,600 frames at 60 Hz. The run now waits for a tick before it plays, but these runs came before that, so its worst frame and missed frames don't count. Its first frame, the median over its plays, took 9.0 to 23.9 ms.

The run didn't measure the scripted minute of each motion, memory at 5 tabs or Thrush's echo check. This Mac's 265 MiB counted the app's released surfaces, as a hosted Mac's 211 to 219 MiB did, so it needs reading again now that the bar leaves them out. A hosted Mac reads 197 to 199 MiB without them, beside 14 to 20 MiB of released surfaces.

### What the misses would take

The window at 5 tabs is 23 ms over its bar. At load averages between 7 and 16, a bare SwiftUI app drew its window in 270 ms with 139 ms of main-thread processor time, so most of the 300 is what any SwiftUI app pays. What the app adds, and the other levers measured so far:
- **The strip:** 25 ms of the window's main-thread processor time at 5 tabs. Its bodies take under 2 ms, and the rest is SwiftUI building and laying out its views, whose parts aren't measured one by one.
- **The selected tab's canvas:** 17.5 ms of the window, nearly all under `SplitsView`'s GeometryReader. Its closure places every canvas, divider and corner again on every frame of every split motion, from Split to Resize window and a drop, so a `Layout` that places them from the tree is the lever for the window and the split motions alike.
- **The toolbar** that seats the window's buttons: about 44M instructions, or 5 to 10 ms. Nothing else the app sets on its window costs more than NSWindow's own setup, which any app's first window pays.
- **Reading Workspace.json:** its first open after a write waits 6 to 8 ms at 5 tabs, and up to 38 at 20, while the Mac's endpoint security scans the file. Starting the read at the top of `main` would overlap it with AppKit starting up, and `perf/preread` holds that change, unmeasured.
- **The menus' items:** about 18 ms, which only AppKit menus in place of SwiftUI's commands would recover.
- **The window's material:** 4 ms.
- **The shown tab's text:** its client attaches once its view first lays out. A client that attached at launch at the shell's saved size could draw it about 60 ms sooner, which keys at 20 tabs needs, and Thrush's `connection/early-attach` holds the client's half, unmeasured.
- **The dividers' fills:** their cost is their masks, so folding each divider's fills into the divider buys nothing. `palette/dividers` holds that fold and its timing harness.

The palette, New Tab twice, Next Tab held and a drop's frames after its first aren't broken down yet, and neither are the strip labels' and the focus marker's shares of New Tab's first frame.

### How the app meets the rest

**Springs on the display link.** The splits' edges ride the app's own springs on the display link, as the strip's tabs do, so a motion moves in the frame after its input. On macOS 27.2.1, SwiftUI's `withAnimation` first moves an animated view in the 4th display frame, about 50 ms after the change.

**What wakes the app at rest.** A blinking cursor draws its two switches a second while the app is active and the cursor takes typing, and each switch wakes the main thread 4 times, since Thrush's pacer lets its display link go once nothing needs ticks. AppKit and Core Animation keep one-shot timers of their own, which wake the main thread a few times after the run takes typing from the terminal.

**What memory holds.** A hidden tab's view gives its surfaces up and keeps a pixel, as [rendering](https://github.com/lostintangent/thrush/blob/main/docs/rendering.md#when-a-frame-draws) explains, so the app keeps full surfaces only for the tab that shows. A cell of history takes 4 bytes, as [the emulator design](https://github.com/lostintangent/thrush/blob/main/docs/emulator.md) explains, and the server keeps the same rows.

**The quick terminal.** Once the launch first leaves the main thread idle, the app starts the sheet's terminal and makes the sheet, so the first summon only orders it in. The sheet's window holds still while the sheet slides and fades inside it on Core Animation's spring, because the window server shows a window's new frame 2 or 3 display frames after the app sets it, and a summon that moved its window showed a third of its frames twice. The terminal draws inside the layer that slides, so its text never shows behind or ahead of the glass. The sheet's terminal gives its surfaces up in the frame its slide ends at no opacity, and the sheet orders out in the next, since the window server keeps the last frame of a window that orders out. The run reads the sheet's place from the spring's clock, so a main thread that stalls past a slide's end reads the slide as settling late.
