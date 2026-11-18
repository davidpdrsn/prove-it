# Working on Prove It

A SwiftPM package with three targets:

- `Sources/ProveItCore`: request and response types (`Models.swift`), file kind detection, and the on-disk inbox (`Inbox.swift`). The CLI and the app both use it. Keep all file format logic here.
- `Sources/ProveItCLI`: the `prove-it` command.
- `skills/prove-it/SKILL.md`: the agent skill. The `EmbedSkill` plugin (`Plugins/EmbedSkill`, using the `EmbedText` tool in `Sources/EmbedText`) compiles it into the CLI as the `skillMarkdown` constant, which `prove-it skill` prints. Edit the markdown, never generated code.
- `Sources/ProveItApp`: the SwiftUI app, built as the `ProveIt` executable and bundled by `just bundle`.

## Commands

- `just build`, `just test`, `just bundle`, `just install`.
- Use the `just` recipes rather than calling `swift` directly. They run the system toolchain with `SDKROOT` and `DEVELOPER_DIR` unset, so they also work inside `nix develop`. `just test` adds the flags that swift-testing needs with the Command Line Tools.
- The app icon is `Resources/AppIcon.png`, rendered by the Blender script `scripts/render-icon.py`. Change the script, then run `just icon` to render it again and commit both files. Don't edit the PNG by hand.
- Set `PROVE_IT_HOME` to a temporary directory when trying the CLI or app, so you don't touch the real inbox.
- Test UI changes with `just ui-test`. Extend `Tests/UI/keyboard.script` for new behavior and look at the snapshots in `.build/ui-test`. The harness (`Sources/ProveItApp/Harness.swift`) runs off screen and never takes focus. Never test by launching the app on screen or sending it keystrokes with System Events, because that takes over the user's keyboard and screen.

## Rules

- The JSON files are the contract with agents. Changing `request.json` or `response.json` means bumping `version` and updating `skills/prove-it/SKILL.md` and `README.md`.
- Every CLI change that affects agents needs a matching change in `skills/prove-it/SKILL.md`.
- Write responses with atomic writes. Create requests in `staging/` and move them into `inbox/`.
- The project uses Swift 6 language mode. Fix concurrency warnings rather than suppressing them.
