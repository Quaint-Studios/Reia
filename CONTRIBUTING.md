# Contributing to Reia

Thank you for your interest in contributing to Reia. If you see a task in [docs/ROADMAP.md](docs/ROADMAP.md) or have a bug fix or improvement in mind, this guide covers our Contributor License Agreement, branch and commit conventions, and local checks.

For setup instructions (Git LFS, submodules, Godot 4.x, Rust, and contributor tools), read [GETTING_STARTED.md](GETTING_STARTED.md).

## Contributor License Agreement (CLA)

Before we can merge a pull request, you need to sign the Quaint Studios LLC Individual Contributor License Agreement. When you open a pull request, **CLA Assistant** posts an automated comment with a link to review and sign it once for your GitHub account.

You can read the full text here: [Quaint Studios LLC Individual Contributor License Agreement](https://gist.githubusercontent.com/Makosai/45627ffc1696b579ebbd508d759ab405/raw/c8952482c02fd102d35d6045b41872b96b987f4a/reia-cla.md).

Why Reia uses a CLA:

- You keep copyright ownership of your work.
- You grant Quaint Studios LLC the license rights needed to publish official console versions (Xbox, PlayStation, Nintendo Switch) whose platform rules conflict with `AGPL-3.0-only`, as well as commercial regional editions.
- Reia stays open source under `AGPL-3.0-only`, so those editions do not take the open-source game away from players.

If you have questions about the CLA or licensing, email `opensource@playreia.com`.

## Workflow

1. Check open issues and [docs/ROADMAP.md](docs/ROADMAP.md), then create an issue for the task you plan to work on.
2. Fork the repository and clone it with Git LFS and submodules enabled (see [GETTING_STARTED.md](GETTING_STARTED.md)).
3. Create a branch using the `username/root-focus` format:
   - Avoid: `makosai`
   - Avoid: `makosai/change-the-layout-of-buttons`
   - Good: `makosai/main-menu`
   - Good: `makosai/keybindings`
   - Good: `makosai/multiplayer`
   - Good: `makosai/art`

   Pick a root focus you can keep building on across multiple commits, like `art`, `multiplayer`, `keybindings`, or `main-menu`. Avoid overly specific branch names tied to one small tweak.

4. Write commits following the [Commit Style](#commit-style) section below and run the checks for the areas you modified.
5. Open a pull request against `master`, sign the CLA via CLA Assistant if prompted, and describe what changed and how you tested it.

## Commit Style

Write commit subjects in plain-English lowercase starting with a concrete action verb. Do not add a trailing period, and do not use Conventional Commits prefixes like `feat:` or `fix:`.

- Avoid: `feat: add inventory sorting`
- Avoid: `fix: attack state`
- Avoid: `Fixed the attack state`
- Avoid: `Fix the attack state.`
- Good: `fix the attack state`
- Good: `update the main menu layout`
- Good: `change the player movement speed`
- Good: `read the player position on load`
- Good: `remove the ability to walk while stunned`

Keep the subject line concise. For larger changes, leave a blank line and add short `- ` bullet points in the commit body explaining what changed:

```text
move safe_connect into shared Signals helper and cover with tests

- replace client-only signal helper with godot/shared/signals.gd
- log invalid arguments and connect failures with push_error alongside debug asserts
- add unit tests covering callbacks, idempotency, and invalid inputs
```

## Checks Before Opening a PR

Run the checks that apply to the files you touched. See [Step 5 of GETTING_STARTED.md](GETTING_STARTED.md#step-5-contributor-formatting-linting--testing-tools-optional) for installation commands and flags.

### Rust (`rust/`)

Run from the `rust/` directory:

```bash
cargo fmt --check
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked --all-targets
cargo deny check
```

### Godot (`godot/`)

Run formatting and lint checks from `godot/` (pass specific paths or `--exclude addons` to skip third-party addons):

```bash
gdscript-formatter --check --exclude addons .
gdscript-formatter lint --exclude addons .
```

Run the headless script audit and GdUnit4 unit tests from the repository root:

```bash
godot --headless --debug --ignore-error-breaks --path godot -s res://tests/ci_script_audit.gd
godot --headless --path godot -s res://addons/gdUnit4/bin/GdUnitCmdTool.gd -a res://tests/unit --ignoreHeadlessMode -c
```

### Licensing

Run from the repository root to verify `REUSE` metadata and license coverage:

```bash
reuse lint
```
