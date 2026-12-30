# Third-Party Notices and Licensing Attribution

## Reia Codebase and Studio Branding

- **Reia**
  - Copyright: Quaint Studios LLC (Tampa, FL) and Reia contributors
  - License: GNU Affero General Public License v3.0 only (`AGPL-3.0-only`)
  - License text: `LICENSE` and `LICENSES/AGPL-3.0-only.txt`
- **Reia (TM) and Quaint Studios LLC Branding Assets** (`godot/client/assets/icons/branding/`)
  - Copyright: Quaint Studios LLC
  - Terms: `LicenseRef-Reia-Branding` (`LICENSES/LicenseRef-Reia-Branding.txt`)
  - All trademark and branding rights in Reia (TM), Quaint Studios LLC, `playreia.com`, and official logos, icons, and splash art are reserved. AGPL-3.0-only forks must replace official branding assets and must not impersonate official Quaint Studios LLC builds or servers.

## Bundled Godot Addons

- **gdUnit4** (`godot/addons/gdUnit4/`)
  - Copyright: Copyright (c) 2023 Mike Schulze
  - License: `MIT` (`godot/addons/gdUnit4/LICENSE`, `LICENSES/MIT.txt`)
  - Source: `https://github.com/MikeSchulze/gdUnit4`
- **GECS (Godot Entity Component System)** (`godot/addons/gecs/`, Git submodule)
  - License: Creative Commons Zero v1.0 Universal (`CC0-1.0`, `godot/addons/gecs/LICENSE`)
  - Source: `https://github.com/csprance/gecs` (project fork: `https://github.com/makosai/gecs`)
- **Map Editor** (`godot/addons/map_editor/`)
  - Copyright: Copyright (c) 2026-present Quaint Studios LLC and Map Editor contributors
  - License: `MIT` (`godot/addons/map_editor/LICENSE`, `LICENSES/MIT.txt`)
- **Sound Manager** (`godot/addons/sound_manager/`)
  - Copyright: Copyright (c) 2021-present Nathan Hoad
  - License: `MIT` (`godot/addons/sound_manager/LICENSE`, `LICENSES/MIT.txt`)
  - Source: `https://github.com/nathanhoad/godot_sound_manager`
- **Theme Gen (Programmatic Theme)** (`godot/addons/theme_gen/`)
  - Copyright: Copyright (c) 2024 Inspiaaa
  - License: `MIT` (`godot/addons/theme_gen/LICENSE.md`, `LICENSES/MIT.txt`)
  - Source: `https://github.com/Inspiaaa/Godot-Programmatic-Theme`

## Bundled Fonts

- **Poppins** (`godot/client/assets/fonts/poppins-latin-400-normal.ttf`, `godot/client/assets/fonts/poppins-latin-700-normal.ttf`, version 4.004)
  - Copyright: Copyright 2020 The Poppins Project Authors (`https://github.com/itfoundry/Poppins`)
  - License: SIL Open Font License 1.1 (`OFL-1.1`, `LICENSES/OFL-1.1.txt`)
- **Roboto** (`godot/client/assets/fonts/roboto-latin-900-normal.ttf`, Roboto Black version 3.009)
  - Copyright: Copyright 2011 The Roboto Project Authors (`https://github.com/googlefonts/roboto-classic`)
  - License: SIL Open Font License 1.1 (`OFL-1.1`, `LICENSES/OFL-1.1.txt`)

## Key Rust Backend Dependencies

The Rust GDExtension backend (`rust/Cargo.toml`) depends on open-source crates locked in `rust/Cargo.lock` and audited via `rust/deny.toml`. Key dependencies include:

- **aws-lc-rs** and **aws-lc-sys** (`https://github.com/aws/aws-lc-rs`)
  - Copyright: Amazon.com, Inc. or its affiliates; Google Inc. (BoringSSL); OpenSSL Project; and contributors
  - Licenses: `ISC AND (Apache-2.0 OR ISC)` (`aws-lc-rs`); `ISC AND (Apache-2.0 OR ISC) AND Apache-2.0 AND MIT AND BSD-3-Clause AND (Apache-2.0 OR ISC OR MIT) AND (Apache-2.0 OR ISC OR MIT-0)` (`aws-lc-sys`)
  - Apache-2.0 Notice: Portions of AWS-LC are licensed under the Apache License, Version 2.0 (`https://www.apache.org/licenses/LICENSE-2.0`).
- **godot-rust (`godot` / `gdext`)** (`https://github.com/godot-rust/gdext`)
  - Copyright: Bromeon and godot-rust contributors
  - License: Mozilla Public License 2.0 (`MPL-2.0`)
- **quinn** (`https://github.com/quinn-rs/quinn`)
  - Copyright: Quinn contributors
  - License: `MIT OR Apache-2.0`
- **rustls** (`https://github.com/rustls/rustls`)
  - Copyright: Rustls contributors
  - License: `Apache-2.0 OR ISC OR MIT`
- **turso** (`https://github.com/tursodatabase/turso`)
  - Copyright: The Turso authors
  - License: `MIT`
- **tokio** (`https://github.com/tokio-rs/tokio`)
  - Copyright: Tokio Contributors
  - License: `MIT`
- **rkyv** (`https://github.com/rkyv/rkyv`)
  - Copyright: David Koloski and contributors
  - License: `MIT`
- **rcgen** (`https://github.com/rustls/rcgen`)
  - Copyright: rcgen contributors
  - License: `MIT OR Apache-2.0`
- **serde** (`https://github.com/serde-rs/serde`)
  - Copyright: Erick Tryzelaar, David Tolnay, and contributors
  - License: `MIT OR Apache-2.0`
