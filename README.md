# kambr-site

This repository builds [kambr.over-yonder.tech](https://kambr.over-yonder.tech/), the website and documentation for [Kambr](https://github.com/overyonder/kambr). A Rust generator (`tools/site/`) combines `src/index.md` with Markdown from a sibling `kambr` checkout (listed in `src/pages.tsv`), highlights code with the grammar from a sibling `tree-sitter-kambr` checkout, checks the Kambr examples, and writes the static site to `public/` for Cloudflare Pages.

| Path | Holds |
| --- | --- |
| `src/pages.tsv` | every page: its URL, its source, its sidebar group, its JSON-LD type, title and description |
| `src/template.html` | the page layout |
| `src/index.md`, `src/docs.md`, `src/404.md` | the pages this repository writes |
| `src/static/styles/tokens.css` | the design tokens: colours, type and spacing |
| `src/static/styles/components.css` | every component the pages use |
| `src/static/images/` | the wordmark, icons, social card and project images |
| `src/static/fonts/` | Yonder Bold, Inter and DejaVu Sans Mono |
| `src/static/scripts/lanes.js` | the interactive eight-lane square root on the homepage |
| `src/social-card.svg` | render with `rsvg-convert src/social-card.svg -o src/static/images/social-card.png` |
| `tools/site/` | `kambr-site`, which builds and checks the site |
| `public/` | the built site, which is what gets deployed |

## Building

The site flake pins the Rust, Node, Tree-sitter and Emscripten tools needed to build the Kambr site. The build shell is automatically entered, it uses the compiler checkout from ../kambr and the grammar from ../tree-sitter-kambr and generates public/:

```sh
tools/build.sh
tools/build.sh check
```

`KAMBR_DIR`, `KAMBR_BRANCH` and `TREE_SITTER_KAMBR_DIR` allow switching the compiler checkout, the branch that GitHub links point to and the grammar checkout. The Tree-sitter grammars highlight code during the build, Kambr's with the grammar's own `queries/highlights.scm` file, and the build will fail if any Kambr block is not parsed. Asset links include a hash of the asset, so a changed stylesheet or image will get a new URL.

When developing the generator, enter the `nix develop` shell and run `cargo run --manifest-path tools/site/Cargo.toml -- build` from the site root. `KAMBR_SITE_DIR` is set when calling the generator from another directory. This is done explicitly in the build script, to ensure that the requested checkout is always used with a cached generator. Use `--profile profiling` for profiling and `--release` for the published build. Cargo output is printed to the target root `kambr-site` on the host (or to a fallback cache-directory that is explicitly announced).

`check` regenerates the site into a temporary directory and requires `public/` to be equal. Then it verifies the title, description, canonical link, Open Graph and Twitter tags, H1, JSON-LD, internal links and anchors, the sitemap, `robots.txt` of every page, that every page lists the release, and that every Kambr block is highlighted. This is done by compiling the Kambr blocks from `src/` using the compiler's `tools/check_documentation_examples.sh` script, and calling that check with `tools/check_website.sh`.

## Deploying

Commit `public/` with the sources it was built from, then deploy it to the
Cloudflare Pages project `kambr`:

```sh
wrangler pages deploy public --project-name=kambr --branch=main
```

The GitHub workflow runs the same command on a push to `main`. After
deploying, run over-yonder.tech's `tools/seo_audit.py` against the site.
