# resvg-js

[![Rust 1.88](https://img.shields.io/badge/rust-1.88.0-orange.svg)](./rust-toolchain.toml)

> resvg-js is a high-performance SVG renderer and toolkit, powered by Rust based [resvg](https://github.com/linebender/resvg), with a Node.js backend using [napi-rs](https://github.com/napi-rs/napi-rs) and a pure WebAssembly backend.

This is **d2x's fork** of [thx/resvg-js](https://github.com/thx/resvg-js) (formerly `yisibl/resvg-js`; the maintainer moved it into the `thx` org). It exists so we can render SVG to PNG on **Cloudflare Workers** with a WebAssembly binary that we **build ourselves from reviewed, pinned sources**, instead of trusting the prebuilt `@resvg/resvg-wasm` from npm.

Please use all lowercase `resvg-js` when referencing project names.

## What is different from upstream

- `wasm/index_bg.wasm` is built by [`scripts/build-wasm-locked.sh`](scripts/build-wasm-locked.sh), not by upstream's CI or a maintainer's machine. The npm `@resvg/resvg-wasm` binary is **not** the one in this repo.
- `Cargo.lock` is committed, and every build uses `--locked`.
- The forked Rust crates point at our forks and are pinned to full commit SHAs. See [Pinned forks](#pinned-forks).
- Unused crates are removed from the wasm build: `futures` is gone and `env_logger` is native-only.
- `build.rs` no longer runs `napi_build::setup()` for wasm builds.
- We do **not** publish npm packages. Upstream's GitHub Actions workflows (native builds, `wasm-pack` build, npm publish, lint) have been removed.

The JS glue in `wasm/index.js`, `wasm/index.mjs`, `wasm/index.min.js` and `wasm/index.d.ts` is unchanged from upstream 2.7.0-alpha.2. Our binary exposes exactly the same wasm import and export names, so the glue works with it as is.

## Features

- Fast and safe, with correct output.
- Converts SVG to PNG, including cropping, scaling and setting the background color.
- Supports custom fonts in SVG text, and system fonts on native.
- Gets the width and height of the SVG and of the generated PNG.
- Outputs simplified SVG strings, e.g. it converts shapes (rect, circle, etc.) to `<path>`.
- Gets the SVG bounding box and crops to it.
- Lets you load images from external links in `<image>`. The host fetches them, see [Security notes](#security-notes).

## Docs

- Wasm API: [wasm/index.d.ts](./wasm/index.d.ts)
- Node.js API: [index.d.ts](./index.d.ts)

## Cloudflare Workers

Copy `wasm/index.mjs`, `wasm/index.d.ts` and `wasm/index_bg.wasm` into your Worker, e.g. under `vendor/resvg/`. Wrangler imports `.wasm` files as a `WebAssembly.Module`. Pass that module to `initWasm`. **Never pass a URL or `fetch()`**: that is the only code path in the glue that does network I/O.

```js
import { initWasm, Resvg } from './vendor/resvg/index.mjs'
import resvgWasm from './vendor/resvg/index_bg.wasm'

let ready // initWasm() may only be called once per isolate

export default {
  async fetch(request) {
    ready ??= initWasm(resvgWasm)
    await ready

    const svg = await request.text()
    if (svg.length > 1_000_000) return new Response('SVG too large', { status: 413 })

    const resvg = new Resvg(svg, {
      fitTo: { mode: 'width', value: 800 },
      // Workers have no system fonts. <text> needs fonts passed in here.
      // font: { fontBuffers: [new Uint8Array(trustedFontBytes)] },
    })
    const image = resvg.render()
    const png = image.asPng()
    image.free()
    resvg.free()

    return new Response(png, { headers: { 'content-type': 'image/png' } })
  },
}
```

### Security notes

The wasm can only call 18 standard `wasm-bindgen` helpers: memory, strings, typed arrays and iterators. It has no network, timer, eval or crypto imports. The remaining risks come from what you feed it:

- **Fonts:** only pass fonts you trust in `fontBuffers`. The WOFF2 decoder can panic or make very large allocations on malformed fonts.
- **External images:** `imagesToResolve()` returns URLs taken from the SVG. If you fetch them for an untrusted SVG, the SVG decides what your Worker requests. Skip this, or allow-list the hosts.
- **Input size:** cap the size of untrusted input. Compressed SVG (`.svgz`) is decompressed without a size limit.
- **Panics:** a Rust panic traps the wasm instance, because wasm32 cannot unwind. Treat any thrown error as fatal for that instance.

## Building the WebAssembly binary

Prerequisites:

- `rustup`. `rust-toolchain.toml` pins Rust **1.88.0**, and the script installs the `wasm32-unknown-unknown` target.
- `curl`, `tar`, `sha256sum`
- Linux `unshare` (util-linux) with unprivileged user namespaces. It is optional, but without it the build runs with network access.

No Node.js, yarn, `wasm-pack` or binaryen is needed.

```bash
./scripts/build-wasm-locked.sh
```

The script:

1. Vendors every crate in `Cargo.lock` into `target/wasm-build/vendor`. This is the only step with network access, apart from step 2.
2. Downloads the `wasm-bindgen-cli` 0.2.92 source from crates.io, checks its pinned sha256, and builds it with its own published `Cargo.lock`. No prebuilt binary is used.
3. Compiles resvg-js for `wasm32-unknown-unknown`, offline and inside `unshare -rn` (no network), with local paths remapped.
4. Runs `wasm-bindgen --target web`, also offline, and copies the result to `wasm/index_bg.wasm`.

The build is reproducible: a clean rebuild gives an identical file. The current committed binary is:

```
37a2d4e173d01318a1516cbd2eb307e8e2751970e340e661d489ed743f5385da  wasm/index_bg.wasm
```

Update this hash whenever you commit a rebuilt binary. To verify a checkout, run the script and confirm that `git status` shows no change to `wasm/index_bg.wasm`.

`npm run build:wasm` runs the same script. Upstream's `wasm-pack`-based build scripts have been removed. Both `package.json` files are marked `"private": true`, so an accidental `npm publish` is refused.

## Pinned forks

`Cargo.toml` replaces two crates with our forks through `[patch.crates-io]`:

| Crate              | Fork                                                     | Branch          | Pinned commit | Contents |
| ------------------ | -------------------------------------------------------- | --------------- | ------------- | -------- |
| `resvg` + `usvg-*` | [d2x/resvg](https://github.com/d2x/resvg)       | `resvg-js-0.34` | `941cec04`    | Upstream `v0.34.1` + `zimond/resvg` `3495d870` (`Arc` resolvers, `ImageKind::RAW`/`SVG`, nested SVG loading, old `calculate_bbox`), plus our fix: a nested SVG that fails to parse no longer panics |
| `woff2`            | [d2x/woff2-rs](https://github.com/d2x/woff2-rs) | `resvg-js`      | `531094f2`    | Upstream main + `yisibl/woff2-rs` `fix-total-compressed-size`: drops a `totalCompressedSize` check that rejects valid fonts, and fixes builds with `bytes` >= 1.10 |

**Do not delete those branches.** They are the only refs that keep the pinned commits alive on GitHub. Without them the commits can be garbage-collected and the build breaks.

resvg-js depends on resvg 0.34 APIs (`TreeParsing`, `NodeKind`, `ImageKind::RAW`, ...). Moving to a current upstream resvg means porting resvg-js, not just rebasing the patches.

## Updating dependencies

Every change to `Cargo.lock` is a supply-chain decision:

1. Change versions narrowly, e.g. `cargo update -p <crate> --precise <version>`. Don't run a bare `cargo update`.
2. Prefer releases that have been public for at least 30 days. New releases are when a compromised publish is most likely to land. Check for publisher or ownership changes on crates.io.
3. Review the new sources, especially `build.rs` files and proc-macros, which run on the build machine. `cargo vendor` puts them in one place to read.
4. Rebuild with the script, smoke-test, commit the new `Cargo.lock` and `wasm/index_bg.wasm`, and update the hash above.

To change a forked crate, commit to its fork branch, push, and update the full SHA in `Cargo.toml`.

## Node.js, Deno and Bun (native bindings)

The native napi-rs bindings are still in this repo but are **not** what we use or review. Building them needs `yarn install` (an npm tree we have not reviewed) and `yarn build`. The `@resvg/resvg-js` npm packages are upstream's builds, not ours. The API matches the wasm one:

```js
const { promises } = require('fs')
const { Resvg } = require('@resvg/resvg-js')

async function main() {
  const svg = await promises.readFile('./example/text.svg')
  const resvg = new Resvg(svg, {
    background: 'rgba(238, 235, 230, .9)',
    fitTo: { mode: 'width', value: 1200 },
    font: {
      fontFiles: ['./example/SourceHanSerifCN-Light-subset.ttf'], // Load custom fonts.
      loadSystemFonts: false, // Faster when system fonts are not needed.
    },
  })
  const pngData = resvg.render()
  console.info('Original SVG Size:', `${resvg.width} x ${resvg.height}`)
  console.info('Output PNG Size  :', `${pngData.width} x ${pngData.height}`)
  await promises.writeFile('./example/text-out.png', pngData.asPng())
}

main()
```

See [example/](example/) for Deno, Bun, bounding boxes, external images and sprites. [example/wasm-node.js](example/wasm-node.js) shows the wasm build running in Node.js.

## License

[MPLv2.0](https://www.mozilla.org/en-US/MPL/)

Copyright (c) 2021-present, yisibl(一丝). Fork modifications by d2x.
