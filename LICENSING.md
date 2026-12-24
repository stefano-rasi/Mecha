# Licensing

Status: analysis of 2026-12-23. This is a working policy, not legal advice. Get professional review before any commercial release.

## Goal

The game should stay free of third-party license obligations that would block selling it one day. Everything that ships to players must be original, public domain, or under a license that allows closed commercial distribution.

## Policy

| Category | Allowed | Not allowed |
|---|---|---|
| Code that ships (browser bundle) | MIT, BSD-2/3-Clause, ISC, Apache-2.0, zlib, Ruby license. Keep their copyright notices (see "Third-party notices") | GPL, LGPL, AGPL, MPL, SSPL, "source-available", no license at all |
| Dev-only tools (build, server during development) | Any license that permits use. They are recorded, but they don't ship | Tools whose terms restrict what we make with them |
| 3D models, textures, images, audio | Original work, CC0 / public domain, purchased assets with commercial rights | CC-BY-NC, CC-BY-SA, CC-BY-ND, "editorial use only", "personal use only", region-restricted licenses |
| Fonts | Original, SIL Open Font License (OFL), commercial licenses that cover embedding in a game | Fonts licensed for desktop or print use only |
| AI-generated content | Output of models whose license allows commercial use worldwide, EU included | Output of non-commercial, research-only or region-excluding models |
| Existing games and IP | Mood and general principles only | Designs, logos, names, UI layouts, screenshots, audio, text from existing games or franchises |

Rules:

1. Check the license before adding any dependency or asset, and record it in the inventory below in the same change.
2. When a license is unclear or missing, treat it as not allowed.
3. Reference material from other games stays out of the repository.

## Current inventory

### Ships to players (inside the browser bundle)

| Component | Version | License | Notes |
|---|---|---|---|
| three.js | 0.170.0 | MIT | Bundled into `public/three.js`, including the add-ons Sky, CSM, EffectComposer, RenderPass, GTAOPass, UnrealBloomPass, OutputPass, ShaderPass (same package and license) |
| webpack runtime | 5.x | MIT | Small runtime emitted into the bundle |
| Opal runtime and corelib | 1.8.3 | MIT | Compiled into `/game.js` together with our code |
| Rapier physics (`@dimforge/rapier3d-compat`) | 0.21.0 | Apache-2.0 | Bundled into `public/three.js` (WebAssembly inlined); no dependencies. Apache-2.0 requires shipping its license text (no NOTICE file in the package) |

### Server and build (not shipped while the game is a hosted web game)

| Component | License |
|---|---|
| sinatra 4.2, rack 3.2, rack-protection, rack-session, rackup, mustermann, tilt, slim, temple, rake, ast, parser, bundler | MIT |
| webrick, racc, logger, base64 | Ruby or BSD-2-Clause |
| webpack, webpack-cli and their 100+ dependencies | Mostly MIT, also ISC, BSD-2/3-Clause, Apache-2.0 |
| caniuse-lite (webpack dependency) | CC-BY-4.0 (browser-support data, build-time only) |
| graceful-fs (webpack dependency) | BlueOak-1.0.0 (permissive) |

If the server ever ships to players, for example in a desktop build, its gems move to the "ships" table and need notices too.

### Project assets

| Asset | Origin | Status |
|---|---|---|
| `assets/mecha/00008–00011` (meshes, textures, images) | Generated with ComfyUI | **Unverified**: the models used are not yet identified (see open points) |

## Open points and risks

1. **AI-generated mecha assets.** AI output is only as free as the license of the model that generated it. Several popular 3D and image generation models forbid commercial use or exclude territories such as the EU, UK and South Korea. Before these assets go into the game, record which models produced them, with versions and license links, and confirm commercial use is allowed in the EU. Otherwise regenerate them with models that allow it.
2. **The project has no license of its own yet.** The repository is public but has no `LICENSE` file, so by default all rights are reserved and nobody else may reuse it. Before any commercial use, the contributors should agree in writing on who owns the code and assets and under what terms, and then add a `LICENSE` file.
3. **Notice-only licenses.** MIT, BSD and Apache-2.0 allow commercial closed distribution but require their copyright notice to ship with the game. This policy accepts them, since no browser 3D engine is available without them. The project owner still has to confirm this.
4. **Third-party notices.** Before any public build, add a notices file (or an in-game credits screen) with the license texts of everything in the "ships" table.
5. **HUD and typography.** The first HUD (2026-12-24) bundles no fonts: it names system fonts (Bahnschrift, Yu Mincho, Consolas) with generic fallbacks, so nothing ships. Any font bundled later needs a license from the policy table. The HUD is meant to feel like a technical control-room interface. It must be an original design: no code, assets, names or marks copied from existing UI kits or franchises. Japanese and other display fonts must be OFL or commercially licensed for embedding. For example, Noto Sans JP and other Noto fonts are OFL.
6. **Reference material.** Screenshots and clips from other games used for art direction are kept outside the repository and never shipped.

## Reproducing the inventory

```sh
# Ruby gems with their declared licenses
bundle exec ruby -e 'Bundler.load.specs.sort_by(&:name).each { |s| puts "#{s.name} #{s.version}: #{s.licenses.join(", ")}" }'

# npm packages: read each package's "license" field from node_modules,
# using package-lock.json as the list of installed packages
```
