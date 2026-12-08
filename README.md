<p align="center"><img src="docs/Mutation-logo.png" alt="The Mutation mark, a spotted wood thrush with three golden wings and a terminal chevron in the front one" width="240"></p>

# Mutation

A Mac terminal you'll want to use every day. Mutation is a beautiful, fast canvas for deep work, with your terminals and the pages they serve side by side in tabs and splits of Liquid Glass, and every terminal still running when you quit.

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.png">
  <img src="docs/hero-light.png" alt="Mutation with one tab of four splits: Vim editing a page's source over lazygit showing the change, beside the page it draws over the dev server that just reloaded it, with GistPad, Copilot and Spotify in the other tabs">
</picture>
</p>

> Mutation is free and open source, and needs macOS 27. Download `Mutation.dmg` from the [latest release](https://github.com/lostintangent/mutation/releases/latest), drag the app to Applications, and it keeps itself up to date from then on.

## Features

- **One sheet of glass you arrange by hand.** Drag a tab to reorder it, tear it out into a window of its own and back, or drop it on the edge of a split to sit beside it. Splits move by their handle the same way. Drag a divider and the text reflows as you go, holding at an even split. Every move follows your hand and never stops a terminal, and each project's tabs take a color of their own.
- **Web pages beside your terminals.** When a dev server prints its address, the strip offers it as a button, and a link a program prints opens in a tab beside it. ⌘L takes an address, a folder or a command, and lists your favorites and recents as you type. Pages work as they do in Safari, with sign-ins that last, downloads, the camera and the Web Inspector.
- **Terminals that outlive the app.** A server inside Mutation keeps every terminal running when you quit, when the app crashes and when it updates. Open it again and every window, tab and split comes back with its program still running. Close a tab by mistake, and for 30 seconds ⇧⌘T brings it back still running.
- **It knows your commands.** In zsh, bash and fish, with nothing to set up, ⌘↑ and ⌘↓ jump between commands, a click selects a command's output, a failed command is marked beside its prompt, and a long build that finishes while you're in another tab or app sends a notification.
- **Fast and beautiful.** Mutation is as fast as any terminal you've used, and its motion is buttery smooth. Copied text glows and a find match pops, so you see what happened without looking for it. Its light and dark themes follow the system, and so do most of the gallery's others, from Catppuccin to Tokyo Night, each previewing live as you move through the list.

[The spec](docs/README.md) covers the rest, from the quick terminal to the command palette, and [the design](docs/design.md) shows how it all looks and moves.

## Why Mutation?

Mutation is built on [Thrush](https://github.com/lostintangent/thrush), a terminal library for Swift apps and web apps, and a group of thrushes is called a mutation. Everything Mutation needs from a terminal lands in Thrush, so any Mac, iPhone or web app can have it too.

The name fits a second way. By intermingling terminals and web pages in the same tabs and splits, Mutation is a mutation of the browser, made for developers.

## License

[MIT](LICENSE)
