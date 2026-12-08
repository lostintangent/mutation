<p align="center"><img src="docs/Mutation-logo.png" alt="The Mutation mark, a spotted wood thrush with three golden wings and a terminal chevron in the front one" width="240"></p>

# Mutation

A native Mac terminal of glass tabs and splits, whose terminals keep running when you quit.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.png">
  <img src="docs/hero-light.png" alt="Mutation with one tab of four splits: Vim editing a page's source over lazygit showing the change, beside the page it draws over the dev server that just reloaded it, with GistPad, Copilot and Spotify in the other tabs">
</picture>
</p>

Mutation is the terminal we use every day, built on [Thrush](https://github.com/lostintangent/thrush), a terminal library for Swift apps and web apps. A group of thrushes is a mutation.

- **Your terminals outlive the app.** A server bundled inside it keeps every terminal running when you quit, when the app crashes and when it updates. Open it again and every window, tab and split comes back with its program still running and its history whole.
- **Terminals and web pages in one workspace.** Run a dev server in one tab and open its page in the next, or beside it in a split. A link a program prints opens in a tab of the same window.
- **One sheet of glass.** Tabs and splits move like things you can hold, in Liquid Glass, with text as legible as on an opaque theme.
- **Fast.** The app launches straight into live terminals, scrolls at the display's rate and draws nothing when nothing changes.

## Install

Mutation needs macOS 27. Download `Mutation.dmg` from the [latest release](https://github.com/lostintangent/mutation/releases/latest) and drag the app to Applications. It updates itself from this repository's releases.

## Build it

Mutation is a Swift package that takes Thrush from its main branch. Build and test it from the command line with Xcode 27.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build
swift test
scripts/build.sh app
open .build/app/Mutation.app
```

To change Thrush and the app together, point the package at a Thrush checkout beside this one, and go back to the branch when you're done.

```sh
swift package edit thrush --path ../thrush
swift package unedit thrush
```

[The spec](docs/README.md) says what the app does and how we know it's right, [the design](docs/design.md) shows how it looks and moves, and [the benchmark](Benchmarks/README.md) measures it.

## License

[MIT](LICENSE)
