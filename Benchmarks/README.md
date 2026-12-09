# Measuring Mutation

`scripts/bench.sh` measures Mutation against the bars it meets, first with 5 tabs open, the most a person keeps, and then with 20:
- The app draws its restored windows in under 300 ms, their terminals take keys in under half a second, and their tabs of 10,000 rows each restore in under a second.
- A key, click or shortcut changes the screen in the next frame, and a keystroke's echo draws within the library's budget.
- Every tab and split motion, divider drag, window resize and the quick terminal's summon and dismiss finishes each frame's main-thread work in under 8.3 ms, so it holds 120 Hz, and the display never shows a frame twice in a scripted minute of each. The reference Mac's display runs at 60 Hz, so the user confirms 120 Hz on a ProMotion display before each release.
- With nothing changing, the app draws no frames and uses no CPU, and a hidden tab streaming a build costs less than a shown one.
- Tabs of build output at 80 columns, each with 10,000 rows of history, take under 250 MiB in the app and under 250 MiB in its server.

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
- **Memory:** the physical footprint of the app and of its server, the number Activity Monitor shows as Memory. A slower Mac doesn't change it, so memory over its bar fails the run on any Mac, as a moment that didn't happen does. A hosted Mac's window server keeps each closed tab's last surface for 37 to 95 s, which the app's footprint counts, 1.5 MiB a tab at the run's size, so New Tab at 20 and Reopen at 20, which close each tab they open, play once the build has read its memory.
- **Idle:** the processor time the app uses over 5 s with nothing changing, and how often its main thread wakes, counted once the main thread has slept through a quarter second. The app rests twice, first as the last tab left it, whose cursor blinks only while the app is active, then with nothing taking typing.
- **Streaming:** the processor time the app spends each second while one tab streams the log at about 1,000 lines a second, shown and then hidden behind another tab.

**The launch.** Then the script opens the app again, which restores the 20 tabs from the server. The app times each step from the moment its process started to the display frame that shows it: its window, its selected shell taking keys, and every tab's shell attached with its history replayed. Beside each wall time it records the processor time its threads used by then, which a busy Mac doesn't stretch.

Runs on one Mac take turns. Every checkout's copy shares the bundle ID's folder, defaults and saved state, and two runs at once would time each other's frames.

