// Compiles the Kambr Tree-sitter grammar from its sibling checkout, so the
// site's highlighting is the grammar's own and has no second definition.
use std::path::PathBuf;

fn main() {
    let grammar = std::env::var("TREE_SITTER_KAMBR_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|_| {
            // Cargo may reuse this build-script executable from another
            // checkout. Resolve the current package directory when it runs.
            PathBuf::from(
                std::env::var_os("CARGO_MANIFEST_DIR")
                    .expect("Cargo must supply the current package directory"),
            )
            .join("../../../tree-sitter-kambr")
        });
    let source = grammar.join("src");
    cc::Build::new()
        .include(&source)
        .file(source.join("parser.c"))
        .file(source.join("scanner.c"))
        .warnings(false)
        .compile("tree-sitter-kambr");
    println!(
        "cargo:rerun-if-changed={}",
        source.join("parser.c").display()
    );
    println!(
        "cargo:rerun-if-changed={}",
        source.join("scanner.c").display()
    );
    println!("cargo:rerun-if-env-changed=TREE_SITTER_KAMBR_DIR");
    println!(
        "cargo:rustc-env=TREE_SITTER_KAMBR_QUERIES={}",
        grammar.join("queries").display()
    );
}
