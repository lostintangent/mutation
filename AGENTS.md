# Mutation

Mutation is a native Mac terminal built on [Thrush](https://github.com/lostintangent/thrush), the terminal library for Swift apps and web apps. [docs/design.md](docs/design.md) is the source of truth for how it looks and moves, and [Measuring Mutation](Benchmarks/README.md) for the bars it meets. When work changes a decision either records, update it in the same change.

## Layout

- [`Sources`](Sources) is the app, in folders that follow the design's nouns: `Window`, `Strip`, `Splits`, `Workspace`, `Palette`, `Settings`, `Quick`, `Updates`, `CLI` and `Design`.
- [`Sources/Main`](Sources/Main) is the executable, which also runs the bundled server when launchd starts it.
- [`Bundle`](Bundle) is the rest of Mutation.app: its Info.plist, entitlements, icon and resources, and the launchd plist that keeps its server running as a login item.
- [`Tests/MutationTests`](Tests/MutationTests) holds the unit tests, and [`Tests/UITests`](Tests/UITests) the UI tests that drive the app as a person does.
- [`Benchmarks`](Benchmarks) is `MutationBench`, the app's benchmark, which [Measuring Mutation](Benchmarks/README.md) explains.
- [`scripts`](scripts) builds the app, runs its UI tests and its benchmark.

## Principles

- The app uses only Thrush's public products, `Thrush` and `ThrushServer`, as any app would. Anything it needs from the terminal, the views, the client or the server lands in Thrush, with Thrush's tests and benchmarks, so every app gets it. `scripts/build.sh` checks that nothing else from Thrush is imported.
- Add behavior only when living in the app needs it.
- Every noun earns its place. Each type is a noun from the design, or a mechanism a reader already knows, and each concept has one word across the menus, the docs and the code. "Thrush" means the library, and the theme of that name.
- Each piece of state lives in one place, and nothing is left over from an approach the app moved past. The app reads only what its current version writes, and carries nothing forward from an earlier version of Mutation.
- Wherever macOS already does something, use it as macOS does. The app requires macOS 27 and checks for no earlier version.
- The app makes three private calls, all WebKit's, since a page is WebKit's `WKWebView`: `_setBackgroundColor:`, `_isPlayingAudio` and `_setPageMuted:`. Each says why where it's made and does without on a macOS that lacks it. Make no others.
- Build the app in SwiftUI with the newest APIs macOS 27 offers, and start every view, control and window there. Drop to AppKit only for a need you've validated, where SwiftUI measurably costs speed or can't do the job, and name that need in a comment where the AppKit lives. Move existing AppKit to SwiftUI only when the move keeps every behavior, the benchmarks and the feel exactly as they are.
- Build and test from the command line. There is no checked-in Xcode project.
- Write plans, specs, designs and reviews as Markdown. Docs are durable and concise, and describe the app as it is today, never as a log of what changed. History, commits and earlier numbers included, belongs in commit messages. Never use `.brief` files. Visuals such as PNG mockups live beside the Markdown that explains them.

## Shipping a change

- Work on `main` in small commits. Stage only the paths you own, because teammates share this working tree.
- Before committing, run the build, the unit tests and the checks below for what you changed.
- Benchmark reports stay out of the repository. Runs write them under `.build/benchmarks`, with the revision they measured, and [Measuring Mutation](Benchmarks/README.md) keeps only today's summary numbers.
- Dogfood a change to what the app draws, how it lays out, how it moves or how it takes input before you ask for review. Run the built app and do what a person would with it, in a shell, Vim and Codex, in Dark and Light, with Reduce Transparency and Reduce Motion. Attach screenshots or a short recording, and say what you tried and what you couldn't check.
- Commit messages use the imperative mood and end with the Copilot trailers.
- Release notes say what people using Mutation will notice: the key new features under a `## New Features` heading, then the fixes under `## Bug Fixes`, each in a line or two. The app's panel shows them as written, and draws only headings, paragraphs, bold, bullets, inline code and links. Notes leave out installation, testing, implementation details and anything not yet checked.

## Testing

Logic that any app could use belongs in Thrush, proved there. The app's unit tests prove its own logic, such as the split tree, the strip's motion and the updater. Its UI tests are a few smoke tests of what people do in it every day, and the agent who makes a change dogfoods it. A test earns its place by catching what none of those would.

Mutation is a Swift package that takes Thrush from its main branch. Build, test and run it from the repository root with Xcode 27's full toolchain.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build
swift test
scripts/build.sh app
open .build/app/Mutation.app
```

Then run what covers your change.

| When you change | Run |
| --- | --- |
| A workflow the UI tests cover | `scripts/ui-test.py NAME…`, named for its file in `Tests/UITests`, such as `workspace` for `WorkspaceTests.swift`. Name several, or `all`, and they build once |
| A motion, the launch, idle or memory | `scripts/bench.sh`, as [Measuring Mutation](Benchmarks/README.md) describes |
| Thrush and the app together | `swift package edit thrush --path ../thrush`, then the checks above, and `swift package unedit thrush` once Thrush's change is on its main branch |

Measure and profile only a copy under a bundle ID of its own, as `scripts/bench.sh` makes, and start it by its executable's path. The installed Mutation.app shares the user's workspace and server, so running it takes their shells, and a profiler that launches an app for you, such as `xctrace record --launch`, can start the installed app in place of the copy.

A UI test drives this Mac's pointer and keyboard, so run one only on a Mac nobody is using. `scripts/ui-test.py --build-only` builds every UI test without running any, and CI runs it on every push. The [UI tests workflow](.github/workflows/ui.yml) runs the tests it names on a hosted Mac, and all of them across three. On main a fourth runs workspace, strip and float under Reduce Motion. On main they drive the app CI built at that commit, and a [release](.github/workflows/release.yml) signs and ships that same app once CI and all the UI tests have passed there. Elsewhere they build their own.

A hosted Mac draws no web page content on screen, since its WebContent process can't create an IOSurface ([actions/runner-images#15474](https://github.com/actions/runner-images/issues/15474)). A page loads, lays out and reaches the accessibility tree, and its root background and color scheme show, but its text and elements never do, so a page capture or a screen sample of a page there shows its colors and nothing else. WebKit's own `takeSnapshot` still draws the page, so a check of what a page draws belongs in a unit test that snapshots it.