**On a hosted Mac.** The [Benchmark workflow](../.github/workflows/benchmark.yml) plays the run on a hosted Apple M1 (Virtual), with the Mac a person has as the UI tests set it up. That Mac is slower and busier than the reference Mac, so its times judge a change against what came before it, never the bars, as [Thrush's plan](https://github.com/lostintangent/thrush/blob/main/docs/plan.md) says of hosted runs. Memory over its bar still fails the run there. Given a base, it builds the base's app too and alternates the two apps' runs, so each round compares them under the same load, and the job's summary shows the median of each motion, each launch step and the app's and server's memory as base then head. It keeps every report with the run.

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

Revisions before the app had a repository of its own are [Thrush's](https://github.com/lostintangent/thrush).

One run at d84dccec on a 10-core Apple M1 Max with macOS 27.2.1 and a 60 Hz display. The Mac was shared with heavy work, with one-minute load averages between 55 and 185, so awake times are noisy and a motion's worst frame moves by about a millisecond from run to run. Times are in milliseconds per frame.

| Motion | Frames | Missed | Work p95 | Work max | Awake p95 | Awake max | Other p95 | Other max |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| New Tab | 189 | 3 | 3.14 | **15.0** | 5.12 | 18.3 | 0.80 | 5.94 |
| Close | 38 | 0 | 5.38 | 5.61 | 5.47 | 6.15 | 0.97 | 2.69 |
| Select | 76 | 0 | 3.56 | 4.12 | 3.56 | 5.61 | 0.74 | 1.17 |
| Reorder | 147 | 0 | 2.02 | 3.91 | 2.02 | 4.02 | 0.11 | 0.33 |
| Close several | 73 | 0 | 4.77 | 6.06 | 5.63 | 8.15 | 0.85 | 1.94 |
| Reopen | 115 | 0 | 2.25 | **13.2** | 6.06 | 13.9 | 0.18 | 5.41 |
| Pin | 40 | 0 | 1.30 | 2.16 | 1.43 | 3.97 | 0.11 | 0.21 |
| Unpin | 38 | **1** | 1.39 | 3.40 | 5.70 | 6.80 | 0.15 | 0.40 |
| Split | 77 | 0 | 4.37 | 8.28 | 4.74 | 14.3 | 2.14 | 5.30 |
| Drag divider | 74 | 0 | 3.76 | 4.36 | 3.83 | 4.67 | 2.00 | 2.72 |
| Even | 39 | 0 | 3.14 | 3.70 | 3.89 | 3.99 | 1.88 | 2.71 |
| Maximize | 77 | 0 | 3.62 | 5.10 | 5.17 | 16.7 | 1.70 | 2.44 |
| Close split | 76 | 0 | 3.11 | 5.30 | 3.33 | 5.35 | 1.63 | 2.15 |
| Resize window | 98 | 0 | **8.85** | **9.10** | 12.7 | 15.4 | 2.06 | 2.20 |

Eleven of the fifteen motions meet the bar in this run. Four miss it:
- **New Tab and Reopen** spend 13 to 15 ms in the frame that adds the terminal, building its views and laying out the window. Rebuilding the window's key view loop as the terminal joins lays out the window a second time inside the first.
- **Resize window** spends about 9 ms in every frame, most of it SwiftUI laying out the window's tabs and splits at each new width.
- **Unpin** missed a frame whose work was 3.4 ms. Its awake time shows another process held the main thread's core, and the other run at this commit missed none.

The closes spend 5 to 6 ms in AppKit tearing down the closed terminal's views, under the bar but its largest share.

### Response

One run at a300a200 with the response rule and the Type round, on the same Mac with one-minute load averages between 74 and 114. Every motion moved something in the frame after the input that started it. Split, Even, Maximize and Close split ride the app's own springs on the display link, as the strip's motions do, and settled in 0.37 to 0.43 s with no overshoot. Their canvases never parted by more than a divider's point, a closing split's included, and none overlapped but the maximized split. Split's worst frame took 12.5 ms of work, in the frame that builds the new terminal, as New Tab's does.

SwiftUI's `withAnimation` would start them later. A small SwiftUI app on macOS 27.2.1 shows an animated change first moving its view in the 4th display frame, about 50 ms after the change, both an AppKit view it hosts and a SwiftUI shape, while the same change without animation shows in the next frame.

Typing the line spent 0.8 ms of work at p95. It missed 11 frames, whose work stayed under 2 ms while their awake time reached 188 ms, so another process held the core.

### Moving a split

One run at fbc3eee0 with moving a split, on the same Mac with one-minute load averages between 70 and 115, broke none of the design's rules. Moving a split within its column took 8.14 ms of work at worst and across columns 6.29 ms, with no missed frame. Both settled with no overshoot, their canvases never parted by more than a divider's point, and none overlapped, the empty canvas the split left included. A run at a load near 150 took up to 13.2 ms in one frame of the move across columns, so the worst frame still moves with the Mac's load.

### Resizing at 5 and 20 tabs

Three rounds at 32bc610 on Thrush 576effbf that play only Resize window, six times at 5 tabs and six at 20, with three splits showing in the selected tab, on the same Mac with one-minute load averages between 7 and 10. Times are work in milliseconds per frame.

| Tabs | Frames | Work median | Work p95 | Over 8.3 ms |
| ---: | ---: | ---: | ---: | ---: |
| 5 | 1,728 | 6.44 | **10.5** | **15%** |
| 20 | 1,726 | 7.13 | **10.1** | **23%** |

Most frames meet the bar at both counts, and the slowest sixth to quarter don't. The main thread runs in fast and slow stretches, so a single play's p95 ranges from 8.3 to 11.4. A profile of a resize at 5 tabs puts about half of each frame in SwiftUI updating the window at its new width, and the rest in AppKit laying out and sizing the window, Core Animation's commit and drawing the three terminals. The strip's share is under a millisecond. The frames where a terminal's grid gains or loses a column, about 2 in 5 with three splits, cost up to about 1.4 ms more at the median. The size badges that show each new grid follow their terminals by their layers, since moving their frames had AppKit lay out the overlay again at every step, and they cost about 0.2 ms at the median. The 15 more tabs add about 0.7 ms at the median and nothing at p95, though each hidden tab keeps its size and SwiftUI never aligns it.

### The quick terminal

Six runs at 12dba89 and 6389916 with Core Animation's slide that end with the quick terminal's round, on the same Mac with one-minute load averages between 150 and 850. Times are work in milliseconds per frame, the range of each motion's worst frame across the runs.

| Motion | Work max | Missed |
| --- | ---: | ---: |
| First summon | **5.3 to 8.8** | **1 to 6** |
| Summon | 2.8 to 7.7 | 0 to 2 |
| Dismiss | 2.8 to 5.5 | 0 to 2 |

Each changed the sheet in the frame that took the hotkey. On the spring's clock, summons settle in 0.42 to 0.46 s and dismisses in 0.32 to 0.33 s. The benchmark reads the sheet's place from that clock at each of its samples, so when the main thread stalls past a slide's end it reads the slide as settling late. Two runs here read a summon at 1.3 s and a dismiss at 0.48 and 0.49 s, though their recordings show each summon at rest 19 frames in. Making the sheet and ordering it in the first time cost the most:
- **Making the sheet** and its terminal's views takes 8 to 11 ms. Starting the terminal takes under half a millisecond.
- **Ordering the sheet in** for the first time takes 6 to 9 ms, where a summon into a sheet already shown takes about 3 ms in all.

**The launch makes the sheet.** Once the launch first leaves the main thread idle, after Core Animation commits its frame, the app starts the sheet's terminal and makes the sheet, unless no hotkey or menu bar item can summon it and no terminal was kept. That takes 7 to 10 ms of processor time, and the first summon only orders the sheet in. Eight runs at 21d1572, at one-minute load averages of 86 to 225, took 5.9 to 7.3 ms in the first summon's worst frame in six and 10.0 and 10.3 ms in two, where Summon's took 5.3 to 7.9 ms. The first summon missed a frame or two in three runs, and Summon in two. Timed in three of the runs, ordering the sheet in took 1.6 to 2.0 ms of processor time the first time and 0.9 to 1.3 ms after, so the first summon costs under a millisecond more than any other. Every summon's order-in took 7 to 14 ms in all, 4 to 11 times its processor time, where the rest of the frame took 1 to 2.4 times its own, so the main thread spends most of it blocked rather than waiting for a core. Work doesn't count that wait, and missed frames count it only when it makes the frame late. Two runs at 9dc8e883 also ordered the sheet in once at no opacity as the launch made it, and the first summon's order-in cost the same, so the app doesn't.

**Text rides the glass.** The sheet's terminal draws inside the layer Core Animation slides and fades, so in every frame of a summon and a dismiss its lines sit where they sit at rest against the sheet's bottom edge, no frame shows text behind or ahead of the glass, and the sheet's place and opacity change in the same frame.

**Core Animation plays the slide.** The window server shows a window's new frame 2 or 3 display frames after the app sets it, and a summon that moves its window on each of the app's frames showed a third of its frames twice, more often in the first summon. So the sheet's window holds still while the sheet slides and fades inside it on Core Animation's spring, which the window server steps on every frame of the display whatever the main thread is doing. Recorded at the display's 60 Hz with ScreenCaptureKit, at one-minute load averages of 340 to 850, five summons showed 1 frame twice in 94, against 44 in 132 for six summons that moved the window, and reached rest 18 or 19 frames in. A summon shows its first place 2 to 4 frames after the hotkey either way, for the frame that takes it and the commit and composite after.

**The sheet gives its drawables up while it's away,** as a hidden tab does. The window server keeps the last frame of a window that orders out until it orders in again, so the sheet's terminal lets its surfaces go in the frame its slide ends at no opacity, and the sheet orders out in the next. Before, the sheet kept all three, as a covered window keeps its own, 32.7 MB each at 5728 by 1458 pixels on this display, 98 MB in all, beside the shown tab's three of 5.9 MB, and runs with the quick terminal's round measured 257 to 321 MiB in the app, against 211 MiB before it. Letting them go only once the sheet had ordered out left the one with its last frame, and runs measured 240.7 to 258.0 MiB. Now `vmmap` at the build's measure shows none of the sheet's surfaces, and three runs at 4ce0f972 with the sheet's step, at one-minute load averages of 410 to 560, measured 208.5, 219.0 and 218.0 MiB. Summon's worst frame took 5.3, 6.1 and 13.9 ms, where it makes the sheet's surfaces again, and Dismiss's 4.4, 4.5 and 10.5 ms. The 13.9 and 10.5 came in one run, each in a frame it missed. In another, a click on the trackpad during a summon sent the sheet away, as a click in another app does, so that run's last dismiss summoned it instead.

### The build and the launch

One run at 49ff0e19 on the same Mac, alone behind the lock, with one-minute load averages between 730 and 970.

| Bar | Measured | Against |
| --- | ---: | ---: |
| The app's memory with 20 tabs of 10,000 rows | **596 MiB** | 250 MiB |
| The server's memory | 204 MiB | 250 MiB |
| Processor time at rest | 0.27 ms a second | none |
| Main-thread wakes at rest | 6 in 5 s | none |
| A streaming build, shown | 79 ms a second | |
| The same build, hidden | 22 ms a second | less than shown |
| The window draws | **3,793 ms**, work **356 ms** | 300 ms |
| The selected shell takes keys | **4,715 ms**, work **540 ms** | 500 ms |
| Every tab restored | **4,757 ms**, work 569 ms | 1,000 ms |

The server and streaming meet their bars, and the app at rest is close to nothing. An earlier run at the same commit measured 0.16 ms a second and 2 wakes.

**What wakes the app at rest.** Later runs counted as many as 25 wakes in 5 s, nearly all in the first 0.2 s, because the run started counting once the app's processor time fell, while the main thread still woke at every refresh. It now waits for the main thread to sleep through a quarter second. A run with that wait and the pacer's change below, on the same Mac with the app not active, measured 0.07 ms a second and 2 wakes, then 0.22 ms and 6 wakes with nothing taking typing. Two things wake it:
- **A blinking cursor** draws its two switches a second, as the plan allows, while the app is active and the cursor takes typing. Each switch woke the main thread 8 times: the pacer's timer, the tick that draws, the hop when its frame completes, and 4 more because a paused display link still wakes the main thread at the next 4 refreshes. Every other frame ended with the same 4. The pacer now lets its link go once nothing needs ticks, so a switch wakes it 4 times.
- **AppKit and Core Animation** keep one-shot timers of their own. After the run takes typing from the terminal, Core Animation's timer fired three times half a second apart and AppKit's `update_quiet_safe_quit` once, some with a second wake straight after, which accounts for the second rest's wakes.

**Memory missed for two reasons.** `vmmap` on the app at the end of the build showed:
- **325 MB of IOSurface,** about 3.5 surfaces per tab at about 4.6 MB each. Each hidden tab's Metal layer kept the drawables it drew into, including the last frame it showed. A hidden view now gives them up and draws as it shows, as [rendering](https://github.com/lostintangent/thrush/blob/main/docs/rendering.md#when-a-frame-draws) explains. A run with that change measured the app at **281 MiB**, 315 MiB less. Select's frame now draws the tab it shows, and its work peaked at 7.5 ms, against 6.6 ms before.
- **224 MB of malloc,** about 11 MB per terminal for 10,000 rows of 80 columns. The server keeps the same rows in its 204 MiB. A cell now takes 4 bytes rather than 8, as [the emulator design](https://github.com/lostintangent/thrush/blob/main/docs/emulator.md) explains, which halves what history keeps.

With both changes, a run at 9b3c6493 measured **199 MiB** in the app and **129 MiB** in the server, so both meet the bar. A row's first style there makes room for eight, which costs about 20 MiB in each beside room for one, for fewer allocations as a program styles its rows. The run's one-minute load averages of 45 to 95 don't change memory.

**Memory grew again with 5b384b08,** which presents a hidden tab's clear pixel in the Core Animation transaction that hides it. It sized the layer back as the pixel's commands completed, before the screen gave back the last frame's surface, so the layer kept that surface at its own size. Runs at 3583cc1e measured 264 to 283 MiB, and `vmmap` showed 12 to 15 full surfaces, one for most hidden tabs. Sizing a hidden layer to a pixel again in the running app let all but the shown tab's go. The layer now sizes back once the pixel has presented. A run with that change measured **211 MiB**, at one-minute load averages near 1,000, and `vmmap` showed 3 full surfaces, the shown tab's, and a pixel for each hidden tab. Each surface is now 5.9 MB rather than 4.6 MB, because the canvas is 548 points tall against about 440 before, which adds about 4 MB for the tab that shows.

**Memory grew again with Thrush's bc393d20,** which draws a view that shows at its next layout rather than at once. A frame the pacer drew before that layout left the clear pixel waiting, and a hidden view gives its surfaces up only once its pixel has gone, so the tab's next hide kept them all. Runs measured **440 MiB** here, but 195 to 249 MiB on hosted Macs, which seldom draw before the layout, and no run failed on it. Thrush now clears the pixel in whichever frame comes first, with a unit test for the frame drawn before layout, and runs measured 208 MiB here and 196 to 201 MiB hosted. Memory over its bar now fails the run.

**Launch misses even in processor time.** The app used 356 ms of processor time before its window's first frame, so the window misses 300 ms on an idle Mac too. The wall times here mostly measure the wait for a core at this load.
