//! Writes the Swift code that calls the core. `scripts/build_swift.py` runs it.
fn main() {
    uniffi::uniffi_bindgen_main()
}
