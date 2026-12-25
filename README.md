<p align="center"><img src="docs/Mutation-logo.png" alt="The Mutation mark, a spotted wood thrush with three golden wings and a terminal chevron in the front one" width="240"></p>

# Mutation

Mutation is a beautifully-native macOS app, that allows you to organize your workspace of CLIs and web apps into tabs and splits of liquid glass. It’s part terminal, part browser, and hopefully something you’ll love to use everyday 🤞

<p>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.png">
  <img src="docs/hero-light.png" alt="Mutation with one tab of four splits: Vim editing a page's source over lazygit showing the change, beside the page it draws over the dev server that just reloaded it, with GistPad, Copilot and Spotify in the other tabs">
</picture>
</p>

> 🐦 **Wanna try it?** Download `Mutation.dmg` from the [latest release](https://github.com/lostintangent/mutation/releases/latest), drag the app to Applications, and it keeps itself up to date from then on.

## 📋 Features

- **One sheet of glass you arrange by hand.** Drag a tab to reorder it, tear it out into a window of its own and back, or drop it on the edge of a split to sit beside it. Splits move by their handle the same way. Drag a divider and the text reflows as you go, holding at an even split. Every move follows your hand and never stops a terminal, and each project's tabs take a color of their own.
- **Web pages beside your terminals.** When a dev server prints its address, the strip offers it as a button, and a link a program prints opens in a tab beside it. ⌘L takes an address, a folder or a command, and lists your favorites and recents as you type. Pages work as they do in Safari, with sign-ins that last, downloads, the camera and the Web Inspector.
- **Terminals that outlive the app.** A server inside Mutation keeps every terminal running when you quit, when the app crashes and when it updates. Open it again and every window, tab and split comes back with its program still running. Close a tab by mistake, and for 30 seconds ⇧⌘T brings it back still running.
- **It knows your commands.** In zsh, bash and fish, with nothing to set up, ⌘↑ and ⌘↓ jump between commands, a click selects a command's output, a failed command is marked beside its prompt, and a long build that finishes while you're in another tab or app sends a notification.
- **Agents can drive it.** Every shell has the `mutation` command, so an agent can list your splits, run a command in one and get back what it printed, see what another shows and type into it, or open its dev server's page beside itself.
- **Fast and beautiful.** Mutation is as fast as any terminal you've used. A hidden tab draws nothing, and at rest the app all but sleeps. Its motion is buttery smooth, with copied text that glows and a find match that pops, and a theme gallery lets you match your style.

## 🤔 Why Mutation?

Mutation’s terminal splits are powered by [Thrush](https://github.com/lostintangent/thrush), which is a Swift-based terminal emulator. And it turns of that a group of thrushes (a common songbird) is called a “mutation”, which was just too cool to pass up 🐦

Additionally, by intermining CLIs and web apps into the same tabs and splits, Mutation is sort of like a mutation between a browser and terminal, in a way that’s hopefully more cool than crazy 😎
