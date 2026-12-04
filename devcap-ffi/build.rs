fn main() {
    let crate_dir = std::env::var("CARGO_MANIFEST_DIR").unwrap_or_else(|_| ".".to_string());
    let header = std::path::Path::new(&crate_dir)
        .parent()
        .unwrap_or(std::path::Path::new("."))
        .join("DevcapApp/Bridge/devcap.h");

    // The header is gitignored. Watching it makes Cargo rerun this script when it is missing,
    // as on a fresh checkout with a restored `target` cache.
    println!("cargo:rerun-if-changed=cbindgen.toml");
    println!("cargo:rerun-if-changed=src");
    println!("cargo:rerun-if-changed={}", header.display());

    match cbindgen::generate(&crate_dir) {
        Ok(bindings) => {
            bindings.write_to_file(header);
        }
        Err(error) => panic!("cbindgen could not generate devcap.h: {error}"),
    }
}
